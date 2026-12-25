// Инструмент «Видео монтаж»: простой монтаж на нескольких дорожках (3 видео и 3 звуковые).
// Модель проекта, сборка графа ffmpeg для предпросмотра и вывода, автосохранение.
import Foundation
import AppKit
import SwiftUI
import CryptoKit

// MARK: - Шрифты титров

enum MFonts {
    /// Файл шрифта (.ttf/.otf) для семейства и начертания; nil, если подходящего файла нет
    static func file(family: String?, bold: Bool, italic: Bool) -> String? {
        let fm = NSFontManager.shared
        var tr: NSFontTraitMask = []
        if bold { tr.insert(.boldFontMask) }
        if italic { tr.insert(.italicFontMask) }
        let fam = (family?.isEmpty == false) ? family! : "Arial"
        for t in [tr, []] as [NSFontTraitMask] {
            guard let f = fm.font(withFamily: fam, traits: t, weight: 5, size: 20),
                  let u = CTFontCopyAttribute(f as CTFont, kCTFontURLAttribute) as? URL else { continue }
            let e = u.pathExtension.lowercased()
            if e == "ttf" || e == "otf" { return u.path }      // у .ttc ffmpeg берёт только первое начертание
        }
        return nil
    }

    /// Семейства, которые можно подставить в титр
    static let families: [String] = {
        NSFontManager.shared.availableFontFamilies.filter { file(family: $0, bold: false, italic: false) != nil }
    }()
}

// MARK: - Данные проекта

enum MTransition: String, Codable, CaseIterable, Identifiable {
    case none, dissolve, dip, flash, slide, slideLeft, slideTop, slideBottom, push, pushLeft, pushTop, pushBottom
    case wipeRight, wipeLeft, wipeDown, wipeUp, diagonal, iris, barnH, barnV, blinds, radial, mosaic
    case filmDissolve, lightLeak, rgbSplit, blur, spiral, glitch, lumaDark, lumaLight
    case zoom, whipPan, liquid, shatter, pageTurn, mask
    var id: String { rawValue }
    /// Группы меню «Тип перехода»
    static var groups: [(title: String, items: [MTransition])] {
        [(T("Растворение и свет"), [.dissolve, .filmDissolve, .dip, .flash, .lightLeak]),
         (T("Шторки и формы"), [.wipeRight, .wipeLeft, .wipeDown, .wipeUp, .diagonal, .iris, .barnH, .barnV, .blinds, .radial, .spiral, .pageTurn]),
         (T("Движение"), [.slide, .slideLeft, .slideTop, .slideBottom, .push, .pushLeft, .pushTop, .pushBottom, .whipPan, .zoom]),
         (T("По яркости и узору"), [.lumaDark, .lumaLight, .mask, .mosaic, .shatter, .glitch]),
         (T("Эффекты"), [.blur, .rgbSplit])]      // «Жидкий переход» убран: в старых проектах он показывается как растворение
    }
    var title: String {
        switch self {
        case .none: return T("Без перехода")
        case .dissolve: return T("Наложение (растворение)")
        case .dip: return T("Через чёрный")
        case .flash: return T("Вспышка")
        case .slide: return T("Выезд справа")
        case .slideLeft: return T("Выезд слева")
        case .slideTop: return T("Выезд сверху")
        case .slideBottom: return T("Выезд снизу")
        case .push: return T("Сдвиг влево")
        case .pushLeft: return T("Сдвиг вправо")
        case .pushTop: return T("Сдвиг вниз")
        case .pushBottom: return T("Сдвиг вверх")
        case .wipeRight: return T("Шторка вправо")
        case .wipeLeft: return T("Шторка влево")
        case .wipeDown: return T("Шторка вниз")
        case .wipeUp: return T("Шторка вверх")
        case .diagonal: return T("Диагональ")
        case .iris: return T("Диафрагма")
        case .barnH: return T("Двери по горизонтали")
        case .barnV: return T("Двери по вертикали")
        case .blinds: return T("Жалюзи")
        case .radial: return T("Часовая стрелка")
        case .mosaic: return T("Мозаика")
        case .filmDissolve: return T("Плёночное растворение")
        case .lightLeak: return T("Световая засветка")
        case .rgbSplit: return T("Цветовое разделение (RGB)")
        case .blur: return T("Через размытие")
        case .spiral: return T("Вращение (спираль)")
        case .glitch: return T("Цифровой сбой")
        case .lumaDark: return T("По яркости: тёмное первым")
        case .lumaLight: return T("По яркости: светлое первым")
        case .zoom: return T("Приближение")
        case .whipPan: return T("Резкая панорама")
        case .liquid: return T("Жидкий переход")
        case .shatter: return T("Осколки")
        case .pageTurn: return T("Перелистывание")
        case .mask: return T("По маске (картинка)")
        }
    }
    /// Переходы-маски: новый клип открывается по форме. Возвращает (расстояние 0…1 от места, где открытие начинается, мягкость края)
    var maskField: (dist: String, soft: String)? {
        switch self {
        case .wipeRight: return ("X/W", "0.08")
        case .wipeLeft: return ("1-X/W", "0.08")
        case .wipeDown: return ("Y/H", "0.08")
        case .wipeUp: return ("1-Y/H", "0.08")
        case .diagonal: return ("(X/W+Y/H)/2", "0.08")
        case .iris: return ("hypot(X-W/2,Y-H/2)/hypot(W/2,H/2)", "0.08")
        case .barnH: return ("abs(X-W/2)/(W/2)", "0.08")
        case .barnV: return ("abs(Y-H/2)/(H/2)", "0.08")
        case .blinds: return ("mod(X,W/8)/(W/8)", "0.08")
        case .radial: return ("(atan2(X-W/2,H/2-Y)+PI)/(2*PI)", "0.04")
        case .mosaic: return ("abs(mod(sin(floor(X/(W/16))*12.9898+floor(Y/(H/9))*78.233)*43758.5453,1))", "0.02")
        case .spiral: return ("((atan2(X-W/2,H/2-Y)+PI)/(2*PI)+hypot(X-W/2,Y-H/2)/hypot(W/2,H/2))/2", "0.06")
        case .glitch: return ("abs(mod(sin(floor(Y/(H/36))*12.9898)*43758.5453,1))", "0.02")
        case .lumaDark: return ("lum(X,Y)/255", "0.1")
        case .lumaLight: return ("1-lum(X,Y)/255", "0.1")
        case .shatter: return ("(0.65*abs(mod(sin((floor(X/(W/10))*7+floor(Y/(H/6))*13+gt(X/(W/10)-floor(X/(W/10)),Y/(H/6)-floor(Y/(H/6)))*5)*12.9898)*43758.5453,1))+0.35*hypot(X-W/2,Y-H/2)/hypot(W/2,H/2))", "0.02")
        case .pageTurn: return ("((W-X)/W+(H-Y)/H)/2", "0.02")
        default: return nil
        }
    }
    /// Откуда выезжает новый клип: (1, 0) — справа, (−1, 0) — слева, (0, −1) — сверху, (0, 1) — снизу; nil — не выезд
    var side: (dx: Int, dy: Int)? {
        switch self {
        case .slide, .push, .whipPan: return (1, 0)
        case .slideLeft, .pushLeft: return (-1, 0)
        case .slideTop, .pushTop: return (0, -1)
        case .slideBottom, .pushBottom: return (0, 1)
        default: return nil
        }
    }
    /// «Сдвиг»: новый клип выталкивает всё, что под ним
    var pushes: Bool { self == .push || self == .whipPan || self == .pushLeft || self == .pushTop || self == .pushBottom }
}

/// Режимы наложения слоя на всё, что лежит под ним (имя режима у фильтра blend в ffmpeg)
enum MBlend: String, CaseIterable, Identifiable {
    case multiply, screen, overlay, softlight, hardlight, lighten, darken, difference, exclusion, addition, dodge, burn
    var id: String { rawValue }
    var title: String {
        switch self {
        case .multiply: return T("Умножение")
        case .screen: return T("Экран")
        case .overlay: return T("Перекрытие")
        case .softlight: return T("Мягкий свет")
        case .hardlight: return T("Жёсткий свет")
        case .lighten: return T("Осветление")
        case .darken: return T("Затемнение")
        case .difference: return T("Разница")
        case .exclusion: return T("Исключение")
        case .addition: return T("Сложение")
        case .dodge: return T("Осветление основы")
        case .burn: return T("Затемнение основы")
        }
    }
    var help: String {
        switch self {
        case .multiply: return T("Тёмное затемняет, белое не меняет: тени, текстуры, рукописные надписи на светлом фоне")
        case .screen: return T("Светлое осветляет, чёрное не меняет: огонь, искры, свет, дым, частицы на чёрном фоне")
        case .overlay: return T("Усиливает контраст нижнего слоя узором верхнего: плёнка, зерно, текстуры")
        case .softlight: return T("Мягкая подсветка и тонировка нижнего слоя")
        case .hardlight: return T("Жёсткая версия «Перекрытия»")
        case .lighten: return T("Остаётся более светлое из двух слоёв")
        case .darken: return T("Остаётся более тёмное из двух слоёв")
        case .difference: return T("Разность слоёв: необычные цвета и сравнение двух кадров")
        case .exclusion: return T("Мягкая версия «Разницы»")
        case .addition: return T("Яркости складываются: сильные вспышки и свечение")
        case .dodge: return T("Сильное осветление нижнего слоя")
        case .burn: return T("Сильное затемнение нижнего слоя")
        }
    }
}

enum MKind: String, Codable { case video, image, audio, title }

/// Дорожки: 0…2 — видео (V1 внизу, V3 сверху), 3…5 — звук (A1…A3)
enum MTracks {
    /// Сколько дорожек видео и звука в открытом проекте (по умолчанию 3 + 3); номера: видео 0…, затем звук
    static var video = 3
    static var audio = 3
    static let maxVideo = 10      // видеодорожек не больше
    static let maxAudio = 8       // звуковых дорожек не больше
    static var count: Int { video + audio }
    static func isVideo(_ t: Int) -> Bool { t < video }
    static func name(_ t: Int) -> String { t < video ? "V\(t + 1)" : "A\(t - video + 1)" }
    static var videoTracks: [Int] { Array(0..<video) }
    static var audioTracks: [Int] { Array(video..<(video + audio)) }
    /// Сверху вниз, как на экране
    static var order: [Int] { videoTracks.reversed() + audioTracks }
}

struct MMedia: Identifiable, Codable, Equatable {
    var id = UUID()
    var path: String
    var name: String
    var duration: Double = 0
    var hasAudio = false
    var hasVideo = true
    var isImage = false
    var hdr = false
    var hdrPQ: Bool? = nil        // HDR с кривой PQ (HDR10, Dolby); nil — HLG (айфон) или не HDR
    var codec: String? = nil      // видеокодек файла (для выбора: читать ли видеокартой)
    var heavy: Bool? = nil        // тяжёлый ролик: для просмотра делается лёгкая копия (прокси)
    var probed = false
    var aspect: Double?
    var pw: Int? = nil            // размер кадра в точках (с учётом поворота у снятого на телефон)
    var ph: Int? = nil
    var folder: UUID? = nil       // папка библиотеки; nil — корень
    var note: String? = nil       // заметка о файле целиком
    var marks: [MMark]? = nil     // закладки: что где находится в файле
    var bookmark: Data? = nil     // «закладка» файловой системы: находит файл, если его переместили или переименовали
    var catalog: MCatalogInfo? = nil   // описание файла из каталога материала: переезжает вместе с проектом
    var hasNotes: Bool { (note?.isEmpty == false) || (marks?.isEmpty == false) }
}

/// Запись каталога материала внутри проекта (без миниатюры): после переезда проекта на другой Mac каталог восстанавливается из неё
struct MCatalogInfo: Codable, Equatable {
    var size: Int64 = 0            // размер файла: по нему видно, тот ли это файл
    var duration: Double = 0
    var resolution: String = ""
    var scene: String = ""
    var shot: String = ""
    var people: String = ""
    var objects: [String] = []
    var mood: String = ""
    var quality: String = ""
    var tags: [String] = []
    var bestTime: Double = 0
}

/// Обрезка кадра клипа: доли ширины и высоты, которые срезаются с каждой стороны
struct MCrop: Codable, Equatable {
    var l: Double = 0
    var r: Double = 0
    var t: Double = 0
    var b: Double = 0
    var isActive: Bool { l > 0.001 || r > 0.001 || t > 0.001 || b > 0.001 }
}

/// Одно цветовое колесо (тени, средние или света): точка внутри круга задаёт оттенок и силу, l — общая яркость этой части
struct MWheel: Codable, Equatable {
    var x: Double = 0              // −1 … 1 (вправо)
    var y: Double = 0              // −1 … 1 (вверх)
    var l: Double = 0              // −1 … 1
    var isActive: Bool { abs(x) > 0.004 || abs(y) > 0.004 || abs(l) > 0.004 }

    /// Сдвиг красного, зелёного и синего (для colorbalance, −1 … 1)
    var rgb: (r: Double, g: Double, b: Double) {
        let r = min(1, (x * x + y * y).squareRoot())
        guard r > 0.001 else { return (l * 0.3, l * 0.3, l * 0.3) }
        var h = atan2(y, x) / (2 * Double.pi)
        if h < 0 { h += 1 }
        let f = h * 6, i = Int(f.rounded(.down)) % 6, q = f - f.rounded(.down)
        let c: (Double, Double, Double)
        switch i { case 0: c = (1, q, 0); case 1: c = (1 - q, 1, 0); case 2: c = (0, 1, q)
                   case 3: c = (0, 1 - q, 1); case 4: c = (q, 0, 1); default: c = (1, 0, 1 - q) }
        let mean = (c.0 + c.1 + c.2) / 3, k = r * 0.45
        return ((c.0 - mean) * k + l * 0.3, (c.1 - mean) * k + l * 0.3, (c.2 - mean) * k + l * 0.3)
    }
}

struct MPt: Codable, Equatable { var x: Double; var y: Double }

/// Кривые: общая и по каналам. Пустой список или две точки (0,0) и (1,1) — «без изменений»
struct MCurves: Codable, Equatable {
    var master: [MPt] = []
    var red: [MPt] = []
    var green: [MPt] = []
    var blue: [MPt] = []
    static func isFlat(_ p: [MPt]) -> Bool { p.count <= 2 && p.allSatisfy { abs($0.x - $0.y) < 0.004 } }
    var isActive: Bool { !Self.isFlat(master) || !Self.isFlat(red) || !Self.isFlat(green) || !Self.isFlat(blue) }
}

/// Вторичная коррекция: правка только части изображения — по цвету (оттенок, насыщенность, яркость) и/или по области (градиент, овал)
struct MSecondary: Codable, Equatable, Identifiable {
    var id = UUID()
    var on = true
    var useColor = true            // выбирать по цвету
    var hue: Double = 120          // центр оттенка, градусы 0 … 360
    var hueWidth: Double = 60      // полная ширина выбора по оттенку, 5 … 360 (360 — любой оттенок)
    var satMin: Double = 0, satMax: Double = 1
    var lumMin: Double = 0, lumMax: Double = 1
    var soft: Double = 0.3         // мягкость границ выбора по цвету, 0 … 1
    var shape: Int = 0             // область: 0 — весь кадр, 1 — градиент, 2 — овал
    var gAngle: Double = 0         // градиент: угол, градусы (0 — выбрана верхняя часть)
    var gPos: Double = 0           // положение границы, −0,5 … 0,5
    var gSoft: Double = 0.3        // мягкость границы, 0,02 … 1
    var oX: Double = 0.5, oY: Double = 0.5, oW: Double = 0.6, oH: Double = 0.6   // овал: центр и размер, доли кадра
    var oSoft: Double = 0.4
    var oOut = false               // выбрать то, что снаружи овала (виньетка)
    var exposure: Double = 0       // правка выбранной части: экспозиция, ступени
    var saturation: Double = 1
    var hueShift: Double = 0       // градусы
    var warmth: Double = 0
    var tint: Double = 0
    var showMask = false           // показать маску: белое — выбранное

    var hasAdjust: Bool { abs(exposure) > 0.01 || abs(saturation - 1) > 0.01 || abs(hueShift) > 0.5 || abs(warmth) > 0.01 || abs(tint) > 0.01 }
    var isActive: Bool { on && (hasAdjust || showMask) }
}

/// Цвет и изображение клипа (значения по умолчанию — «без изменений»)
struct MColorAdj: Codable, Equatable {
    var brightness: Double = 0     // −1 (чёрный) … 1
    var contrast: Double = 1       // 0,2 … 2
    var saturation: Double = 1     // 0 (чёрно-белое) … 3
    var gamma: Double = 1          // 0,5 … 2
    var hue: Double = 0            // градусы, −180 … 180
    var warmth: Double = 0         // −1 (холоднее) … 1 (теплее)
    var sharpness: Double = 0      // 0 … 2
    var blur: Double = 0           // 0 … 20
    var mosaic: Double = 0         // мозаика: 0 (нет) … 1 (крупные квадраты)
    var lift: MWheel? = nil        // колесо теней
    var mid: MWheel? = nil         // колесо средних тонов
    var gain: MWheel? = nil        // колесо светов
    var curves: MCurves? = nil
    var lut: String? = nil         // путь к файлу таблицы цвета (.cube, .3dl)
    var exposure: Double = 0       // экспозиция, ступени (EV), −3 … 3
    var blackPoint: Double = 0     // чёрная точка: до какой яркости всё становится чёрным, 0 … 0,5
    var whitePoint: Double = 1     // белая точка: с какой яркости всё становится белым, 0,5 … 1
    var tint: Double = 0           // тон баланса белого: −1 (зеленее) … 1 (пурпурнее)
    var secondary: [MSecondary]? = nil   // вторичная коррекция (до четырёх)
    var denoiseS: Double = 0       // шумоподавление по кадру (пространственное), 0 … 1
    var denoiseT: Double = 0       // шумоподавление по времени (между кадрами), 0 … 1
    var deflicker: Double = 0      // убрать мерцание яркости (лампы, таймлапс), 0 … 1
    var lensK1: Double = 0         // исправление искажения объектива: бочка (−) и подушка (+), −1 … 1
    var lensK2: Double = 0         // то же, дальше от центра
    var grain: Double = 0          // плёночное зерно, 0 … 1
    var glow: Double = 0           // свечение светов, 0 … 1
    var halation: Double = 0       // красно-оранжевое свечение вокруг светов (плёночное гало), 0 … 1
    // деформация
    var bulge: Double = 0          // выпуклость (+) и сжатие (−) в центре, −1 … 1
    var fisheye: Double = 0        // рыбий глаз, 0 … 1
    var twirl: Double = 0          // закручивание, −1 … 1
    var ripple: Double = 0         // рябь от центра, 0 … 1
    var wave: Double = 0           // волна, 0 … 1
    var keyH: Double = 0           // перспектива по горизонтали (трапеция), −1 … 1
    var keyV: Double = 0           // перспектива по вертикали, −1 … 1
    var kaleido: Double = 0        // калейдоскоп: число секторов от 3 до 12, 0 — выключен
    var mirrorMode = 0             // зеркало половины кадра: 1 левая, 2 правая, 3 верхняя, 4 нижняя
    var polar = false              // полярные координаты
    // свет и вспышки
    var bloom: Double = 0          // мягкое рассеивание света, 0 … 1
    var anamorphic: Double = 0     // анаморфные горизонтальные блики, 0 … 1
    var rays: Double = 0           // лучи света, 0 … 1
    var flare: Double = 0          // блики объектива, 0 … 1
    var neon: Double = 0           // неоновое свечение контуров, 0 … 1
    var flash: Double = 0          // вспышки экспозиции, 0 … 1
    var flashEvery: Double = 1     // интервал между вспышками, с
    var strobe: Double = 0         // стробоскоп (мигание), 0 … 1
    // стиль
    var look = 0                   // номер стиля (MLook), 0 — без стиля
    var lookAmount: Double = 1     // сила стиля, 0 … 1

    init() {}
    enum CodingKeys: String, CodingKey {
        case brightness, contrast, saturation, gamma, hue, warmth, sharpness, blur, mosaic, lift, mid, gain, curves, lut, exposure, blackPoint, whitePoint, tint, secondary, denoiseS, denoiseT, deflicker, lensK1, lensK2, grain, glow, halation
        case bulge, fisheye, twirl, ripple, wave, keyH, keyV, kaleido, mirrorMode, polar, bloom, anamorphic, rays, flare, neon, flash, flashEvery, strobe, look, lookAmount
    }
    /// Прежние проекты без новых полей читаются как «без изменений»
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        gamma = try c.decodeIfPresent(Double.self, forKey: .gamma) ?? 1
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? 0
        warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? 0
        sharpness = try c.decodeIfPresent(Double.self, forKey: .sharpness) ?? 0
        blur = try c.decodeIfPresent(Double.self, forKey: .blur) ?? 0
        mosaic = try c.decodeIfPresent(Double.self, forKey: .mosaic) ?? 0
        lift = try c.decodeIfPresent(MWheel.self, forKey: .lift)
        mid = try c.decodeIfPresent(MWheel.self, forKey: .mid)
        gain = try c.decodeIfPresent(MWheel.self, forKey: .gain)
        curves = try c.decodeIfPresent(MCurves.self, forKey: .curves)
        lut = try c.decodeIfPresent(String.self, forKey: .lut)
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        blackPoint = try c.decodeIfPresent(Double.self, forKey: .blackPoint) ?? 0
        whitePoint = try c.decodeIfPresent(Double.self, forKey: .whitePoint) ?? 1
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        secondary = try c.decodeIfPresent([MSecondary].self, forKey: .secondary)
        denoiseS = try c.decodeIfPresent(Double.self, forKey: .denoiseS) ?? 0
        denoiseT = try c.decodeIfPresent(Double.self, forKey: .denoiseT) ?? 0
        deflicker = try c.decodeIfPresent(Double.self, forKey: .deflicker) ?? 0
        lensK1 = try c.decodeIfPresent(Double.self, forKey: .lensK1) ?? 0
        lensK2 = try c.decodeIfPresent(Double.self, forKey: .lensK2) ?? 0
        grain = try c.decodeIfPresent(Double.self, forKey: .grain) ?? 0
        glow = try c.decodeIfPresent(Double.self, forKey: .glow) ?? 0
        halation = try c.decodeIfPresent(Double.self, forKey: .halation) ?? 0
        bulge = try c.decodeIfPresent(Double.self, forKey: .bulge) ?? 0
        fisheye = try c.decodeIfPresent(Double.self, forKey: .fisheye) ?? 0
        twirl = try c.decodeIfPresent(Double.self, forKey: .twirl) ?? 0
        ripple = try c.decodeIfPresent(Double.self, forKey: .ripple) ?? 0
        wave = try c.decodeIfPresent(Double.self, forKey: .wave) ?? 0
        keyH = try c.decodeIfPresent(Double.self, forKey: .keyH) ?? 0
        keyV = try c.decodeIfPresent(Double.self, forKey: .keyV) ?? 0
        kaleido = try c.decodeIfPresent(Double.self, forKey: .kaleido) ?? 0
        mirrorMode = try c.decodeIfPresent(Int.self, forKey: .mirrorMode) ?? 0
        polar = try c.decodeIfPresent(Bool.self, forKey: .polar) ?? false
        bloom = try c.decodeIfPresent(Double.self, forKey: .bloom) ?? 0
        anamorphic = try c.decodeIfPresent(Double.self, forKey: .anamorphic) ?? 0
        rays = try c.decodeIfPresent(Double.self, forKey: .rays) ?? 0
        flare = try c.decodeIfPresent(Double.self, forKey: .flare) ?? 0
        neon = try c.decodeIfPresent(Double.self, forKey: .neon) ?? 0
        flash = try c.decodeIfPresent(Double.self, forKey: .flash) ?? 0
        flashEvery = try c.decodeIfPresent(Double.self, forKey: .flashEvery) ?? 1
        strobe = try c.decodeIfPresent(Double.self, forKey: .strobe) ?? 0
        look = try c.decodeIfPresent(Int.self, forKey: .look) ?? 0
        lookAmount = try c.decodeIfPresent(Double.self, forKey: .lookAmount) ?? 1
    }
    var hasGeo: Bool {
        abs(bulge) > 0.01 || fisheye > 0.01 || abs(twirl) > 0.01 || ripple > 0.01 || wave > 0.01 || abs(keyH) > 0.005 || abs(keyV) > 0.005 || kaleido > 0.01 || mirrorMode != 0 || polar
    }
    /// Искажение объектива («Шум и объектив»): делается картой переноса вместе с деформацией
    var hasLens: Bool { abs(lensK1) > 0.005 || abs(lensK2) > 0.005 }
    var hasLight: Bool { bloom > 0.01 || anamorphic > 0.01 || rays > 0.01 || flare > 0.01 || neon > 0.01 }
    var hasTiming: Bool { flash > 0.01 || strobe > 0.01 }
    var hasLook: Bool { look != 0 && lookAmount > 0.01 }
    /// Шум, объектив и плёнка: этих настроек автоподбор и подбор по образцу не трогают
    var hasFx: Bool {
        denoiseS > 0.01 || denoiseT > 0.01 || deflicker > 0.01 || abs(lensK1) > 0.005 || abs(lensK2) > 0.005 || grain > 0.01 || glow > 0.01 || halation > 0.01
            || hasGeo || hasLight || hasTiming || hasLook
    }
    mutating func keepFx(from o: MColorAdj?) {
        guard let o = o else { return }
        denoiseS = o.denoiseS; denoiseT = o.denoiseT; deflicker = o.deflicker; lensK1 = o.lensK1; lensK2 = o.lensK2
        grain = o.grain; glow = o.glow; halation = o.halation; mosaic = o.mosaic
        bulge = o.bulge; fisheye = o.fisheye; twirl = o.twirl; ripple = o.ripple; wave = o.wave; keyH = o.keyH; keyV = o.keyV
        kaleido = o.kaleido; mirrorMode = o.mirrorMode; polar = o.polar; bloom = o.bloom; anamorphic = o.anamorphic; rays = o.rays
        flare = o.flare; neon = o.neon; flash = o.flash; flashEvery = o.flashEvery; strobe = o.strobe; look = o.look; lookAmount = o.lookAmount
        secondary = o.secondary; lut = o.lut
    }
    var isActive: Bool {
        abs(exposure) > 0.01 || blackPoint > 0.003 || whitePoint < 0.997 || abs(tint) > 0.003 || secondary?.isEmpty == false ||
        abs(brightness) > 0.001 || abs(contrast - 1) > 0.001 || abs(saturation - 1) > 0.001 || abs(gamma - 1) > 0.001
            || abs(hue) > 0.5 || abs(warmth) > 0.001 || sharpness > 0.001 || blur > 0.01 || mosaic > 0.01 || hasFx
            || lift?.isActive == true || mid?.isActive == true || gain?.isActive == true || curves?.isActive == true || lut != nil
    }
}

/// Кеинг (вырезание фона по цвету, хромакей). Не анимируется ключевыми кадрами: настройки одни на весь клип
struct MKeying: Codable, Equatable {
    var on: Bool = false             // вырезание включено; настройки хранятся и при выключенном
    var color: String = "00B140"     // вырезаемый цвет, RRGGBB
    var rgbMode: Bool = false        // false — по цветности (YUV, лучше для видео), true — по RGB
    var similarity: Double = 0.05    // допуск: насколько цвет может отличаться от выбранного
    var blend: Double = 0.08         // мягкость границы между вырезанным и оставшимся
    var despill: Double = 0.10       // подавление цветного отсвета фона на краях предмета, 0…1
    var shrink: Int = 0              // сжатие края, пиксели
    var feather: Double = 0          // растушёвка края, пиксели
    var showMask: Bool = false       // показать маску: белое остаётся, чёрное вырезано

    /// Цвет по умолчанию — зелёный экран (настройки, на которых удобно начинать)
    static let presets: [(name: String, hex: String)] = [
        ("Зелёный", "00B140"), ("Ярко-зелёный", "00FF00"), ("Синий", "0047BB"),
        ("Ярко-синий", "0000FF"), ("Белый", "FFFFFF"), ("Чёрный", "000000")]

    var rgb: (r: Int, g: Int, b: Int) {
        let v = Int(color, radix: 16) ?? 0x00B140
        return ((v >> 16) & 255, (v >> 8) & 255, v & 255)
    }
}

/// Ключевой кадр: положение (и размер) клипа в момент t от его начала, секунды. Для видео и картинок — x, y, w, h в долях кадра
/// (как MBox); для титров — x, y: где текст в свободном месте кадра (0 — слева/сверху, 1 — справа/снизу)
struct MKey: Identifiable, Codable, Equatable {
    var id = UUID()
    var t: Double
    var x: Double
    var y: Double
    var w: Double = 0
    var h: Double = 0
    var vol: Double? = nil        // громкость
    var bri: Double? = nil        // яркость
    var crop: MCrop? = nil        // обрезка кадра
    var ang: Double? = nil        // доворот картинки, градусы по часовой стрелке (вокруг центра клипа); у ключа без значения — 0
    var opa: Double? = nil        // непрозрачность картинки или видео, 0…1; у ключа без значения — как у клипа
    var tsize: Double? = nil      // размер текста титра
    var con: Double? = nil        // контраст
    var sat: Double? = nil        // цветность
    var gam: Double? = nil        // гамма
    var hue: Double? = nil        // оттенок
    var warm: Double? = nil       // теплота
    var sharp: Double? = nil      // резкость
    var blur: Double? = nil       // размытие
    var eqL: Double? = nil        // низкие частоты
    var eqM: Double? = nil        // средние
    var eqH: Double? = nil        // высокие
    var exp: Double? = nil        // экспозиция, ступени
    var blk: Double? = nil        // чёрная точка
    var wht: Double? = nil        // белая точка
    var tnt: Double? = nil        // тон баланса белого
    var pan: Double? = nil        // панорама звука, −1 (слева) … 1 (справа)
    var ease: Int? = nil          // как идёт отрезок от этого ключа к следующему: 0 ровно, 1 плавно, 2 разгон, 3 торможение, 4 ступенька, 5 своя кривая; nil — как у клипа
    var bz: [Double]? = nil       // своя кривая (ease = 5): x1, y1, x2, y2 кубической кривой Безье
    var quad: [Double]? = nil     // сдвиги углов (режим «Геометрия»), как у клипа
}

/// Как идёт отрезок между ключами: 0 ровно, 1 плавно (замедление с обеих сторон), 2 разгон, 3 торможение, 4 ступенька, 5 кривая Безье
enum MEase {
    static let names: [(Int, String)] = [(0, "Ровно"), (1, "Плавно"), (2, "Разгон"), (3, "Торможение"), (4, "Ступенька"), (5, "Своя кривая")]
    static let defaultBezier: [Double] = [0.42, 0, 0.58, 1]

    /// Кубическая кривая Безье (0,0)-(x1,y1)-(x2,y2)-(1,1): значение y при заданном x
    static func bezier(_ u: Double, _ b: [Double]) -> Double {
        guard b.count == 4 else { return u }
        let x1 = min(1, max(0, b[0])), y1 = b[1], x2 = min(1, max(0, b[2])), y2 = b[3]
        func bx(_ t: Double) -> Double { let m = 1 - t; return 3 * m * m * t * x1 + 3 * m * t * t * x2 + t * t * t }
        func by(_ t: Double) -> Double { let m = 1 - t; return 3 * m * m * t * y1 + 3 * m * t * t * y2 + t * t * t }
        var lo = 0.0, hi = 1.0
        for _ in 0..<28 { let mid = (lo + hi) / 2; if bx(mid) < u { lo = mid } else { hi = mid } }
        return by((lo + hi) / 2)
    }

    /// Значение 0…1 по ходу отрезка, который начинается ключом k; def — как у клипа (плавно или ровно)
    static func shape(_ u: Double, _ k: MKey, def: Bool) -> Double {
        let u = min(1, max(0, u))
        switch k.ease ?? (def ? 1 : 0) {
        case 1: return u * u * (3 - 2 * u)
        case 2: return u * u
        case 3: return u * (2 - u)
        case 4: return u >= 1 ? 1 : 0
        case 5: return bezier(u, k.bz ?? defaultBezier)
        default: return u
        }
    }

    /// То же выражением ffmpeg; u — выражение хода отрезка 0…1
    static func shapeExpr(_ u: String, _ k: MKey, def: Bool) -> String {
        switch k.ease ?? (def ? 1 : 0) {
        case 1: return "(\(u)*\(u)*(3-2*\(u)))"
        case 2: return "(\(u)*\(u))"
        case 3: return "(\(u)*(2-\(u)))"
        case 4: return "0"
        case 5:
            // кривая — ломаная из 12 звеньев, посчитанная заранее
            let b = k.bz ?? defaultBezier
            let pts = (0...12).map { i -> (Double, Double) in let x = Double(i) / 12; return (x, bezier(x, b)) }
            var e = String(format: "%.4f", pts[12].1)
            for i in stride(from: 11, through: 0, by: -1) {
                let (x0, y0) = pts[i], (x1, y1) = pts[i + 1]
                e = String(format: "if(lt(%@,%.4f),%.4f+%.4f*(%@-%.4f),%@)", u, x1, y0, (y1 - y0) / (x1 - x0), u, x0, e)
            }
            return "(\(e))"
        default: return u
        }
    }

    /// Сплайн Катмулла — Рома: значение между p1 и p2 при ходе s (0…1), соседние p0 и p3 задают наклон
    static func catmull(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double, _ s: Double) -> Double {
        let a = 2 * p1, b = p2 - p0, c = 2 * p0 - 5 * p1 + 4 * p2 - p3, d = -p0 + 3 * p1 - 3 * p2 + p3
        return 0.5 * (a + s * (b + s * (c + s * d)))
    }
}

/// Значение между ключевыми кадрами: линейно, а при «плавно» — с замедлением к ключам; у ключа может быть своя кривая отрезка.
/// spline — путь по плавной кривой через ключи (для положения)
func mkInterp(_ keys: [MKey], _ t: Double, ease: Bool, spline: Bool = false, _ val: (MKey) -> Double) -> Double {
    let ks = keys.sorted { $0.t < $1.t }
    guard let first = ks.first, let last = ks.last else { return 0 }
    if t <= first.t { return val(first) }
    if t >= last.t { return val(last) }
    for i in 0..<(ks.count - 1) where t < ks[i + 1].t {
        let a = ks[i], b = ks[i + 1]
        let u = (t - a.t) / max(0.001, b.t - a.t)
        let s = MEase.shape(u, a, def: ease)
        if spline && ks.count >= 3 {
            let p1 = val(a), p2 = val(b)
            let p0 = i > 0 ? val(ks[i - 1]) : 2 * p1 - p2
            let p3 = i + 2 < ks.count ? val(ks[i + 2]) : 2 * p2 - p1
            return MEase.catmull(p0, p1, p2, p3, s)
        }
        return val(a) + (val(b) - val(a)) * s
    }
    return val(last)
}

/// Свободные размер и место клипа в кадре: доли ширины и высоты кадра (левый верхний угол, ширина, высота)
struct MBox: Codable, Equatable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
}

/// Обработка голоса: шумоподавление, срез низких, компрессор (0 — выключено, 1…3 — сила)
/// Полоса параметрического эквалайзера: частота (Гц), усиление (дБ), добротность
struct MEQBand: Codable, Equatable, Identifiable {
    var id = UUID()
    var f: Double = 1000
    var g: Double = 0
    var q: Double = 1.0
}

/// Звуковые эффекты клипа: параметрический эквалайзер, шумоподавление, эхо, реверберация, ограничитель
struct MAudioFx: Codable, Equatable {
    var bands: [MEQBand] = []
    var nr: Double? = nil            // шумоподавление: на сколько дБ убирать шум (nil — выключено)
    var nf: Double = -45             // уровень шума, дБ: ниже него шум считается тишиной
    var echoMs: Double? = nil        // эхо: задержка, мс (nil — выключено)
    var echoDecay: Double = 0.4      // эхо: сколько остаётся от каждого повтора
    var reverb: Int = 0              // 0 — нет, 1 — комната, 2 — зал, 3 — собор
    var reverbMix: Double = 0.5      // сила реверберации
    var limit: Double? = nil         // ограничитель: потолок, дБ (nil — выключен)
    var profile: [Double]? = nil     // шумоподавление по образцу: спектр шума по 15 полосам (nil — образца нет)
    var profileAmount: Double = 0.6  // сила шумоподавления по образцу, 0…1
    var isActive: Bool {
        !bands.isEmpty || nr != nil || profile != nil || echoMs != nil || reverb > 0 || limit != nil
    }
    /// Нужна подготовка файла в фоне (шумоподавление, эхо, реверберация, ограничитель); один эквалайзер новый движок считает на лету
    var needsPrep: Bool { nr != nil || profile != nil || echoMs != nil || reverb > 0 || limit != nil }
    /// Фильтры до громкости клипа: шумоподавление, эквалайзер, эхо, реверберация
    var pre: [String] {
        var a: [String] = []
        if let p = profile, p.count == 15 { a.append(MNoise.filter(p, amount: profileAmount)) }
        if let r = nr { a.append("afftdn=nr=\(Int(min(40, max(1, r)))):nf=\(Int(min(-20, max(-80, nf)))):tn=1") }
        for b in bands where abs(b.g) > 0.05 {
            a.append(String(format: "equalizer=f=%.1f:t=q:w=%.2f:g=%.2f", min(20000, max(20, b.f)), min(10, max(0.1, b.q)), min(18, max(-18, b.g))))
        }
        if let e = echoMs {
            a.append(String(format: "aecho=0.8:0.85:%d:%.2f", Int(min(1000, max(20, e))), min(0.9, max(0.05, echoDecay))))
        }
        if reverb > 0 {
            let m = min(1, max(0.05, reverbMix))
            let (delays, base): (String, [Double]) = reverb == 1 ? ("25|47|71|103", [0.5, 0.4, 0.3, 0.2])
                : (reverb == 2 ? ("60|113|181|263|371", [0.5, 0.45, 0.35, 0.28, 0.2]) : ("90|177|293|431|617|853", [0.5, 0.45, 0.4, 0.33, 0.26, 0.2]))
            let decays = base.map { String(format: "%.2f", $0 * m) }.joined(separator: "|")
            a.append("aecho=0.85:0.9:\(delays):\(decays)")
        }
        return a
    }
    /// Фильтры после громкости: ограничитель
    var post: [String] {
        guard let l = limit else { return [] }
        return [String(format: "alimiter=limit=%.4f:attack=5:release=60:level=0", max(0.0625, min(1, pow(10, l / 20))))]
    }
}

extension MClip {
    /// Неизменная по времени обработка звука клипа — для волны на дорожке (nil — обработки нет)
    var waveFilters: String? {
        var af: [String] = []
        if let vx = voice, vx.isActive {
            if vx.lowCut { af.append("highpass=f=80") }
            if vx.iso == true { af += MVoice.isolation }
            if vx.noise > 0 { af.append("afftdn=nr=\([10, 16, 24][min(2, vx.noise - 1)]):nf=-35:tn=1") }
            if vx.comp > 0 {
                let i = min(2, vx.comp - 1)
                af.append(String(format: "acompressor=threshold=%.5f:ratio=%.1f:attack=10:release=120:makeup=%.1f", pow(10, [-18.0, -22.0, -26.0][i] / 20), [2.0, 3.0, 4.0][i], [1.6, 2.2, 3.2][i]))
            }
        }
        if let f = fx, f.isActive { af += f.pre }
        if !animEqL, let g = eqLow, abs(g) > 0.05 { af.append(String(format: "bass=g=%.2f:f=120", g)) }
        if !animEqM, let g = eqMid, abs(g) > 0.05 { af.append(String(format: "equalizer=f=1200:t=q:w=0.7:g=%.2f", g)) }
        if !animEqH, let g = eqHigh, abs(g) > 0.05 { af.append(String(format: "treble=g=%.2f:f=6000", g)) }
        return af.isEmpty ? nil : af.joined(separator: ",")
    }

    /// Во сколько раз звук громче или тише в момент u от начала клипа: громкость (и её ключи), появление и затухание, «без звука»
    func waveGain(at u: Double, extraDB: Double = 0) -> Double {
        if kind == .video && muted { return 0 }
        var g = animVol ? mkInterp(keys ?? [], u, ease: true) { $0.vol ?? volume } : volume
        g *= pow(10, ((gainDB ?? 0) + extraDB) / 20)
        if fadeIn > 0.01, u < fadeIn { g *= max(0, u / fadeIn) }
        if fadeOut > 0.01, u > duration - fadeOut { g *= max(0, (duration - u) / fadeOut) }
        return max(0, g)
    }
}

struct MVoice: Codable, Equatable {
    var noise = 0
    var comp = 0
    var lowCut = false
    var iso: Bool? = nil           // изоляция голоса: оставить речь, убрать шум и фон между словами
    var isActive: Bool { noise > 0 || comp > 0 || lowCut || iso == true }
    /// Изоляция голоса: полоса речи, шумодав, подъём разборчивости и «ворота», закрывающие фон между словами
    static let isolation: [String] = [
        "highpass=f=90", "lowpass=f=8500",
        "afftdn=nr=22:nf=-38:tn=1",
        "equalizer=f=2800:t=q:w=1.0:g=3",
        "agate=threshold=0.012:ratio=3:range=0.06:attack=8:release=240:detection=rms"
    ]
}

struct MClip: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: MKind
    var track: Int
    var path: String = ""
    var name: String = ""
    var srcDuration: Double = 0
    var hasAudio = false
    var hdr = false
    var hdrPQ: Bool? = nil        // см. MMedia.hdrPQ
    var inPoint: Double = 0
    var outPoint: Double = 0
    var start: Double = 0
    var speed: Double = 1
    var volume: Double = 1
    var eqLow: Double? = nil      // низкие частоты, дБ (nil — без изменений)
    var eqMid: Double? = nil      // средние
    var eqHigh: Double? = nil     // высокие
    var normalize: Bool? = nil    // нормализация: пик звука клипа поднимается (или опускается) до −1 дБ
    var gainDB: Double? = nil     // усиление звука клипа, дБ (после нормализации, до громкости)
    var normGain: Double? = nil   // посчитанная поправка нормализации, дБ (заполняется перед сборкой, в проекте не нужна)
    var stab: Int? = nil          // стабилизация изображения: 1 слабая, 2 средняя, 3 сильная
    var voice: MVoice? = nil      // обработка голоса
    var fx: MAudioFx? = nil       // эквалайзер по полосам, эхо, реверберация, ограничитель, шумоподавление
    var freeze: Bool? = nil       // стоп-кадр: показывает один кадр файла
    var freezeAt: Double? = nil   // время кадра в файле
    var rec: Bool? = nil          // записано с микрофона: при записи следующих дублей в просмотр не входит
    var pan: Double? = nil        // панорама −1 (влево) … +1 (вправо); nil — по центру
    var muted = false
    var fadeIn: Double = 0
    var fadeOut: Double = 0
    var transition: MTransition = .none
    var transitionDur: Double? = nil   // длительность перехода, с (nil — 0,6)
    var transitionMask: String? = nil  // картинка-маска для перехода «По маске»
    var transitionMaskLight: Bool? = nil   // у маски первым открывается светлое (иначе тёмное)
    var scale: Double = 1
    var pos: Int = 4
    var text: String = ""
    var textSize: Double = 0.08
    var textColor: String = "white"
    var textPos: Int = 7
    var crop: MCrop? = nil
    var color: MColorAdj? = nil   // яркость, контраст, цвет, резкость, размытие
    var keys: [MKey]? = nil       // ключевые кадры: анимация положения и размера (nil — клип стоит на месте)
    var keyEase: Bool? = nil      // true — плавное движение между ключами
    var animKind: Int? = nil      // вид анимации движения: 0 ручные ключи, 1 путь по фигуре, 2 наезд/панорама, 3 камера (вписывание), 4 движение титра; nil — определить по ключам
    var pathSpline: Bool? = nil   // true — положение идёт по плавной кривой через ключи (сплайн Катмулла — Рома), а не по ломаной
    var linkID: UUID? = nil       // клипы с одинаковым linkID связаны: режутся, удаляются, двигаются и копируются вместе
    var box: MBox? = nil          // если задано — клип растянут ровно на этот прямоугольник (можно больше кадра и не по центру)
    var fontName: String? = nil   // семейство шрифта титра; nil — стандартный (Arial)
    var bold: Bool? = nil
    var italic: Bool? = nil
    var shadow: Bool? = nil       // тень у титра; nil — есть
    var textAlign: Int? = nil     // выравнивание строк многострочного титра: nil или 0 — по левому краю, 1 — по центру, 2 — по правому
    var compound: MCompound? = nil   // составной клип: что внутри (сам клип — готовый файл, собранный из этого)
    var animIn: String? = nil     // появление титра или подложки: left, right, top, bottom (заезд сбоку), zoom (текст), wipe (подложка); nil — без анимации
    var animOut: String? = nil    // уход титра или подложки: то же
    var animDur: Double? = nil    // длительность появления и ухода, секунды (nil — 0,6)
    var blendMode: String? = nil  // режим наложения видео и картинки на всё, что под ними (имя из MBlend; nil — обычный)
    var opacity: Double? = nil    // непрозрачность картинки или видео, 0…1 (nil — полностью видно)
    var tx: Double? = nil         // свободное положение титра без ключей (доля свободного места по X и Y); nil — по готовой настройке textPos
    var ty: Double? = nil
    var posX: Double? = nil       // свободное положение «картинки в картинке» (доля свободного места); nil — по готовой настройке pos
    var posY: Double? = nil
    // «Геометрия»: сдвиги четырёх углов от рамки клипа в долях её ширины и высоты — x, y левого верхнего, правого верхнего, левого нижнего, правого нижнего
    var quad: [Double]? = nil
    var angle: Double? = nil      // свободный доворот картинки или видео без ключей, градусы по часовой стрелке (с ключами — ang у ключей)
    var rot: Int? = nil           // поворот по часовой стрелке в четвертях оборота: 1 — 90°, 2 — 180°, 3 — 270° (nil — без поворота)
    var flipH: Bool? = nil        // зеркально слева направо
    var flipV: Bool? = nil        // зеркально сверху вниз
    var adj: Bool? = nil          // корректирующий слой (титр без текста): цвет, размытие и виньетка действуют на всё, что лежит под ним
    var fxStack: [MFxItem]? = nil // «Панель эффектов»: стопка эффектов, каждый — на весь кадр или в своих областях (MontageFxStack)
    var hide: MHide? = nil        // скрытие области (размытие или мозаика в движущейся рамке); рамка — в keys
    var sub: Bool? = nil          // титр — реплика субтитров (для SRT и для переключателя «вшить в картинку»)
    var vignette: Double? = nil   // виньетка корректирующего слоя: затемнение по краям, 0…1
    var reversed: Bool? = nil     // клип играется задом наперёд в своих границах (обрезка и место на столе те же)
    var keying: MKeying? = nil    // настройки вырезания фона по цвету; действуют, только если keying.on
    var off: Bool? = nil          // клип выключен: картинка не видна, звук не играет (на столе клип темнеет)
    var amask: MAutoMask? = nil   // маска по человеку или предмету: готовый файл клипа с убранным, размытым или тёмным фоном
    var outline: Double? = nil    // контур букв титра: толщина в долях размера текста (nil — без контура)
    var outlineColor: String? = nil   // цвет контура титра
    var boxColor: String? = nil   // плашка под текстом титра (цвет ffmpeg, например 0xC8102E@0.9); nil — без плашки
    var plate: String? = nil      // титр-подложка: стиль графической вставки (бумага, лента, мазок…); положение — центр tx/ty, размер plateW/plateH в долях кадра
    var plateW: Double? = nil
    var plateColor: String? = nil        // оформление подложки (панель свойств): основной цвет 0xRRGGBB
    var plateOpacity: Double? = nil
    var plateImage: String? = nil        // своя картинка подложки (PNG с прозрачным фоном), вид «custom»
    var plateSolid: Bool? = nil          // окраска своей картинки сплошной заливкой (nil — тонировка)
    var plateFit: Bool? = nil            // вписать с сохранением пропорций (nil — да)
    var plateRough: Double? = nil
    var plateBorder: Double? = nil
    var plateBorderColor: String? = nil
    var plateShadow: Double? = nil
    var plateFeather: Double? = nil
    var plateH: Double? = nil
    var crawl: Bool? = nil        // титр-«наклонная бегущая строка»: текст ползёт вверх и уходит вдаль в перспективе
    var linearKeys: Bool? = nil   // движение титра по ключам с постоянной скоростью, без замедления у ключей (бегущая строка, прокрутка)

    var animVol: Bool { keys?.contains { $0.vol != nil } == true }
    var animBri: Bool { kind != .title && keys?.contains { $0.bri != nil } == true }
    private func anyKey(_ kp: KeyPath<MKey, Double?>) -> Bool { keys?.contains { $0[keyPath: kp] != nil } == true }
    var animCon: Bool { kind != .title && anyKey(\.con) }
    var animSat: Bool { kind != .title && anyKey(\.sat) }
    var animGam: Bool { kind != .title && anyKey(\.gam) }
    var animHue: Bool { kind != .title && anyKey(\.hue) }
    var animWarm: Bool { kind != .title && anyKey(\.warm) }
    var animSharp: Bool { kind != .title && anyKey(\.sharp) }
    var animBlur: Bool { kind != .title && anyKey(\.blur) }
    var animExp: Bool { kind != .title && anyKey(\.exp) }
    var animBlk: Bool { kind != .title && anyKey(\.blk) }
    var animWht: Bool { kind != .title && anyKey(\.wht) }
    var animTnt: Bool { kind != .title && anyKey(\.tnt) }
    var animPan: Bool { anyKey(\.pan) }
    var animEqL: Bool { anyKey(\.eqL) }
    var animEqM: Bool { anyKey(\.eqM) }
    var animEqH: Bool { anyKey(\.eqH) }
    var animOpa: Bool { (kind == .video || kind == .image || kind == .title) && anyKey(\.opa) }
    var animAng: Bool { (kind == .video || kind == .image || kind == .title) && anyKey(\.ang) }
    var animQuad: Bool { (kind == .video || kind == .image) && keys?.contains { $0.quad != nil } == true }
    var hasQuad: Bool { (kind == .video || kind == .image) && (quad != nil || animQuad) }
    /// Сдвиги углов в момент local
    func quadAt(_ ks: [MKey], _ local: Double) -> [Double] {
        let base = quad ?? [Double](repeating: 0, count: 8)
        guard base.count == 8 else { return [Double](repeating: 0, count: 8) }
        if ks.isEmpty { return base }
        return (0..<8).map { i in mkInterp(ks, local, ease: true) { ($0.quad?.count == 8 ? $0.quad! : base)[i] } }
    }
    var animCrop: Bool { (kind == .video || kind == .image) && keys?.contains { $0.crop != nil } == true }
    var animSize: Bool { kind == .title && keys?.contains { $0.tsize != nil } == true }
    /// Ключи действительно двигают или растягивают клип (а не только меняют громкость, яркость, прозрачность…)
    var hasMotion: Bool {
        guard let ks = keys, ks.count >= 2, let f = ks.first else { return false }
        let e = 0.0001
        if kind == .title {
            return ks.contains { abs($0.x - f.x) > e || abs($0.y - f.y) > e || abs(($0.tsize ?? textSize) - (f.tsize ?? textSize)) > e }
        }
        return ks.contains { abs($0.x - f.x) > e || abs($0.y - f.y) > e || abs($0.w - f.w) > e || abs($0.h - f.h) > e }
    }
    /// Ключи меняют что-то кроме места и размера (громкость, яркость, прозрачность, цвет, обрезку, поворот)
    var animatesOther: Bool {
        guard let ks = keys, ks.count >= 2, let f = ks.first else { return false }
        let kps: [KeyPath<MKey, Double?>] = [\.vol, \.bri, \.opa, \.con, \.sat, \.gam, \.hue, \.warm, \.sharp, \.blur, \.ang, \.eqL, \.eqM, \.eqH, \.exp, \.blk, \.wht, \.tnt, \.pan]
        for kp in kps where ks.contains(where: { abs(($0[keyPath: kp] ?? 1e9) - (f[keyPath: kp] ?? 1e9)) > 0.0001 }) { return true }
        return ks.contains { $0.crop != f.crop }
    }
    /// Вид анимации; у старых проектов без отметки — по признакам: плавная кривая или ровная скорость — готовый путь, все отрезки «ровно» — камера
    var motionKind: Int {
        if let k = animKind { return k }
        if pathSpline == true || linearKeys == true { return kind == .title ? 4 : 1 }
        if let ks = keys, ks.count >= 3, ks.allSatisfy({ $0.ease == 0 }) { return 3 }
        return 0
    }
    /// Рамка в кадре сдвигает весь путь, а не ключ на маркере: у готовой анимации и у ключей, которые меняют только громкость, яркость и т. п.
    /// Ручные ключи без движения (один ключ или ключи в одной точке) — правится ключ на маркере: так и начинают анимацию
    var frameMovesWhole: Bool { hasMotion ? motionKind != 0 : (animatesOther || motionKind != 0) }

    var isRev: Bool { reversed == true && (kind == .video || kind == .audio) }
    /// Время в исходнике для времени u от начала клипа на столе (с учётом разворота)
    func srcTime(at u: Double) -> Double { isRev ? outPoint - u * speed : inPoint + u * speed }
    var duration: Double { max(0.05, (outPoint - inPoint) / speed) }
    var end: Double { start + duration }
    var isVisual: Bool { kind == .video || kind == .image || kind == .title }
    var hasOwnSound: Bool { (kind == .video && hasAudio && !muted) || kind == .audio }
}

/// Закладка в файле: время в исходнике и заметка о том, что там
struct MMark: Identifiable, Codable, Equatable {
    var id = UUID()
    var time: Double
    var text: String
    var color: Int? = nil         // цвет закладки на линии времени (номер в палитре); у закладок файла не используется
    var obj: String? = nil        // закладка найденного объекта («Найти объекты…»): вид; такая закладка фиолетовая
    var pt: [Double]? = nil       // где объект стоял в кадре (доли, от левого верхнего угла): по этой точке строится маска
}

/// Папка библиотеки
struct MFolder: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
}

struct MProject: Codable, Equatable {
    var folders: [MFolder]? = nil
    var media: [MMedia] = []
    var clips: [MClip] = []
    var width = 1920
    var height = 1080
    var fps = 30
    var vTracks: Int? = nil       // число дорожек видео (nil — 3)
    var aTracks: Int? = nil       // число звуковых дорожек (nil — 3)
    var bookmarks: [MMark]? = nil // закладки на линии времени монтажа: время на столе и заметка
    var bookmarkLabels: Bool? = nil   // false — подписи закладок на линии времени скрыты
    var markIn: Double? = nil         // отметка «вход»: с неё начинается вывод части проекта
    var markOut: Double? = nil        // отметка «выход»
    var hideTracks: [String]? = nil   // дорожки видео с выключенной картинкой («V1»…): их клипы не видны, звук играет
    var soloVideoTracks: [String]? = nil   // если не пусто — видна картинка только этих дорожек видео (solo камеры)
    var lockTracks: [String]? = nil   // закрытые замком дорожки («V1», «A2»…): их клипы нельзя двигать и править
    var muteTracks: [String]? = nil   // дорожки без звука («V1», «A2»…)
    var soloTracks: [String]? = nil   // если не пусто — звучат только эти дорожки
    var masterVolume: Double? = nil   // общая громкость проекта (в просмотре — живой ползунок, в файл попадает при выводе)
    var duckOn: Bool? = nil           // дакинг: остальной звук притухает, пока говорит диктор
    var duckTracks: [Int]? = nil      // дорожки диктора: номера звуковых дорожек (A1 = 0), не сбиваются при добавлении дорожек видео
    var duckDepth: Double? = nil      // на сколько дБ притухать (по умолчанию 12)
    var duckAttack: Double? = nil     // мс, как быстро притухает (по умолчанию 120)
    var duckRelease: Double? = nil    // мс, как быстро возвращается (по умолчанию 700)
    var reviewID: String? = nil       // хранилище подробного разбора файлов («Каталог материала»): у каждого проекта своё
}

struct MError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

// MARK: - Настройки вывода

/// Те же настройки, что у конвертера видео: формат, кодек, качество, размер, режим звука
protocol VideoSettingsHolder: AnyObject {
    var format: VideoFormat { get set }
    var codec: Codec { get set }
    var quality: VideoQuality { get set }
    var size: VideoSize { get set }
    var sound: SoundMode { get set }
    var audioFormat: AudioFormat { get set }
    var audioKbps: Int { get set }
}

extension VideoConverter: VideoSettingsHolder {}

/// Скорость кодирования при выводе: быстрее — файл чуть больше при том же качестве
enum MSpeed: String, CaseIterable, Identifiable {
    case fast, balanced, best
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fast: return T("Быстро")
        case .balanced: return T("Обычная")
        case .best: return T("Лучше сжатие")
        }
    }
    var preset: String { self == .fast ? "veryfast" : (self == .balanced ? "medium" : "slow") }
}

final class MontageExportSettings: ObservableObject, VideoSettingsHolder {
    @Published var speed: MSpeed = MSpeed(rawValue: UserDefaults.standard.string(forKey: "montageExportSpeed") ?? "") ?? .balanced {
        didSet { UserDefaults.standard.set(speed.rawValue, forKey: "montageExportSpeed") }
    }
    /// Видеокарта и медиа-движок Мака (VideoToolbox): кодирование и чтение исходников в несколько раз быстрее; файл крупнее при том же качестве
    @Published var hardware: Bool = UserDefaults.standard.object(forKey: "montageExportHW") as? Bool ?? true {
        didSet { UserDefaults.standard.set(hardware, forKey: "montageExportHW") }
    }
    /// Выровнять громкость готового файла по стандарту (EBU R128), чтобы звук не был тише других роликов
    @Published var loudness: Bool = UserDefaults.standard.bool(forKey: "montageExportLoud") {
        didSet { UserDefaults.standard.set(loudness, forKey: "montageExportLoud") }
    }
    @Published var loudTarget: Double = UserDefaults.standard.object(forKey: "montageExportLUFS") as? Double ?? -16 {
        didSet { UserDefaults.standard.set(loudTarget, forKey: "montageExportLUFS") }
    }
    /// Вшить субтитры в картинку; если выключено — рядом с роликом кладётся файл .srt, а в картинке субтитров нет
    @Published var burnSubs: Bool = UserDefaults.standard.object(forKey: "montageExportBurnSubs") as? Bool ?? true {
        didSet { UserDefaults.standard.set(burnSubs, forKey: "montageExportBurnSubs") }
    }
    /// Готовый файл сразу класть в библиотеку проекта
    @Published var addToLibrary: Bool = UserDefaults.standard.object(forKey: "montageExportToLibrary") as? Bool ?? true {
        didSet { UserDefaults.standard.set(addToLibrary, forKey: "montageExportToLibrary") }
    }
    /// Свой битрейт видео вместо трёх режимов качества (Мбит/с, можно с запятой или точкой), как в конверторе
    @Published var customBitrate: Bool = UserDefaults.standard.bool(forKey: "montageExportCustomBitrate") {
        didSet { UserDefaults.standard.set(customBitrate, forKey: "montageExportCustomBitrate") }
    }
    @Published var bitrateMbps: String = UserDefaults.standard.string(forKey: "montageExportBitrateMbps") ?? "8" {
        didSet { UserDefaults.standard.set(bitrateMbps, forKey: "montageExportBitrateMbps") }
    }
    var bitrateValue: Double? {
        let t = bitrateMbps.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(t), v >= 0.1, v <= 200 else { return nil }
        return v
    }
    /// Кбит/с для кодека; nil — битрейт не задан (работает выбранное качество). У GIF и звука без видео битрейта нет
    var videoKbps: Int? {
        guard customBitrate, format != .gif, !soundOnly, let v = bitrateValue else { return nil }
        return Int((v * 1000).rounded())
    }
    /// Выводить только отрезок между отметками «вход» и «выход» (если они стоят)
    @Published var useRange = true
    /// Сборка составного клипа: 1 — обычный файл, 2 — файл с прозрачностью (ProRes 4444); размер, формат и громкость — как у проекта
    var compoundOut = 0
    @Published var format: VideoFormat { didSet { if !format.hasAudio { sound = .both } } }
    @Published var codec: Codec
    @Published var quality: VideoQuality
    @Published var size: VideoSize
    @Published var sound: SoundMode
    @Published var audioFormat: AudioFormat
    @Published var audioKbps: Int

    init() {
        let c = VideoConverter.shared
        format = c.format
        codec = c.codec
        quality = c.quality
        size = c.size == .custom ? .original : c.size
        sound = c.sound
        audioFormat = c.audioFormat
        audioKbps = c.audioKbps
    }

    var soundOnly: Bool { format.hasAudio && sound == .only }
    var ext: String { soundOnly ? audioFormat.ext : format.ext }
}

extension VideoConverter {
    /// Видеокодек и его настройки для выбранного формата (общие для конвертера и монтажа)
    /// videoKbps — свой битрейт видео (кбит/с): вместо шкалы качества кодек держит этот средний битрейт
    static func videoEncodeArgs(_ f: VideoFormat, codec: Codec, quality q: VideoQuality, preset: String = "slow", videoKbps: Int? = nil) -> [String] {
        // средний битрейт с небольшим запасом на сложные места (максимум в полтора раза выше)
        func rate(_ k: Int) -> [String] { ["-b:v", "\(k)k", "-maxrate", "\(k * 3 / 2)k", "-bufsize", "\(k * 2)k"] }
        switch f {
        case .gif:
            return ["-loop", "0"]
        case .avi:
            if let k = videoKbps { return ["-c:v", "mpeg4", "-b:v", "\(k)k", "-vtag", "xvid"] }
            return ["-c:v", "mpeg4", "-q:v", "\(q.mpeg4Q)", "-vtag", "xvid"]
        case .webm:
            if let k = videoKbps { return ["-c:v", "libvpx-vp9", "-b:v", "\(k)k", "-row-mt", "1", "-deadline", "good", "-cpu-used", "2"] }
            return ["-c:v", "libvpx-vp9", "-crf", "\(q.vp9CRF)", "-b:v", "0",
                    "-row-mt", "1", "-deadline", "good", "-cpu-used", "2"]
        default:
            if codec == .hevc {
                var a = ["-c:v", "libx265", "-preset", preset] + (videoKbps.map { rate($0) } ?? ["-crf", "\(q.crf(.hevc))"])
                // hvc1 — метка, без которой Apple не воспроизводит HEVC в MP4 и MOV
                if f != .mkv { a += ["-tag:v", "hvc1"] }
                a += ["-x265-params", "log-level=error"]
                return a
            }
            return ["-c:v", "libx264", "-preset", preset] + (videoKbps.map { rate($0) } ?? ["-crf", "\(q.crf(.h264))"]) + ["-profile:v", "high"]
        }
    }

    static func audioEncodeArgs(_ f: VideoFormat, quality q: VideoQuality) -> [String] {
        switch f {
        case .webm: return ["-c:a", "libopus", "-b:a", "128k"]
        case .avi: return ["-c:a", "libmp3lame", "-b:a", q.audioBitrate]
        default: return ["-c:a", "aac", "-b:a", q.audioBitrate]
        }
    }
}

// MARK: - Сборка команды ffmpeg

enum MontageRender {
    /// Копия файла таблицы цвета под безопасным именем (в путях фильтров ffmpeg спецсимволы мешают); обновляется, если исходный файл изменился
    static func safeLUT(_ path: String) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }
        let dir = MontageModel.projectDir.appendingPathComponent("Luts", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = try? fm.attributesOfItem(atPath: path)
        let mt = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let sz = (a?[.size] as? NSNumber)?.int64Value ?? 0
        let h = SHA256.hash(data: Data("\(path)|\(mt)|\(sz)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let ext = (path as NSString).pathExtension.lowercased() == "3dl" ? "3dl" : "cube"
        let dst = dir.appendingPathComponent("\(h).\(ext)")
        if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(atPath: path, toPath: dst.path) }
        return fm.fileExists(atPath: dst.path) ? dst.path : nil
    }

    enum Mode {
        case still(width: Int)
        case preview(width: Int)
        case export(MontageExportSettings)
    }

    struct Plan {
        var args: [String]
        var duration: Double
        var temp: [URL] = []
        func cleanup() { for u in temp { try? FileManager.default.removeItem(at: u) } }
    }

    private static func n(_ v: Double) -> String { String(format: "%.3f", v) }

    /// Выражение ffmpeg для значения между ключевыми кадрами; local — выражение «секунд от начала клипа»
    /// «Геометрия»: кадр w×h лежит в холсте с полями mx, my; фильтр perspective ставит углы холста так, чтобы углы кадра
    /// оказались в заданных точках (проективное преобразование по четырём углам, как у CIPerspectiveTransform в просмотре)
    static func quadFilter(_ c: MClip, _ ks: [MKey], time: String, w: Int, h: Int, mx: Int, my: Int, n: (Double) -> String) -> String {
        let base = c.quadAt([], 0)
        let animated = c.animQuad
        let still = c.quadAt(ks.isEmpty ? [] : [ks[0]], 0)
        // x0, y0, x1, y1, x2, y2, x3, y3: левый верхний, правый верхний, левый нижний, правый нижний
        let pts: [String] = (0..<8).map { i in
            let corner = i / 2, isX = i % 2 == 0
            let origin = Double(isX ? mx + (corner % 2) * w : my + (corner / 2) * h)
            let size = Double(isX ? w : h)
            let d = animated ? keyExpr(ks, local: time, ease: true) { ($0.quad?.count == 8 ? $0.quad! : base)[i] } : "(\(n(still[i])))"
            return "(\(n(origin))+\(d)*\(n(size)))"
        }
        // st(0…7) — углы; dx1 = x1−x3, dx2 = x2−x3, sx = x0−x1+x3−x2; st(8), st(9) — коэффициенты перспективы g, h
        let set = (0..<8).map { "st(\($0),\(pts[$0]))" }.joined(separator: ";")
        let dx1 = "(ld(2)-ld(6))", dx2 = "(ld(4)-ld(6))", sx = "(ld(0)-ld(2)+ld(6)-ld(4))"
        let dy1 = "(ld(3)-ld(7))", dy2 = "(ld(5)-ld(7))", sy = "(ld(1)-ld(3)+ld(7)-ld(5))"
        let den = "(\(dx1)*\(dy2)-\(dx2)*\(dy1))"
        let solve = set + ";st(8,(\(sx)*\(dy2)-\(dx2)*\(sy))/\(den));st(9,(\(dx1)*\(sy)-\(sx)*\(dy1))/\(den))"
        // куда попадает точка (u, v) в долях кадра
        func map(_ u: Double, _ v: Double, _ isX: Bool) -> String {
            let o = isX ? 0 : 1
            let a = "(ld(\(2 + o))-ld(\(o))+ld(8)*ld(\(2 + o)))", b = "(ld(\(4 + o))-ld(\(o))+ld(9)*ld(\(4 + o)))"
            return "(\(a)*(\(n(u)))+\(b)*(\(n(v)))+ld(\(o)))/(ld(8)*(\(n(u)))+ld(9)*(\(n(v)))+1)"
        }
        let u0 = -Double(mx) / Double(w), u1 = 1 - u0, v0 = -Double(my) / Double(h), v1 = 1 - v0
        let canvas = [(u0, v0), (u1, v0), (u0, v1), (u1, v1)]
        var q = ""
        for (i, p) in canvas.enumerated() { q += "x\(i)='\(solve);\(map(p.0, p.1, true))':y\(i)='\(solve);\(map(p.0, p.1, false))':" }
        return "perspective=\(q)sense=destination:interpolation=linear:eval=frame"
    }

    static func keyExpr(_ keys: [MKey], local: String, ease: Bool, spline: Bool = false, _ val: (MKey) -> Double) -> String {
        let ks = keys.sorted { $0.t < $1.t }
        guard let last = ks.last else { return "0" }
        var e = "(\(n(val(last))))"
        if ks.count > 1 {
            for i in stride(from: ks.count - 2, through: 0, by: -1) {
                let a = ks[i], b = ks[i + 1]
                let u = "clip((\(local)-(\(n(a.t))))/\(n(max(0.001, b.t - a.t))),0,1)"
                let f = MEase.shapeExpr(u, a, def: ease)
                if spline && ks.count >= 3 {
                    let p1 = val(a), p2 = val(b)
                    let p0 = i > 0 ? val(ks[i - 1]) : 2 * p1 - p2
                    let p3 = i + 2 < ks.count ? val(ks[i + 2]) : 2 * p2 - p1
                    let ca = 2 * p1, cb = p2 - p0, cc = 2 * p0 - 5 * p1 + 4 * p2 - p3, cd = -p0 + 3 * p1 - 3 * p2 + p3
                    e = "if(lt(\(local),\(n(b.t))),0.5*((\(n(ca)))+\(f)*((\(n(cb)))+\(f)*((\(n(cc)))+\(f)*(\(n(cd)))))),\(e))"
                } else {
                    e = "if(lt(\(local),\(n(b.t))),(\(n(val(a))))+(\(n(val(b) - val(a))))*\(f),\(e))"
                }
            }
        }
        return e
    }
    /// Скрипт для sendcmd/asendcmd: параметры фильтра меняются от ключа к ключу (то, что нельзя записать выражением).
    /// Время — секунды цепочки клипа (ключ на отметке t клипа — на t − off); между ключами значение идёт плавно, с замедлением у ключей
    static func cmdScript(_ keys: [MKey], off: Double, target: String, params: [(String, Double)], base: Double,
                                  _ val: (MKey) -> Double?) -> String {
        let ks = keys.sorted { $0.t < $1.t }
        guard !ks.isEmpty else { return "" }
        func v(_ k: MKey) -> Double { val(k) ?? base }
        var intervals: [String] = []
        for i in 0..<(ks.count - 1) {
            let a = ks[i], b = ks[i + 1]
            let ta = a.t - off, tb = b.t - off
            if tb <= 0.0005 { continue }
            let d = max(0.001, b.t - a.t)
            let u = "((T-(\(n(ta))))/\(n(d)))"
            let ease = "(\(u)*\(u)*(3-2*\(u)))"
            // у каждой команды свой флаг: пишем «[expr]» перед целью
            let withFlag = params.map { p in
                "[expr] \(target) \(p.0) (\(n(p.1 * v(a))))+(\(n(p.1 * (v(b) - v(a)))))*\(ease)"
            }.joined(separator: ",")
            intervals.append("\(n(max(0, ta)))-\(n(tb)) \(withFlag)")
        }
        let last = ks[ks.count - 1]
        let start = max(0, last.t - off)
        let fin = params.map { "[enter] \(target) \($0.0) \(n($0.1 * v(last)))" }.joined(separator: ",")
        intervals.append("\(n(start)) \(fin)")
        return intervals.joined(separator: ";")
    }
    static func even(_ v: Int) -> Int { max(2, v - v % 2) }

    static func fontPath() -> String? {
        ["/System/Library/Fonts/Supplemental/Arial.ttf", "/System/Library/Fonts/Helvetica.ttc", "/Library/Fonts/Arial.ttf"]
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Атемпо принимает 0.5…2 за раз, поэтому большая или малая скорость раскладывается на несколько
    static func tempoChain(_ speed: Double) -> [String] {
        guard abs(speed - 1) > 0.001 else { return [] }
        var out: [String] = []
        var s = speed
        while s > 2.0 { out.append("atempo=2.0"); s /= 2 }
        while s < 0.5 { out.append("atempo=0.5"); s /= 0.5 }
        out.append("atempo=\(n(s))")
        return out
    }

    private struct VC {
        var c: MClip
        var index: Int          // номер входа ffmpeg (-1 у титров)
        var s: Double           // начало на отрезке вывода
        var e: Double           // конец на отрезке вывода
        var cs: Double          // начало видимой части на общей шкале
        var srcIn: Double
        var srcSpan: Double
        var maskIndex = -1      // вход с кадрами маски по человеку и предмету
        var fxMasks: [Int] = [] // входы масок эффектов «Панели эффектов», по порядку эффектов
        var tmaskIndex = -1     // вход с картинкой-маской перехода
    }

    /// Клип, поверх которого идёт переход: на той же дорожке, а если там никого нет — на другой дорожке видео или картинка,
    /// которая началась раньше и закончилась внутри этого клипа (переход идёт по всему их нахлёсту)
    static func transitionPrev(_ c: MClip, among all: [MClip]) -> MClip? {
        if let p = all.filter({ $0.track == c.track && $0.isVisual && $0.id != c.id && $0.start < c.start && $0.end > c.start + 0.001 })
            .max(by: { $0.start < $1.start }) { return p }
        guard c.kind == .video || c.kind == .image else { return nil }
        return all.filter { $0.id != c.id && $0.track != c.track && ($0.kind == .video || $0.kind == .image)
                && $0.start < c.start - 0.001 && $0.end > c.start + 0.05 && $0.end <= c.end + 0.001 }
            .max(by: { $0.end < $1.end })
    }

    /// Переход в начале клипа: тип, длительность и клип, поверх которого он идёт (если есть)
    static func transitionIn(_ c: MClip, among all: [MClip]) -> (type: MTransition, d: Double, prev: MClip?)? {
        guard c.isVisual, c.transition != .none else { return nil }
        let prev = transitionPrev(c, among: all)
        let d: Double
        if let p = prev { d = min(3.0, min(p.end, c.end) - c.start) } else { d = min(c.transitionDur ?? 0.6, c.duration / 2) }
        guard d >= 0.05 else { return nil }
        return (c.transition, d, prev)
    }

    /// Звук, заехавший на соседний звук той же дорожки (звук клипа с переходом): проявление на длину нахлёста с левым
    /// и затухание под следующий (с какого места от начала клипа и сколько); nil — нахлёстов нет
    static func audioOverlap(_ c: MClip, among all: [MClip]) -> (inD: Double, outAt: Double, outD: Double)? {
        guard c.kind == .audio else { return nil }
        let same = all.filter { $0.id != c.id && $0.track == c.track && $0.kind == .audio }
        let inD = max(0, (same.filter { $0.start < c.start - 0.001 && $0.end > c.start + 0.01 }.map { $0.end }.max() ?? c.start) - c.start)
        var outAt = 0.0, outD = 0.0
        if let nx = same.filter({ $0.start > c.start + 0.001 && $0.start < c.end - 0.01 }).min(by: { $0.start < $1.start }) {
            outAt = nx.start - c.start; outD = c.end - nx.start
        }
        return inD > 0.01 || outD > 0.01 ? (inD, outAt, outD) : nil
    }

    /// Следующий клип, который перекрывает конец этого и имеет переход
    static func transitionOut(_ c: MClip, among all: [MClip]) -> (next: MClip, type: MTransition, d: Double)? {
        let nexts = all.filter { $0.id != c.id && $0.start > c.start && $0.start < c.end - 0.001 && $0.transition != .none && $0.isVisual }
        let hits = nexts.compactMap { b -> (MClip, (type: MTransition, d: Double, prev: MClip?))? in
            guard let tr = transitionIn(b, among: all), tr.prev?.id == c.id else { return nil }
            return (b, tr)
        }
        guard let h = hits.min(by: { $0.0.start < $1.0.start }) else { return nil }
        return (h.0, h.1.type, h.1.d)
    }

    /// Объектив, мерцание и шум: в самом начале цепочки клипа, пока кадр не тронут цветом и размером
    static func sourceFx(_ k: MColorAdj, video: Bool, n: (Double) -> String) -> [String] {
        var f: [String] = []
        // искажение объектива — не здесь, а в MFx.geometryLines: картой переноса, которая всегда заполняет кадр (без чёрных краёв)
        if video, k.deflicker > 0.01 {
            f.append("deflicker=size=\(3 + Int((k.deflicker * 30).rounded())):mode=am")      // среднее по нескольким кадрам: чем больше, тем ровнее
        }
        if video, k.denoiseS > 0.01 || k.denoiseT > 0.01 {
            f.append("hqdn3d=luma_spatial=\(n(k.denoiseS * 40)):chroma_spatial=\(n(k.denoiseS * 30)):luma_tmp=\(n(k.denoiseT * 60)):chroma_tmp=\(n(k.denoiseT * 45))")
        }
        return f
    }

    /// Цепочка фильтров корректирующего слоя (пусто, если слой ничего не меняет)
    static func adjustmentFilters(_ c: MClip, n: (Double) -> String) -> [String] {
        var f: [String] = []
        if let lp = c.color?.lut, let safe = safeLUT(lp) { f.append("lut3d=file='\(safe)':interp=tetrahedral") }
        if let k = c.color {
            if abs(k.exposure) > 0.01 {
                let e = n(pow(2, k.exposure))
                f.append("lutrgb=r='clip(val*\(e),minval,maxval)':g='clip(val*\(e),minval,maxval)':b='clip(val*\(e),minval,maxval)'")
            }
            if k.blackPoint > 0.003 || k.whitePoint < 0.997 {
                let b = n(min(0.5, max(0, k.blackPoint))), w = n(max(k.blackPoint + 0.05, min(1, k.whitePoint)))
                f.append("colorlevels=rimin=\(b):gimin=\(b):bimin=\(b):rimax=\(w):gimax=\(w):bimax=\(w)")
            }
            if abs(k.brightness) > 0.001 || abs(k.contrast - 1) > 0.001 || abs(k.saturation - 1) > 0.001 || abs(k.gamma - 1) > 0.001 {
                f.append("eq=brightness=\(n(k.brightness)):contrast=\(n(k.contrast)):saturation=\(n(k.saturation)):gamma=\(n(k.gamma))")
            }
            if abs(k.hue) > 0.5 { f.append("hue=h=\(n(k.hue))") }
            if abs(k.warmth) > 0.001 {
                let w = n(k.warmth * 0.3), cw = n(-k.warmth * 0.3)
                f.append("colorbalance=rs=\(w):bs=\(cw):rm=\(w):bm=\(cw):rh=\(w):bh=\(cw)")
            }
            if abs(k.tint) > 0.003 {
                let g = n(-k.tint * 0.3), rb = n(k.tint * 0.15)
                f.append("colorbalance=rs=\(rb):gs=\(g):bs=\(rb):rm=\(rb):gm=\(g):bm=\(rb):rh=\(rb):gh=\(g):bh=\(rb)")
            }
            if k.lift?.isActive == true || k.mid?.isActive == true || k.gain?.isActive == true {
                let a = (k.lift ?? MWheel()).rgb, b = (k.mid ?? MWheel()).rgb, g = (k.gain ?? MWheel()).rgb
                f.append("colorbalance=rs=\(n(a.r)):gs=\(n(a.g)):bs=\(n(a.b)):rm=\(n(b.r)):gm=\(n(b.g)):bm=\(n(b.b)):rh=\(n(g.r)):gh=\(n(g.g)):bh=\(n(g.b))")
            }
            if let cv = k.curves, cv.isActive {
                func pts(_ p: [MPt]) -> String { p.sorted { $0.x < $1.x }.map { "\(n($0.x))/\(n($0.y))" }.joined(separator: " ") }
                var parts: [String] = []
                for (name, arr) in [("master", cv.master), ("red", cv.red), ("green", cv.green), ("blue", cv.blue)] where !MCurves.isFlat(arr) {
                    parts.append("\(name)='\(pts(arr))'")
                }
                f.append("curves=" + parts.joined(separator: ":"))
            }
            if k.sharpness > 0.001 { f.append("unsharp=5:5:\(n(k.sharpness * 1.5))") }
            if k.blur > 0.01 { f.append("gblur=sigma=\(n(k.blur))") }
            if k.mosaic > 0.01 { let b = n(1 + k.mosaic * 59); f.append("scale=w='max(2,trunc(iw/\(b)/2)*2)':h='max(2,trunc(ih/\(b)/2)*2)':flags=area,scale=w='trunc(iw*\(b)/2)*2':h='trunc(ih*\(b)/2)*2':flags=neighbor") }
        }
        if let v = c.vignette, v > 0.01 { f.append("vignette=angle=\(n(0.2 + v * 0.9)):mode=forward:eval=init") }
        return f
    }

    static func plan(_ project: MProject, tools t: FFTools, from t0: Double, to t1: Double, mode: Mode, tempDir: URL) throws -> Plan {
        let planTag = String(UUID().uuidString.prefix(8))
        let ctx = 3.5                                   // запас, чтобы перед нужным местом попали переходы и затухания
        var exportSettings: MontageExportSettings?
        var isStill = false, isExport = false
        var W = project.width, H = project.height
        let fps = max(1, project.fps)
        switch mode {
        case .still(let w), .preview(let w):
            if case .still = mode { isStill = true }
            let k = Double(w) / Double(max(1, W))
            W = even(Int(Double(W) * k)); H = even(Int(Double(H) * k))
        case .export(let s):
            exportSettings = s
            isExport = true
            // сразу собираем в итоговом размере, а не в размере проекта с уменьшением в конце — так быстрее
            if let side = s.size.side, s.format != .gif {
                if W >= H { let nh = min(side, H); W = even(Int((Double(W) * Double(nh) / Double(H)).rounded())); H = nh }
                else { let nw = min(side, W); H = even(Int((Double(H) * Double(nw) / Double(W)).rounded())); W = nw }
                H = even(H)
            }
        }
        let a = isExport ? max(0, t0) : max(0, t0 - ctx)       // вывод начинается ровно с t0 (с отметки «вход» или с нуля)
        let b = max(t1, a + 0.1)
        let D = b - a
        let skip = isExport ? 0 : t0 - a
        let soundOnly = exportSettings?.soundOnly ?? false

        // чтение исходников видеокартой — только при выводе и если сборка ffmpeg умеет VideoToolbox
        var isPreviewMode = false
        if case .preview = mode { isPreviewMode = true }
        let useHWDecode = ((isExport && exportSettings?.hardware == true && exportSettings?.compoundOut == 0) || (isPreviewMode && MontageModel.previewHardwareDecode)) && t.has(encoder: "h264_videotoolbox")
        // видимые клипы
        let transparentBase = exportSettings?.compoundOut == 2          // составной клип с прозрачностью: подложка кадра прозрачная
        var vcs: [VC] = []
        var inputs: [String] = []
        var inputCount = 0
        var temps: [URL] = []
        // порядок наложения: по дорожкам снизу вверх; клип, у которого переход идёт поверх клипа с дорожки выше, рисуется сразу после того клипа
        func drawKey(_ c: MClip) -> (Int, Double, Int) {
            if c.transition != .none, let p = transitionPrev(c, among: project.clips), p.track > c.track { return (p.track, p.start, 1) }
            return (c.track, c.start, 0)
        }
        let sorted = project.clips.sorted { drawKey($0) < drawKey($1) }
        for c in sorted where c.end > a + 0.001 && c.start < b - 0.001 {
            let cs = max(c.start, a), ce = min(c.end, b)
            var v = VC(c: c, index: -1, s: cs - a, e: ce - a, cs: cs,
                       srcIn: c.inPoint + (cs - c.start) * c.speed, srcSpan: (ce - cs) * c.speed)
            // развёрнутый клип: на столе видна его часть [cs, ce], в исходнике это отрезок от (out − до ce) до (out − до cs), играется задом наперёд
            if c.isRev { v.srcIn = max(c.inPoint, c.outPoint - (ce - c.start) * c.speed) }
            if c.freeze == true { v.srcIn = c.freezeAt ?? c.inPoint; v.srcSpan = 0.5 }
            switch c.kind {
            case .title:
                if c.sub == true, exportSettings?.burnSubs == false { continue }
                if let ps = c.plate, let st = MPlateStyle(rawValue: ps) {
                    if soundOnly { continue }
                    let pw = max(32, Int((Double(W) * (c.plateW ?? 0.8)).rounded())), ph = max(32, Int((Double(H) * (c.plateH ?? 0.2)).rounded()))
                    guard let f = mtPlateFile(st, w: pw, h: ph, look: c.plateLook) else { continue }
                    inputs += ["-loop", "1", "-framerate", "\(fps)", "-t", n(ce - cs), "-i", f.path]
                    v.index = inputCount; inputCount += 1
                }
            case .image:
                if soundOnly { continue }
                guard FileManager.default.fileExists(atPath: c.path) else { throw MError(Tf("Не найден файл: %@", c.name)) }
                inputs += ["-loop", "1", "-framerate", "\(fps)", "-t", n(ce - cs), "-i", mtFFmpegImage(c.path)]
                v.index = inputCount; inputCount += 1
            case .video, .audio:
                if soundOnly && !c.hasOwnSound { continue }
                if isStill && c.kind == .audio { continue }
                guard FileManager.default.fileExists(atPath: c.path) else { throw MError(Tf("Не найден файл: %@", c.name)) }
                // видеокарта читает не всё (например, MPEG-4 не берёт): только известные кодеки, иначе ffmpeg падает с ошибкой
                if useHWDecode && c.kind == .video, ["h264", "hevc", "prores"].contains(project.media.first(where: { $0.path == c.path })?.codec ?? "") {
                    inputs += ["-hwaccel", "videotoolbox"]
                }
                // просмотр и кадры собираются по лёгкой копии (прокси), если она готова; вывод — всегда по исходнику
                let srcPath = (isExport || !MProxy.enabled) ? c.path : (MProxy.lookup(c.path) ?? c.path)
                inputs += ["-ss", n(v.srcIn), "-t", n(v.srcSpan), "-i", srcPath]
                v.index = inputCount; inputCount += 1
                // маска по человеку и предмету: готовые кадры маски идут вторым входом, с того же места исходника
                func addMask(_ am: MAutoMask) throws -> Int {
                    if am.hand?.isEmpty == false {          // ручные фигуры (и автоматическая под ними): кадры рисуются сейчас, с начала этого куска
                        let r = try MHand.render(am, from: v.srcIn, span: v.srcSpan + 0.5)
                        if r.still { inputs += ["-loop", "1", "-framerate", "\(am.fps)", "-t", n(v.srcSpan + 0.5), "-i", r.dir + "/m00000.png"] }
                        else { inputs += ["-framerate", "\(am.fps)", "-start_number", "0", "-t", n(v.srcSpan + 0.5), "-i", r.dir + "/m%05d.png"] }
                    } else {
                        let k = max(0, Int(((v.srcIn - am.from) * Double(am.fps)).rounded(.down)))
                        inputs += ["-framerate", "\(am.fps)", "-start_number", "\(k)", "-t", n(v.srcSpan + 0.5), "-i", am.dir + "/m%05d.png"]
                    }
                    inputCount += 1
                    return inputCount - 1
                }
                if !soundOnly, let am = c.activeMask {
                    v.maskIndex = try addMask(am)
                    for it in MFxStack.active(c) { if let fm = MFxStack.maskFor(it, c) { let k = try addMask(fm); v.fxMasks.append(k) } }
                }
            }
            if !soundOnly, c.isVisual, c.transition == .mask, let mp = c.transitionMask, FileManager.default.fileExists(atPath: mp) {
                inputs += ["-loop", "1", "-framerate", "\(fps)", "-t", n(ce - cs + 0.2), "-i", mp]
                v.tmaskIndex = inputCount; inputCount += 1
            }
            vcs.append(v)
        }

        var parts: [String] = []
        var fontOK = false
        if let f = fontPath(), t.filters.contains(" drawtext ") { fontOK = !f.isEmpty }

        // видео
        var haveVideo = false
        if !soundOnly {
            parts.append(transparentBase ? "color=c=black@0:s=\(W)x\(H):r=\(fps):d=\(n(D)),format=yuva444p[base]" : "color=c=black:s=\(W)x\(H):r=\(fps):d=\(n(D)),format=yuv420p[base]")
            var cur = "base"
            var step = 0
            // HDR → обычный цвет; zscale требует чётные размеры для 4:2:0 — нечётный кадр (после обрезки или уменьшения) сначала подравнивается
            // HDR → обычный цвет как у Apple («Фото», QuickTime): опорный белый HDR (203 нита) — белый обычного видео, средние тона не трогаются,
            // сжимаются только яркие блики (mobius), насыщенность сохраняется
            // по таблице, снятой с системы: вывод совпадает с оригиналом в окне просмотра
            func toneMap(_ c: MClip) -> String { "scale=trunc(iw/2)*2:trunc(ih/2)*2," + MEngineHDR.ffmpegToSDR(pq: c.hdrPQ == true) }
            // появление и уход титра и подложки: заезд сбоку, масштаб текста, «стирание» подложки; tv — имя времени в выражении ("t", у geq — "T")
            func animTerms(_ c: MClip, tv: String = "t") -> (dx: String, dy: String, sc: String?, wipe: String?)? {
                guard c.animIn != nil || c.animOut != nil else { return nil }
                let s0 = c.start - a, e0 = c.end - a
                let d = max(0.1, min(c.animDur ?? 0.6, c.duration / 2))
                func ease(_ u: String) -> String { "(\(u)*\(u)*(3-2*\(u)))" }
                let ein = ease("clip((\(tv)-\(n(s0)))/\(n(d)),0,1)"), eout = ease("clip((\(n(e0))-\(tv))/\(n(d)),0,1)")
                func dir(_ k: String?) -> (Int, Int) {
                    switch k { case "left": return (-1, 0); case "right": return (1, 0); case "top": return (0, -1); case "bottom": return (0, 1); default: return (0, 0) }
                }
                let di = dir(c.animIn), dout = dir(c.animOut)
                func axis(_ ai: Int, _ ao: Int, _ size: Int) -> String {
                    var terms: [String] = []
                    if ai != 0 { terms.append("\(ai * size)*(1-\(ein))") }
                    if ao != 0 { terms.append("\(ao * size)*(1-\(eout))") }
                    return terms.isEmpty ? "0" : terms.joined(separator: "+")
                }
                func both(_ key: String) -> String? {
                    let p = [c.animIn == key ? ein : nil, c.animOut == key ? eout : nil].compactMap { $0 }
                    return p.isEmpty ? nil : p.joined(separator: "*")
                }
                return (axis(di.0, dout.0, W), axis(di.1, dout.1, H), both("zoom").map { "max(0.02,\($0))" }, both("wipe"))
            }
            let hiddenSet = Set(project.hideTracks ?? []), soloV = Set(project.soloVideoTracks ?? [])
            for v in vcs where v.c.isVisual && v.c.off != true && (soloV.isEmpty ? !hiddenSet.contains(MTracks.name(v.c.track)) : soloV.contains(MTracks.name(v.c.track))) {
                let c = v.c
                step += 1
                let next = "o\(step)"
                if c.kind == .title, c.adj == true, let hd = c.hide {
                    parts += MontageRender.hideGraph(c, hd, step: step, cur: cur, next: next, a: a, W: W, H: H, fps: fps, D: D, s: v.s, e: v.e, n: n)
                    cur = next
                    continue
                }
                if c.kind == .title, c.adj == true {
                    // корректирующий слой: копия всего, что собрано под ним, проходит через цвет, размытие и виньетку и ложится обратно на время слоя
                    let fl = MontageRender.adjustmentFilters(c, n: n)
                    let fxs = MFxStack.active(c)
                    if fl.isEmpty && fxs.isEmpty { continue }
                    parts.append("[\(cur)]split[ja\(step)][jb\(step)]")
                    if fxs.isEmpty {
                        parts.append("[jb\(step)]\(fl.joined(separator: ","))[jc\(step)]")
                    } else {
                        // «Панель эффектов» — после цвета слоя; области — в долях кадра проекта
                        var src = "jb\(step)"
                        if !fl.isEmpty { parts.append("[jb\(step)]\(fl.joined(separator: ","))[jd\(step)]"); src = "jd\(step)" }
                        parts += MFxStack.lines(c, items: fxs, tag: "jx\(step)", inL: src, outL: "jc\(step)", loc: "(T-\(n(c.start - a)))", kw: Double(W) / 1920, n: n)
                    }
                    parts.append("[ja\(step)][jc\(step)]overlay=eof_action=pass:enable='between(t,\(n(v.s)),\(n(v.e)))'[\(next)]")
                    cur = next
                    continue
                }
                if c.kind == .title, let ps = c.plate, let st = MPlateStyle(rawValue: ps) {
                    // графическая подложка: готовая картинка, положение — центр (tx, ty) в долях кадра
                    guard v.index >= 0 else { continue }
                    _ = st
                    let pw = max(32, Int((Double(W) * (c.plateW ?? 0.8)).rounded())), ph = max(32, Int((Double(H) * (c.plateH ?? 0.2)).rounded()))
                    let px = Int((Double(W) * (c.tx ?? 0.5)).rounded()) - pw / 2, py = Int((Double(H) * (c.ty ?? 0.5)).rounded()) - ph / 2
                    var pf = ["format=rgba"]
                    if let po = c.plateOpacity, po < 0.995 { pf.append("colorchannelmixer=aa=\(n(max(0, po)))") }
                    if c.animOpa || abs((c.opacity ?? 1) - 1) > 0.001 {
                        // непрозрачность титра (по ключам — командами по времени куска)
                        pf.append("colorchannelmixer@op\(step)=aa=\(n(max(0, min(1, c.opacity ?? 1))))")
                        if c.animOpa {
                            let sc = Self.cmdScript(c.keys ?? [], off: v.cs - c.start, target: "colorchannelmixer@op\(step)", params: [("aa", 1)], base: c.opacity ?? 1) { $0.opa.map { max(0, min(1, $0)) } }
                            if !sc.isEmpty { pf.insert("sendcmd=c='\(sc)'", at: pf.count - 1) }
                        }
                    }
                    // затухание — по настоящим началу и концу клипа, а не по границам куска просмотра (иначе на стыке кусков подложка гасла и появлялась снова)
                    let fi = min(c.fadeIn, c.duration / 2), fo = min(c.fadeOut, c.duration / 2)
                    if fi > 0.01, c.start >= v.cs - 0.001 { pf.append("fade=t=in:st=0:d=\(n(fi)):alpha=1") }
                    if fo > 0.01, c.end - fo < v.cs + (v.e - v.s) + 0.001 { pf.append("fade=t=out:st=\(n(max(0, c.end - fo - v.cs))):d=\(n(fo)):alpha=1") }
                    pf.append("setpts=PTS+\(n(v.s))/TB")
                    var ox = "\(px)", oy = "\(py)"
                    if c.animIn != nil || c.animOut != nil {
                        if let w = animTerms(c, tv: "T")?.wipe {
                            pf.append("format=gbrap")
                            pf.append("geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='if(lt(X,W*(\(w))),alpha(X,Y),0)'")
                            pf.append("format=rgba")
                        }
                        if let an = animTerms(c) { ox = "\(px)+\(an.dx)"; oy = "\(py)+\(an.dy)" }
                    }
                    parts.append("[\(v.index):v]" + pf.joined(separator: ",") + "[pl\(step)]")
                    parts.append("[\(cur)][pl\(step)]overlay=x='\(ox)':y='\(oy)':eof_action=pass:enable='gte(t,\(n(v.s)))*lt(t,\(n(v.e)))'[\(next)]")
                    cur = next
                    haveVideo = true
                    continue
                }
                if c.kind == .title {
                    guard fontOK, let defFont = fontPath() else { continue }
                    let font = MFonts.file(family: c.fontName, bold: c.bold == true, italic: c.italic == true) ?? defFont
                    let txt = c.text.isEmpty ? " " : c.text
                    let file = tempDir.appendingPathComponent("title-\(c.id.uuidString)-\(planTag).txt")      // у каждой сборки свой файл: параллельная сборка не удаляет чужой
                    try? txt.write(to: file, atomically: true, encoding: .utf8)
                    temps.append(file)
                    let col = c.textPos % 3, row = c.textPos / 3
                    var x = col == 0 ? "24" : (col == 1 ? "(w-text_w)/2" : "w-text_w-24")
                    var y = row == 0 ? "24" : (row == 1 ? "(h-text_h)/2" : "h-text_h-24")
                    let titleKeys = c.keys ?? []
                    if titleKeys.isEmpty, let tx = c.tx, let ty = c.ty {
                        x = "24+(w-text_w-48)*\(n(tx))"
                        y = "24+(h-text_h-48)*\(n(ty))"
                    }
                    // анимированный титр рисуется на крупном прозрачном холсте и уменьшается — так движение идёт долями пикселя, а не рывками
                    let rotated = c.animAng || abs(c.angle ?? 0) > 0.05
                    let ss = (titleKeys.isEmpty && !rotated) ? 1 : (W <= 800 ? 4 : 2)
                    if !titleKeys.isEmpty {
                        let o = c.start - a
                        let lt = o >= 0 ? "(t-\(n(o)))" : "(t+\(n(-o)))"
                        x = "\(24 * ss)+(w-text_w-\(48 * ss))*" + keyExpr(titleKeys, local: lt, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.x }
                        y = "\(24 * ss)+(h-text_h-\(48 * ss))*" + keyExpr(titleKeys, local: lt, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.y }
                    }
                    var alpha = ""
                    let fi = min(c.fadeIn, c.duration / 2), fo = min(c.fadeOut, c.duration / 2)
                    var opaE = ""
                    if c.animOpa, let ks = c.keys {
                        let o = c.start - a
                        let lt = o >= 0 ? "(t-\(n(o)))" : "(t+\(n(-o)))"
                        opaE = "clip(\(keyExpr(ks, local: lt, ease: true) { $0.opa ?? (c.opacity ?? 1) }),0,1)"
                    } else if abs((c.opacity ?? 1) - 1) > 0.001 { opaE = n(max(0, min(1, c.opacity ?? 1))) }
                    if !opaE.isEmpty, fi <= 0.01, fo <= 0.01 { alpha = ":alpha='\(opaE)'" }
                    if fi > 0.01 || fo > 0.01 {
                        // настоящие начало и конец титра (в времени куска), а не обрезанные границей куска просмотра:
                        // иначе на стыке кусков титр гаснет и появляется снова
                        let s0 = c.start - a, e0 = c.end - a
                        var expr = "1"
                        if fo > 0.01 { expr = "if(gt(t,\(n(e0 - fo))),(\(n(e0))-t)/\(n(fo)),\(expr))" }
                        if fi > 0.01 { expr = "if(lt(t,\(n(s0 + fi))),(t-\(n(s0)))/\(n(fi)),\(expr))" }
                        alpha = opaE.isEmpty ? ":alpha='\(expr)'" : ":alpha='(\(expr))*\(opaE)'"
                    }
                    var sizeStr = "\(max(8, Int(Double(H) * c.textSize)) * ss)"
                    if c.animSize, let ks = c.keys {
                        let o = c.start - a
                        let lt = o >= 0 ? "(t-\(n(o)))" : "(t+\(n(-o)))"
                        sizeStr = "'max(\(8 * ss),(\(keyExpr(ks, local: lt, ease: c.linearKeys != true) { $0.tsize ?? c.textSize }))*\(H * ss))'"
                    }
                    if titleKeys.isEmpty, !rotated, c.crawl != true, let an = animTerms(c) {
                        x = "(\(x))+\(an.dx)"; y = "(\(y))+\(an.dy)"
                        if let sc = an.sc { sizeStr = "'max(8,\(max(8, Int(Double(H) * c.textSize)) * ss)*\(sc))'" }
                    }
                    let shadow = c.shadow == false ? "" : ":shadowcolor=black@0.7:shadowx=\(2 * ss):shadowy=\(2 * ss)"
                    let align = c.textAlign == 1 ? ":text_align=center" : (c.textAlign == 2 ? ":text_align=right" : "")
                    // контур и плашка (художественные титры из библиотеки)
                    var extra = ""
                    if let ow = c.outline, ow > 0 {
                        let bw = max(1, Int((Double(H) * c.textSize * Double(ss) * ow).rounded()))
                        extra += ":borderw=\(bw):bordercolor=\(mtSafeFFColor(c.outlineColor ?? "black"))"
                    }
                    if let bc = c.boxColor {
                        extra += ":box=1:boxcolor=\(mtSafeFFColor(bc)):boxborderw=\(max(1, Int(Double(H) * c.textSize * Double(ss) * 0.25)))"
                    }
                    let draw = "drawtext=fontfile='\(font)':textfile='\(file.path)':fontsize=\(sizeStr):fontcolor=\(c.textColor)\(shadow)\(extra)\(align):x='\(x)':y='\(y)'\(alpha)"
                    if c.crawl == true {
                        // наклонная строка: текст ползёт снизу вверх по плоскому холсту, холст сужается кверху (перспектива)
                        let o = c.start - a
                        let lt = o >= 0 ? "(t-\(n(o)))" : "(t+\(n(-o)))"
                        let cy = "\(H)-(\(H)+text_h)*\(lt)/\(n(max(0.1, c.duration)))"
                        let fs = max(8, Int(Double(H) * c.textSize))
                        let drawCr = "drawtext=fontfile='\(font)':textfile='\(file.path)':fontsize=\(fs):fontcolor=\(c.textColor):line_spacing=\(fs / 3):text_align=center\(extra)\(align):x='(w-text_w)/2':y='\(cy)'\(alpha)"
                        let tw = Double(W), th = Double(H)
                        let persp = "perspective=x0=\(n(tw * 0.38)):y0=\(n(th * 0.12)):x1=\(n(tw * 0.62)):y1=\(n(th * 0.12)):x2=0:y2=\(H):x3=\(W):y3=\(H):sense=destination:interpolation=linear"
                        // затухание вдали: прозрачность растёт от горизонта (верх трапеции) вниз; маска считается один раз и повторяется
                        let y0 = th * 0.12, y1 = th * 0.55
                        parts.append("color=c=black@0:s=\(W)x\(H):r=\(fps):d=\(n(D)),format=rgba,\(drawCr),\(persp),format=rgba,split=2[cra\(step)][crb\(step)]")
                        parts.append("[cra\(step)]alphaextract[cral\(step)]")
                        parts.append("color=c=black:s=\(W)x\(H):r=\(fps):d=\(n(1.0 / Double(fps))),format=gray,geq=lum='255*clip((Y-\(n(y0)))/\(n(y1 - y0)),0,1)',loop=loop=-1:size=1,setpts=N/(\(fps)*TB)[crm\(step)]")
                        parts.append("[cral\(step)][crm\(step)]blend=all_mode=multiply[cram\(step)]")
                        parts.append("[crb\(step)][cram\(step)]alphamerge[tt\(step)]")
                        parts.append("[\(cur)][tt\(step)]overlay=eof_action=pass:enable='gte(t,\(n(v.s)))*lt(t,\(n(v.e)))'[\(next)]")
                    } else if rotated {
                        // повёрнутый титр: текст рисуется по центру крупного прозрачного холста, холст поворачивается вокруг центра,
                        // а потом накладывается так, чтобы центр текста встал на своё место
                        let o = c.start - a
                        let lt = o >= 0 ? "(t-\(n(o)))" : "(t+\(n(-o)))"
                        let model = MontageModel.shared
                        let ref = model.titleTextSize(c, size: 0.1)
                        let aw = Double(ref.width) / 0.1, ah = Double(ref.height) / 0.1
                        let szE = c.animSize ? keyExpr(titleKeys, local: lt, ease: c.linearKeys != true) { $0.tsize ?? c.textSize } : n(c.textSize)
                        let fxE = titleKeys.isEmpty ? n(c.tx ?? Double(c.textPos % 3) / 2) : keyExpr(titleKeys, local: lt, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.x }
                        let fyE = titleKeys.isEmpty ? n(c.ty ?? Double(c.textPos / 3) / 2) : keyExpr(titleKeys, local: lt, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.y }
                        let wE = "(\(n(aw))*(\(szE)))", hE = "(\(n(ah))*(\(szE)))"
                        let cxE = "(24+(\(W)-\(wE)-48)*(\(fxE))+\(wE)/2)"
                        let cyE = "(24+(\(H)-\(hE)-48)*(\(fyE))+\(hE)/2)"
                        let angE = c.animAng ? "((\(keyExpr(titleKeys, local: lt, ease: c.linearKeys != true) { $0.ang ?? 0 }))*PI/180)" : n((c.angle ?? 0) * Double.pi / 180)
                        let drawC = "drawtext=fontfile='\(font)':textfile='\(file.path)':fontsize=\(sizeStr):fontcolor=\(c.textColor)\(shadow)\(extra)\(align):x='(w-text_w)/2':y='(h-text_h)/2'\(alpha)"
                        parts.append("color=c=black@0:s=\(W * ss)x\(H * ss):r=\(fps):d=\(n(D)),format=rgba,\(drawC),rotate=a='\(angE)':ow=iw:oh=ih:c=none,scale=\(W):\(H):flags=area[tt\(step)]")
                        parts.append("[\(cur)][tt\(step)]overlay=x='\(cxE)-\(W)/2':y='\(cyE)-\(H)/2':eval=frame:eof_action=pass:enable='gte(t,\(n(v.s)))*lt(t,\(n(v.e)))'[\(next)]")
                    } else if ss > 1 {
                        parts.append("color=c=black@0:s=\(W * ss)x\(H * ss):r=\(fps):d=\(n(D)),format=rgba,\(draw),scale=\(W):\(H):flags=area[tt\(step)]")
                        parts.append("[\(cur)][tt\(step)]overlay=eof_action=pass:enable='gte(t,\(n(v.s)))*lt(t,\(n(v.e)))'[\(next)]")
                    } else {
                        parts.append("[\(cur)]\(draw):enable='gte(t,\(n(v.s)))*lt(t,\(n(v.e)))'[\(next)]")
                    }
                    cur = next
                    haveVideo = true
                    continue
                }

                let dur = v.e - v.s
                var filters: [String] = []
                if c.freeze == true {
                    filters += ["trim=end_frame=1", "setpts=PTS-STARTPTS", "tpad=stop_mode=clone:stop_duration=\(n(c.duration + 1))"]
                } else if c.isRev {
                    // разворот: сначала частота кадров и размер не больше кадра проекта (иначе reverse держит в памяти слишком много), потом reverse
                    filters.append("setpts=PTS-STARTPTS")
                    filters.append("fps=\(fps)")
                    filters.append("scale=w=min(iw\\,\(W)):h=min(ih\\,\(H)):force_original_aspect_ratio=decrease:force_divisible_by=2:flags=bilinear")
                    filters.append("reverse")
                    filters.append("setpts=(PTS-STARTPTS)/\(n(c.speed))")
                } else {
                    filters.append(c.kind == .video ? "setpts=(PTS-STARTPTS)/\(n(c.speed))" : "setpts=PTS-STARTPTS")
                }
                filters.append("fps=\(fps)")
                if c.compound?.alpha == true { filters.append("format=yuva420p") }          // файл составного клипа с прозрачностью: альфа доходит до наложения
                // Кадры клипа идут от его начала с шагом 1/fps, а разрез падает куда угодно между кадрами проекта: поток клипа может
                // кончиться чуть раньше его границы, и кадр проекта в этот промежуток остался бы без картинки (стык «моргал»).
                // Последний кадр продлевается; сам клип обрезается по своей границе условием показа
                if c.kind == .video, c.freeze != true { filters.append("tpad=stop_mode=clone:stop_duration=\(n(2.0 / Double(fps)))") }
                if c.kind == .video, c.freeze != true, let st = c.stab, st > 0 {
                    let r = [8, 16, 32][min(2, st - 1)]
                    filters.append("deshake=rx=\(r):ry=\(r):edge=mirror")
                }
                var cuts: [(at: Int, make: (String, String) -> [String])] = []     // места, где цепочка клипа разветвляется (маски)
                if c.hdr && t.hasToneMapping { filters.append(toneMap(c)) }
                if let k = c.color, k.hasFx { filters += MontageRender.sourceFx(k, video: c.kind == .video, n: n) }
                if let k = c.color, k.hasGeo || k.hasLens {          // деформация и объектив: ветка с картами переноса пикселей (быстрый remap)
                    let gk = k, gtag = "\(step)gm"
                    cuts.append((filters.count, { inL, outL in MFx.geometryLines(gk, tag: gtag, inL: inL, outL: outL, n: n) }))
                    filters.append("null")
                }
                if let am = c.activeMask, v.maskIndex >= 0 {
                    // маска по человеку и предмету: сразу после чтения (и HDR), до отзеркаливания, обрезки и размера — на «родном» кадре
                    let mi = v.maskIndex, st = step, sp = n(c.speed), fpsS = fps
                    let r = Double(am.w) / 1280
                    var mk = "[\(mi):v]format=gray,setpts=(PTS-STARTPTS)/\(sp),fps=\(fpsS),tpad=stop_mode=clone:stop_duration=2,scale=\(am.w):\(am.h):flags=bicubic"
                    if am.grow != 0 {
                        let passes = min(12, max(1, Int((Double(abs(am.grow)) * r).rounded())))
                        for _ in 0..<passes { mk += am.grow > 0 ? ",dilation" : ",erosion" }
                    }
                    if am.feather > 0.01 { mk += ",gblur=sigma=\(n(am.feather * 6 * r))" }
                    if am.invert { mk += ",negate" }
                    let amount = min(1, max(0, am.amount)), kw = Double(am.w) / 1920
                    let bg: String
                    switch am.mode {
                    case 1: bg = "gblur=sigma=\(n((4 + amount * 56) * kw))"
                    case 2: bg = "hue=s=\(n(max(0, 1 - amount * 1.4)))"
                    case 4:
                        var pr: [String] = []
                        if abs(am.cExp) > 0.01 { let e = n(pow(2, am.cExp)); pr.append("lutrgb=r='clip(val*\(e),minval,maxval)':g='clip(val*\(e),minval,maxval)':b='clip(val*\(e),minval,maxval)'") }
                        if abs(am.cSat - 1) > 0.01 { pr.append("eq=saturation=\(n(am.cSat))") }
                        if abs(am.cWarm) > 0.01 { let w = n(am.cWarm * 0.3), cw = n(-am.cWarm * 0.3); pr.append("colorbalance=rs=\(w):bs=\(cw):rm=\(w):bm=\(cw):rh=\(w):bh=\(cw)") }
                        bg = pr.isEmpty ? "null" : pr.joined(separator: ",")
                    default: bg = "eq=brightness=\(n(-0.1 - amount * 0.7)):saturation=\(n(1 - amount * 0.5))"
                    }
                    let mode = am.mode, mw = am.w, mh = am.h
                    // «Панель эффектов» берёт ту же маску: отдельной веткой, с отражением, поворотом и обрезкой, как у кадра клипа
                    cuts.append((filters.count, { inL, outL in
                        var l = ["[\(inL)]scale=\(mw):\(mh):flags=bicubic,setsar=1[mv\(st)]",
                                 mk + "[mm\(st)]"]
                        if mode == 5 {                     // маска только для «Панели эффектов»: кадр не меняется
                            l = ["[\(inL)]null[\(outL)]", mk + "[mm\(st)]", "[mm\(st)]nullsink"]
                        } else if mode == 0 {
                            l.append("[mv\(st)][mm\(st)]alphamerge[\(outL)]")
                        } else {
                            l += ["[mv\(st)]split[ma\(st)][mb\(st)]", "[mb\(st)]\(bg)[mbb\(st)]", "[ma\(st)][mm\(st)]alphamerge[maa\(st)]",
                                  "[mbb\(st)][maa\(st)]overlay=format=auto[\(outL)]"]
                        }
                        return l
                    }))
                }
                // отзеркаливание и поворот — раньше обрезки и размера: они считаются уже по тому, что видно в окне
                if c.flipH == true { filters.append("hflip") }
                if c.flipV == true { filters.append("vflip") }
                switch (c.rot ?? 0) % 4 {
                case 1: filters.append("transpose=1")
                case 2: filters.append("hflip,vflip")
                case 3: filters.append("transpose=2")
                default: break
                }
                if !c.animCrop, let k = c.crop, k.isActive {
                    let wf = max(0.1, 1 - k.l - k.r), hf = max(0.1, 1 - k.t - k.b)
                    filters.append("crop=w=trunc(iw*\(n(wf))/2)*2:h=trunc(ih*\(n(hf))/2)*2:x=trunc(iw*\(n(k.l))/2)*2:y=trunc(ih*\(n(k.t))/2)*2")
                }
                if let lp = c.color?.lut, let safe = MontageRender.safeLUT(lp) {
                    // таблица цвета — первой: она переводит исходник (например, лог-профиль камеры) в обычный вид, дальше идёт ручная правка
                    filters.append("lut3d=file='\(safe)':interp=tetrahedral")
                }
                if let k = c.color {
                    // экспозиция (ступени = степени двойки) и чёрная/белая точки: сначала выставляют яркость, чтобы тени и света не срезались
                    if abs(k.exposure) > 0.01, !c.animExp {
                        let f = n(pow(2, k.exposure))
                        filters.append("lutrgb=r='clip(val*\(f),minval,maxval)':g='clip(val*\(f),minval,maxval)':b='clip(val*\(f),minval,maxval)'")
                    }
                    if k.blackPoint > 0.003 || k.whitePoint < 0.997, !c.animBlk, !c.animWht {
                        let b = n(min(0.5, max(0, k.blackPoint))), w = n(max(k.blackPoint + 0.05, min(1, k.whitePoint)))
                        filters.append("colorlevels=rimin=\(b):gimin=\(b):bimin=\(b):rimax=\(w):gimax=\(w):bimax=\(w)")
                    }
                }
                do {
                    let ks = c.keys ?? []
                    let base = c.color ?? MColorAdj()
                    let off = v.cs - c.start
                    let loc = "(t+\(n(off)))"
                    var cmds: [String] = []
                    let cmdAt = filters.count
                    if c.animExp {
                        // экспозиция по ключам: фильтр exposure (ступени, как у ползунка), значение — командами по времени клипа
                        filters.append("exposure@ex\(step)=exposure=\(n(base.exposure))")
                        cmds.append(cmdScript(ks, off: off, target: "exposure@ex\(step)", params: [("exposure", 1)], base: base.exposure) { $0.exp.map { min(3, max(-3, $0)) } })
                    }
                    if c.animBlk || c.animWht {
                        let b0 = min(0.5, max(0, base.blackPoint)), w0 = max(0.5, min(1, base.whitePoint))
                        filters.append("colorlevels@lv\(step)=rimin=\(n(b0)):gimin=\(n(b0)):bimin=\(n(b0)):rimax=\(n(w0)):gimax=\(n(w0)):bimax=\(n(w0))")
                        if c.animBlk {
                            cmds.append(cmdScript(ks, off: off, target: "colorlevels@lv\(step)", params: [("rimin", 1), ("gimin", 1), ("bimin", 1)], base: b0) { $0.blk.map { min(0.5, max(0, $0)) } })
                        }
                        if c.animWht {
                            cmds.append(cmdScript(ks, off: off, target: "colorlevels@lv\(step)", params: [("rimax", 1), ("gimax", 1), ("bimax", 1)], base: w0) { $0.wht.map { max(0.5, min(1, $0)) } })
                        }
                    }
                    let eqAnim = c.animBri || c.animCon || c.animSat || c.animGam
                    if eqAnim {
                        let be = keyExpr(ks, local: loc, ease: true) { $0.bri ?? base.brightness }
                        let ce = keyExpr(ks, local: loc, ease: true) { $0.con ?? base.contrast }
                        let se = keyExpr(ks, local: loc, ease: true) { $0.sat ?? base.saturation }
                        let ge = keyExpr(ks, local: loc, ease: true) { $0.gam ?? base.gamma }
                        filters.append("eq=brightness='\(be)':contrast='\(ce)':saturation='\(se)':gamma='\(ge)':eval=frame")
                    } else if abs(base.brightness) > 0.001 || abs(base.contrast - 1) > 0.001 || abs(base.saturation - 1) > 0.001 || abs(base.gamma - 1) > 0.001 {
                        filters.append("eq=brightness=\(n(base.brightness)):contrast=\(n(base.contrast)):saturation=\(n(base.saturation)):gamma=\(n(base.gamma))")
                    }
                    if c.animHue {
                        filters.append("hue=h='\(keyExpr(ks, local: loc, ease: true) { $0.hue ?? base.hue })'")
                    } else if abs(base.hue) > 0.5 { filters.append("hue=h=\(n(base.hue))") }
                    if c.animWarm {
                        filters.append("colorbalance@wm=rs=0:bs=0:rm=0:bm=0:rh=0:bh=0")
                        cmds.append(cmdScript(ks, off: off, target: "colorbalance@wm",
                                              params: [("rs", 0.3), ("bs", -0.3), ("rm", 0.3), ("bm", -0.3), ("rh", 0.3), ("bh", -0.3)], base: base.warmth) { $0.warm })
                    } else if abs(base.warmth) > 0.001 {
                        let w = n(base.warmth * 0.3), cw = n(-base.warmth * 0.3)
                        filters.append("colorbalance=rs=\(w):bs=\(cw):rm=\(w):bm=\(cw):rh=\(w):bh=\(cw)")
                    }
                    if c.animTnt {
                        filters.append("colorbalance@tn\(step)=rs=0:gs=0:bs=0:rm=0:gm=0:bm=0:rh=0:gh=0:bh=0")
                        cmds.append(cmdScript(ks, off: off, target: "colorbalance@tn\(step)",
                                              params: [("rs", 0.15), ("gs", -0.3), ("bs", 0.15), ("rm", 0.15), ("gm", -0.3), ("bm", 0.15), ("rh", 0.15), ("gh", -0.3), ("bh", 0.15)],
                                              base: base.tint) { $0.tnt })
                    } else if abs(base.tint) > 0.003 {
                        // тон баланса белого: пурпурнее (+) или зеленее (−)
                        let g = n(-base.tint * 0.3), rb = n(base.tint * 0.15)
                        filters.append("colorbalance=rs=\(rb):gs=\(g):bs=\(rb):rm=\(rb):gm=\(g):bm=\(rb):rh=\(rb):gh=\(g):bh=\(rb)")
                    }
                    if base.lift?.isActive == true || base.mid?.isActive == true || base.gain?.isActive == true {
                        let a = (base.lift ?? MWheel()).rgb, b = (base.mid ?? MWheel()).rgb, g = (base.gain ?? MWheel()).rgb
                        filters.append("colorbalance=rs=\(n(a.r)):gs=\(n(a.g)):bs=\(n(a.b)):rm=\(n(b.r)):gm=\(n(b.g)):bm=\(n(b.b)):rh=\(n(g.r)):gh=\(n(g.g)):bh=\(n(g.b))")
                    }
                    if let cv = base.curves, cv.isActive {
                        func pts(_ p: [MPt]) -> String { p.sorted { $0.x < $1.x }.map { "\(n($0.x))/\(n($0.y))" }.joined(separator: " ") }
                        var parts: [String] = []
                        for (name, arr) in [("master", cv.master), ("red", cv.red), ("green", cv.green), ("blue", cv.blue)] where !MCurves.isFlat(arr) {
                            parts.append("\(name)='\(pts(arr))'")
                        }
                        filters.append("curves=" + parts.joined(separator: ":"))
                    }
                    if c.animSharp {
                        filters.append("cas@sh=strength=0")
                        cmds.append(cmdScript(ks, off: off, target: "cas@sh", params: [("strength", 0.5)], base: base.sharpness) { $0.sharp })
                    } else if base.sharpness > 0.001 { filters.append("unsharp=5:5:\(n(base.sharpness * 1.5))") }
                    if c.animBlur {
                        filters.append("gblur@bl=sigma=0.01")
                        cmds.append(cmdScript(ks, off: off, target: "gblur@bl", params: [("sigma", 1)], base: base.blur) { $0.blur })
                    } else if base.blur > 0.01 { filters.append("gblur=sigma=\(n(base.blur))") }
                    if base.mosaic > 0.01 { let b = n(1 + base.mosaic * 59); filters.append("scale=w='max(2,trunc(iw/\(b)/2)*2)':h='max(2,trunc(ih/\(b)/2)*2)':flags=area,scale=w='trunc(iw*\(b)/2)*2':h='trunc(ih*\(b)/2)*2':flags=neighbor") }
                    let script = cmds.filter { !$0.isEmpty }.joined(separator: ";")
                    if !script.isEmpty { filters.insert("sendcmd=c='\(script)'", at: cmdAt) }
                }
                // свечение, гало и зерно: после цвета, до вторичной коррекции; свечение ветвит цепочку, поэтому идёт через «разрез»
                if let k = c.color, k.glow > 0.01 || k.halation > 0.01 || k.hasLight {
                    let kw = Double(W) / 1920
                    var br: [(name: String, chain: String, opacity: Double, low: Int)] = []
                    if k.glow > 0.01 {
                        br.append(("g", "format=gbrap,curves=all='0/0 0.5/0 1/1',gblur=sigma=\(n((8 + k.glow * 24) * kw / 2)):steps=2", min(1, k.glow), 2))
                    }
                    if k.halation > 0.01 { br.append(MFx.halationBranch(k, kw: kw, n: n)) }
                    br += MFx.lightBranches(k, kw: kw, n: n)
                    let tag = "\(step)fx", branches = br
                    cuts.append((filters.count, { inL, outL in MFx.screenLines(branches, tag: tag, inL: inL, outL: outL, n: n) }))
                    filters.append("null")                                 // чтобы следующий «разрез» не оказался на том же месте
                }
                if let k = c.color, k.hasLook {
                    let lk = k, kw = Double(W) / 1920, tag = "\(step)lk", med = t.filters.contains(" median ")
                    cuts.append((filters.count, { inL, outL in MFx.lookLines(lk, tag: tag, inL: inL, outL: outL, kw: kw, n: n, hasMedian: med) }))
                    filters.append("null")
                }
                if let k = c.color, k.grain > 0.01 { filters.append("noise=alls=\(n(k.grain * 35)):allf=t+u") }
                if let k = c.color, k.hasTiming { filters += MFx.timing(k, n: n) }
                // вторичная коррекция (по цвету и/или области): после основной цветокоррекции, до вырезания фона и размера
                for (si, sec) in (c.color?.secondary ?? []).enumerated() where sec.isActive {
                    let wFile = sec.useColor ? MontageRender.secondaryLUT(sec, weight: true) : nil
                    let aFile = sec.hasAdjust ? MontageRender.secondaryLUT(sec, weight: false) : nil
                    let hasShape = sec.shape == 1 || sec.shape == 2
                    if wFile == nil && !hasShape && !sec.showMask {          // правка всего кадра без выбора
                        if let a = aFile { filters.append("lut3d=file='\(a)':interp=tetrahedral") }
                        continue
                    }
                    var shapeExpr: String?
                    if sec.shape == 1 {
                        let ang = n(sec.gAngle * Double.pi / 180), e = n(sec.gPos), sf = n(max(0.02, sec.gSoft))
                        shapeExpr = "255*clip((\(e)-((X/W-0.5)*sin(\(ang))+(Y/H-0.5)*cos(\(ang))))/\(sf)+0.5,0,1)"
                    } else if sec.shape == 2 {
                        let r = "clip((1-hypot((X/W-\(n(sec.oX)))/\(n(max(0.02, sec.oW / 2))),(Y/H-\(n(sec.oY)))/\(n(max(0.02, sec.oH / 2)))))/\(n(2 * max(0.02, sec.oSoft)))+0.5,0,1)"
                        shapeExpr = sec.oOut ? "255*(1-\(r))" : "255*\(r)"
                    }
                    let tag = "\(step)s\(si)"
                    let showOnly = sec.showMask
                    let useW = wFile != nil
                    cuts.append((filters.count, { inL, outL in
                        var lines: [String] = []
                        var taps: [String] = []
                        if !showOnly { taps += ["\(tag)a", "\(tag)g0"] }
                        if useW { taps.append("\(tag)w0") }
                        if shapeExpr != nil { taps.append("\(tag)m0") }       // маска области строится по самому потоку: тот же размер и те же кадры
                        if taps.isEmpty { lines.append("[\(inL)]nullsink") }
                        else if taps.count == 1 { lines.append("[\(inL)]format=gbrp[\(taps[0])]") }
                        else { lines.append("[\(inL)]format=gbrp,split=\(taps.count)" + taps.map { "[\($0)]" }.joined()) }
                        var mask = ""
                        if useW, let wf = wFile {
                            lines.append("[\(tag)w0]lut3d=file='\(wf)':interp=trilinear[\(tag)w]")
                            mask = "\(tag)w"
                        }
                        if let se = shapeExpr {
                            lines.append("[\(tag)m0]format=gray,geq=lum='\(se)',format=gbrp[\(tag)m]")
                            if mask.isEmpty { mask = "\(tag)m" }
                            else {
                                lines.append("[\(mask)][\(tag)m]blend=all_mode=multiply[\(tag)k]")
                                mask = "\(tag)k"
                            }
                        }
                        if showOnly {
                            lines.append("[\(mask)]null[\(outL)]")
                        } else {
                            if let a = aFile { lines.append("[\(tag)g0]lut3d=file='\(a)':interp=tetrahedral[\(tag)g]") }
                            else { lines.append("[\(tag)g0]null[\(tag)g]") }
                            lines.append("[\(tag)a][\(tag)g][\(mask)]maskedmerge[\(outL)]")
                        }
                        return lines
                    }))
                }
                let fxItems = MFxStack.active(c)
                if !fxItems.isEmpty {
                    // «Панель эффектов»: после цвета, стиля и вторичной коррекции, до вырезания фона и размера; области — в долях кадра клипа
                    let cc = c, tag = "\(step)px", kw = Double(W) / 1920, loc = "(T+\(n(v.cs - c.start)))"
                    // у каждого эффекта с маской — свой поток маски: тот же край и мягкость, отражение, поворот и обрезка, что у кадра
                    var amIns: [String] = [], amChains: [String] = []
                    if let am = c.activeMask {
                        let r = Double(am.w) / 1280, geo = MFxStack.maskGeometry(c, n: n)
                        for (k, mi) in v.fxMasks.enumerated() {
                            var mk = "[\(mi):v]format=gray,setpts=(PTS-STARTPTS)/\(n(c.speed)),fps=\(fps),tpad=stop_mode=clone:stop_duration=2,scale=\(am.w):\(am.h):flags=bicubic"
                            if am.grow != 0 {
                                let passes = min(12, max(1, Int((Double(abs(am.grow)) * r).rounded())))
                                for _ in 0..<passes { mk += am.grow > 0 ? ",dilation" : ",erosion" }
                            }
                            if am.feather > 0.01 { mk += ",gblur=sigma=\(n(am.feather * 6 * r))" }
                            amChains.append(mk + ",\(geo)[fxam\(step)_\(k)]")
                            amIns.append("fxam\(step)_\(k)")
                        }
                    }
                    cuts.append((filters.count, { inL, outL in amChains + MFxStack.lines(cc, items: fxItems, tag: tag, inL: inL, outL: outL, loc: loc, kw: kw, amIns: amIns, n: n) }))
                    filters.append("null")
                }
                if let kg = c.keying, kg.on {
                    // вырезание фона: после цвета и обрезки, до размера и положения (прозрачность дальше сохраняется)
                    let hex = String(format: "0x%02X%02X%02X", kg.rgb.r, kg.rgb.g, kg.rgb.b)
                    let sim = n(min(0.5, max(0.01, kg.similarity))), bl = n(min(0.5, max(0, kg.blend)))
                    filters.append(kg.rgbMode ? "format=rgba,colorkey=color=\(hex):similarity=\(sim):blend=\(bl)" : "format=yuva420p,chromakey=color=\(hex):similarity=\(sim):blend=\(bl)")
                    filters.append("format=yuva420p")
                    if kg.despill > 0.001 {
                        let type = kg.rgb.b > kg.rgb.g + 20 ? "blue" : "green"
                        filters += ["format=gbrap", "despill=type=\(type):mix=\(n(min(1, kg.despill))):expand=0", "format=yuva420p"]
                    }
                    for _ in 0..<min(6, max(0, kg.shrink)) { filters.append("erosion=threshold0=0:threshold1=0:threshold2=0") }       // яркость и цвет не трогаем, подтачивается только альфа-канал
                    if kg.feather > 0.01 { filters.append("gblur=sigma=\(n(min(8, kg.feather))):planes=8") }
                    if kg.showMask { filters += ["alphaextract", "format=yuva420p"] }
                }
                let keyed = !(c.keys ?? []).isEmpty && c.kind != .title
                let pip = c.box != nil || c.scale < 0.999 || keyed
                var keyMargin: (Int, Int)?
                var maskInfo: (split: Int, mask: String)?
                if keyed, let ks = c.keys {
                    // плавное движение долями пикселя: клип кладётся на прозрачный холст, а фильтр perspective ставит его углы
                    // в нужные точки с интерполяцией (обычное наложение двигает только на целые пиксели — отсюда рывки)
                    let Wd = Double(W), Hd = Double(H)
                    let animCrop = c.animCrop
                    func cropOf(_ k: MKey) -> MCrop { k.crop ?? c.crop ?? MCrop() }
                    // «видимый» прямоугольник — то, что остаётся после обрезки; «полный» — весь исходник (шире видимого)
                    var full: [MKey] = ks.map { k in
                        guard animCrop else { return k }
                        let cr = cropOf(k)
                        let fw = k.w / max(0.05, 1 - cr.l - cr.r), fh = k.h / max(0.05, 1 - cr.t - cr.b)
                        return MKey(t: k.t, x: k.x - cr.l * fw, y: k.y - cr.t * fh, w: fw, h: fh)
                    }
                    var bwMax = max(2, even(Int((full.map { $0.w }.max()! * Wd).rounded())))
                    var bhMax = max(2, even(Int((full.map { $0.h }.max()! * Hd).rounded())))
                    var warp: [String] = []
                    if c.hasQuad {
                        let w0 = bwMax, h0 = bhMax
                        let states = [c.quadAt([], 0)] + ks.map { c.quadAt([$0], 0) }
                        // насколько углы выходят за рамку: столько пустого места добавляется с каждой стороны
                        let out = states.flatMap { q in [-q[0], q[2], -q[4], q[6], -q[1], -q[3], q[5], q[7]] }.max() ?? 0
                        let e = min(1.5, max(0, out) + 0.05)
                        let mx = even(Int((e * Double(w0)).rounded(.up))) + 2, my = even(Int((e * Double(h0)).rounded(.up))) + 2
                        bwMax = w0 + 2 * mx; bhMax = h0 + 2 * my
                        let ex = Double(mx) / Double(w0), ey = Double(my) / Double(h0)
                        full = full.map { k -> MKey in var k2 = k; k2.x = k.x - k.w * ex; k2.y = k.y - k.h * ey; k2.w = k.w * (1 + 2 * ex); k2.h = k.h * (1 + 2 * ey); return k2 }
                        warp = ["scale=\(w0):\(h0)", "setsar=1", "format=rgba", "pad=\(bwMax):\(bhMax):\(mx):\(my):color=black@0",
                                Self.quadFilter(c, ks, time: "(in/\(fps)+\(n(v.cs - c.start)))", w: w0, h: h0, mx: mx, my: my, n: n)]
                    }
                    // холст должен вместить и «полный» прямоугольник (с обрезанным краем), иначе pad падает: «Padded dimensions cannot be smaller»
                    let minX = min(0, full.map { $0.x * Wd }.min()!), maxX = max(Wd, full.map { ($0.x + $0.w) * Wd }.max()!)
                    let minY = min(0, full.map { $0.y * Hd }.min()!), maxY = max(Hd, full.map { ($0.y + $0.h) * Hd }.max()!)
                    // при повороте клип заметает круг вокруг своего центра — холст должен вместить его целиком
                    var rMinX = minX, rMaxX = maxX, rMinY = minY, rMaxY = maxY
                    if c.animAng {
                        for (k, f) in zip(ks, full) {
                            let cx = (k.x + k.w / 2) * Wd, cy = (k.y + k.h / 2) * Hd
                            let r = (f.w * Wd * f.w * Wd + f.h * Hd * f.h * Hd).squareRoot() / 2 + 6
                            rMinX = min(rMinX, cx - r); rMaxX = max(rMaxX, cx + r); rMinY = min(rMinY, cy - r); rMaxY = max(rMaxY, cy + r)
                        }
                    }
                    let ml = Int(ceil(-rMinX)), mt = Int(ceil(-rMinY))
                    let CW = max(bwMax + 2, even(W + ml + Int(ceil(rMaxX - Wd)) + 1)), CH = max(bhMax + 2, even(H + mt + Int(ceil(rMaxY - Hd)) + 1))
                    let PB = 2
                    let lt = "(in/\(fps)+\(n(v.cs - c.start)))"
                    func perspective(_ rect: [MKey]) -> String {
                        let fx = keyExpr(rect, local: lt, ease: true, spline: c.pathSpline == true) { $0.x }, fy = keyExpr(rect, local: lt, ease: true, spline: c.pathSpline == true) { $0.y }
                        let fw = keyExpr(rect, local: lt, ease: true) { $0.w }, fh = keyExpr(rect, local: lt, ease: true) { $0.h }
                        let sx = "((\(fw))*\(W)/\(bwMax))", sy = "((\(fh))*\(H)/\(bhMax))"
                        // вокруг картинки пустая рамка в PB пикселей: perspective за краем источника тянет крайние пиксели, а они должны быть прозрачными
                        let x0 = "(\(ml)+(\(fx))*\(W)-\(PB)*\(sx))", y0 = "(\(mt)+(\(fy))*\(H)-\(PB)*\(sy))"
                        let x1 = "\(x0)+\(CW + 2 * PB)*\(sx)", y2 = "\(y0)+\(CH + 2 * PB)*\(sy)"
                        guard c.animAng else {
                            return "perspective=x0='\(x0)':y0='\(y0)':x1='\(x1)':y1='\(y0)':x2='\(x0)':y2='\(y2)':x3='\(x1)':y3='\(y2)':sense=destination:interpolation=linear:eval=frame"
                        }
                        // доворот: углы повёрнуты вокруг центра видимой части клипа
                        let cx = "(\(ml)+(\(keyExpr(ks, local: lt, ease: true, spline: c.pathSpline == true) { $0.x + $0.w / 2 }))*\(W))"
                        let cy = "(\(mt)+(\(keyExpr(ks, local: lt, ease: true, spline: c.pathSpline == true) { $0.y + $0.h / 2 }))*\(H))"
                        let th = "((\(keyExpr(ks, local: lt, ease: true) { $0.ang ?? 0 }))*PI/180)"
                        func rx(_ px: String, _ py: String) -> String { "(\(cx)+((\(px))-\(cx))*cos(\(th))-((\(py))-\(cy))*sin(\(th)))" }
                        func ry(_ px: String, _ py: String) -> String { "(\(cy)+((\(px))-\(cx))*sin(\(th))+((\(py))-\(cy))*cos(\(th)))" }
                        let xs = [x0, x1, x0, x1], ys = [y0, y0, y2, y2]
                        var q = ""
                        for i in 0..<4 { q += "x\(i)='\(rx(xs[i], ys[i]))':y\(i)='\(ry(xs[i], ys[i]))':" }
                        return "perspective=\(q)sense=destination:interpolation=linear:eval=frame"
                    }
                    filters += (warp.isEmpty ? ["scale=\(bwMax):\(bhMax)", "setsar=1", "format=rgba"] : warp)
                    filters += ["pad=\(CW + 2 * PB):\(CH + 2 * PB):\(PB):\(PB):color=black@0",
                                perspective(full), "format=yuva420p"]
                    if animCrop {
                        // всё, что вне видимого прямоугольника, скрывает маска: белый прямоугольник, который двигается тем же способом
                        maskInfo = (filters.count, "color=c=white:s=\(bwMax)x\(bhMax):r=\(fps):d=\(n(dur + 0.2)),format=gbrp,pad=\(CW + 2 * PB):\(CH + 2 * PB):\(PB):\(PB):color=black,"
                                    + perspective(ks) + ",extractplanes=g")
                    }
                    keyMargin = (ml, mt)
                } else if let b = c.box {
                    let bw = even(Int((b.w * Double(W)).rounded())), bh = even(Int((b.h * Double(H)).rounded()))
                    filters += ["scale=\(bw):\(bh)", "setsar=1", "format=yuva420p"]
                } else if pip {
                    let w = even(Int(Double(W) * c.scale))
                    filters += ["scale=\(w):-2", "setsar=1", "format=yuva420p"]
                } else {
                    filters += ["scale=\(W):\(H):force_original_aspect_ratio=decrease", "setsar=1", "format=yuva420p",
                                "pad=\(W):\(H):(ow-iw)/2:(oh-ih)/2:color=black@0"]
                }

                var enS = v.s, enE = v.e
                var slideIn: (s: Double, d: Double, dx: Int, dy: Int, push: Bool, whip: Bool)?   // выезд (или сдвиг) в начале клипа
                var extra: [String] = []          // дополнительные слои (вспышка)
                let startsHere = c.start >= a - 0.0001
                // прозрачность клипа: после размера и обрезки, до появления и затухания (они множат её дальше)
                if c.animOpa, let ks = c.keys, let first = ks.sorted(by: { $0.t < $1.t }).first {
                    let base = c.opacity ?? 1
                    let off = v.cs - c.start
                    let script = Self.cmdScript(ks, off: off, target: "colorchannelmixer@op", params: [("aa", 1)], base: base) { $0.opa }
                    if !script.isEmpty { filters.append("sendcmd=c='\(script)'") }
                    filters += ["format=rgba", "colorchannelmixer@op=aa=\(n(first.opa ?? base))", "format=yuva420p"]
                } else if let o = c.opacity, o < 0.999 {
                    filters.append("lutyuv=a='val*\(n(max(0, o)))'")
                }
                if startsHere && c.fadeIn > 0.01 {
                    filters.append("fade=t=in:st=0:d=\(n(min(c.fadeIn, dur))):alpha=1")
                }
                if let tin = transitionIn(c, among: project.clips), startsHere {
                    let d = min(tin.d, dur)
                    switch tin.type {
                    case .dissolve:
                        filters.append("fade=t=in:st=0:d=\(n(d)):alpha=1")
                    case .dip:
                        // чёрный слой поверх всего кадра: затемнение перед началом клипа и выход из него
                        let bs = max(0, v.s - d / 2)
                        let up = v.s - bs
                        var chain = "color=c=black:s=\(W)x\(H):r=\(fps):d=\(n(up + d / 2)),format=yuva420p"
                        if up > 0.02 { chain += ",fade=t=in:st=0:d=\(n(up)):alpha=1" }
                        chain += ",fade=t=out:st=\(n(up)):d=\(n(d / 2)):alpha=1,setpts=PTS+\(n(bs))/TB"
                        extra.append(chain)
                        extra.append("\(n(bs)),\(n(v.s + d / 2))")
                    case .flash:
                        enS = v.s + d / 2
                        let sB = v.s
                        extra.append("color=c=white:s=\(W)x\(H):r=\(fps):d=\(n(d)),format=yuva420p,fade=t=in:st=0:d=\(n(d / 2)):alpha=1,fade=t=out:st=\(n(d / 2)):d=\(n(d / 2)):alpha=1,setpts=PTS+\(n(sB))/TB")
                        extra.append("\(n(sB)),\(n(sB + d))")
                    case .filmDissolve, .lightLeak:
                        // растворение и поверх него мягкая засветка: тёплая плёночная или яркая оранжевая
                        filters.append("fade=t=in:st=0:d=\(n(d)):alpha=1")
                        let leak = tin.type == .lightLeak
                        let sB = v.s
                        extra.append("color=c=\(leak ? "0xFF8A2B" : "0xFFF1D6"):s=\(W)x\(H):r=\(fps):d=\(n(d)),format=yuva420p,fade=t=in:st=0:d=\(n(d * (leak ? 0.4 : 0.5))):alpha=1,fade=t=out:st=\(n(d * (leak ? 0.4 : 0.5))):d=\(n(d * (leak ? 0.6 : 0.5))):alpha=1,lutyuv=a='val*\(leak ? "0.8" : "0.35")',setpts=PTS+\(n(sB))/TB")
                        extra.append("\(n(sB)),\(n(sB + d))")
                    case .rgbSplit:
                        filters.append("fade=t=in:st=0:d=\(n(d)):alpha=1")
                        filters.append("rgbashift=rh=-\(max(4, W / 90)):bh=\(max(4, W / 90)):gv=\(max(2, H / 180)):enable='lt(t,\(n(d * 0.6)))'")
                    case .blur:
                        filters.append("fade=t=in:st=0:d=\(n(d)):alpha=1")
                        filters.append("gblur=sigma=\(max(8, W / 100)):enable='lt(t,\(n(d / 3)))'")
                        filters.append("gblur=sigma=\(max(3, W / 250)):enable='between(t,\(n(d / 3)),\(n(d * 2 / 3)))'")
                    case .zoom:
                        // новый клип приближается из увеличенного состояния до своего размера и проявляется
                        let z = "(1+0.6*(1-min(1,t/\(n(d)))))"
                        let st = step
                        filters.append("fade=t=in:st=0:d=\(n(d)):alpha=1")
                        cuts.append((filters.count, { i, o in
                            ["[\(i)]split[zo\(st)][zz\(st)]",
                             "[zz\(st)]scale=w='trunc(iw*\(z)/2)*2':h='trunc(ih*\(z)/2)*2':eval=frame[zs\(st)]",
                             "[zo\(st)]format=rgba,colorchannelmixer=aa=0[zc\(st)]",
                             "[zc\(st)][zs\(st)]overlay=x='(main_w-overlay_w)/2':y='(main_h-overlay_h)/2':format=auto,format=yuva420p[\(o)]"]
                        }))
                    case .liquid:
                        filters.append("fade=t=in:st=0:d=\(n(d)):alpha=1")      // убранный переход старых проектов — как растворение
                    case .mask:
                        filters.append("fade=t=in:st=0:d=\(n(min(d, 0.3))):alpha=1")
                        if v.tmaskIndex >= 0 {
                            let mi = v.tmaskIndex, st = step, light = c.transitionMaskLight == true
                            let pr = "(min(1,T/\(n(d))))"
                            let pe = "(\(pr)*\(pr)*(3-2*\(pr)))"
                            let lum = light ? "(1-lum(X,Y)/255)" : "(lum(X,Y)/255)"
                            cuts.append((filters.count, { i, o in
                                ["[\(i)]split=3[tm1_\(st)][tm2_\(st)][tm3_\(st)]",
                                 "[tm2_\(st)]alphaextract[tma\(st)]",
                                 "[\(mi):v]format=gray[tmk\(st)]",
                                 "[tmk\(st)][tm3_\(st)]scale2ref[tmr\(st)][tmn\(st)]",
                                 "[tmn\(st)]nullsink",
                                 "[tmr\(st)]format=gray,geq=lum='clip((\(pe)*1.1-\(lum))/0.1,0,1)*255'[tmm\(st)]",
                                 "[tmm\(st)][tma\(st)]blend=all_mode=multiply:eof_action=pass[tmx\(st)]",
                                 "[tm1_\(st)][tmx\(st)]alphamerge,format=yuva420p[\(o)]"]
                            }))
                        }
                    case .pageTurn:
                        // новый клип открывается от нижнего правого угла, перед линией сгиба — тень страницы
                        if let mf = tin.type.maskField {
                            let pr = "(min(1,T/\(n(d))))"
                            let pe = "((\(pr))*(\(pr))*(3-2*(\(pr))))"
                            filters.append("geq=lum='lum(X,Y)':cb='cb(X,Y)':cr='cr(X,Y)':a='alpha(X,Y)*clip((\(pe)*(1+\(mf.soft))-(\(mf.dist)))/\(mf.soft),0,1)':enable='lt(t,\(n(d)))'")
                            let sB = v.s
                            let fold = "(\(pe)*1.02)"
                            extra.append("color=c=black:s=\(W)x\(H):r=\(fps):d=\(n(d)),format=yuva420p,geq=lum=0:cb=128:cr=128:a='255*0.5*gt(\(mf.dist),\(fold))*clip(1-((\(mf.dist))-\(fold))/0.12,0,1)',setpts=PTS+\(n(sB))/TB")
                            extra.append("\(n(sB)),\(n(sB + d))")
                        }
                    case .none:
                        break
                    case .wipeRight, .wipeLeft, .wipeDown, .wipeUp, .diagonal, .iris, .barnH, .barnV, .blinds, .radial, .mosaic, .spiral, .glitch, .lumaDark, .lumaLight, .shatter:
                        // новый клип открывается по форме: прозрачность умножается на маску, которая растёт за время перехода
                        if let mf = tin.type.maskField {
                            let pr = "(min(1,T/\(n(d))))"
                            let pe = "((\(pr))*(\(pr))*(3-2*(\(pr))))"
                            filters.append("geq=lum='lum(X,Y)':cb='cb(X,Y)':cr='cr(X,Y)':a='alpha(X,Y)*clip((\(pe)*(1+\(mf.soft))-(\(mf.dist)))/\(mf.soft),0,1)':enable='lt(t,\(n(d)))'")
                        }
                    default:
                        // выезд и сдвиг: работает и для клипа, уменьшенного или поставленного в кадре «картинкой в картинке»
                        if let sd = tin.type.side { slideIn = (v.s, d, sd.dx, sd.dy, tin.type.pushes, tin.type == .whipPan) }
                        if tin.type == .whipPan { filters.append("gblur=sigma=\(max(10, W / 60)):sigmaV=0:enable='lt(t,\(n(d)))'") }
                    }
                }
                if let tout = transitionOut(c, among: project.clips) {
                    let bs = tout.next.start - a
                    let d = tout.d
                    switch tout.type {
                    case .dip:
                        filters.append("fade=t=out:st=\(n(max(0, tout.next.start - v.cs))):d=\(n(d / 2)):alpha=1")
                    case .liquid:
                        break
                    case .blur:
                        let b0 = max(0, tout.next.start - v.cs)
                        filters.append("gblur=sigma=\(max(3, W / 250)):enable='between(t,\(n(b0 + d / 3)),\(n(b0 + d * 2 / 3)))'")
                        filters.append("gblur=sigma=\(max(8, W / 100)):enable='gte(t,\(n(b0 + d * 2 / 3)))'")
                    case .flash:
                        enE = min(enE, bs + d / 2)
                    default:
                        break
                    }
                }
                if c.fadeOut > 0.01 {
                    let fo = min(c.fadeOut, dur)
                    filters.append("fade=t=out:st=\(n(max(0, c.end - fo - v.cs))):d=\(n(fo)):alpha=1")
                }
                filters.append("setpts=PTS+\(n(v.s))/TB")
                let lab = "v\(step)"
                if let mi = maskInfo {
                    let mk = mi.mask, st = step
                    cuts.append((mi.split, { i, o in [mk + "[mk\(st)]", "[\(i)][mk\(st)]alphamerge[\(o)]"] }))
                }
                cuts.sort { $0.at < $1.at }
                var cutCur = "[\(v.index):v]", cutFrom = 0
                for (ci, cut) in cuts.enumerated() {
                    let chain = filters[cutFrom..<cut.at].joined(separator: ",")
                    let ia = "cs\(step)_\(ci)a", ib = "cs\(step)_\(ci)b"
                    parts.append(cutCur + (chain.isEmpty ? "null" : chain) + "[\(ia)]")
                    parts += cut.make(ia, ib)
                    cutCur = "[\(ib)]"; cutFrom = cut.at
                }
                let tail = filters[cutFrom...].joined(separator: ",")
                parts.append(cutCur + (tail.isEmpty ? "null" : tail) + "[\(lab)]")

                var x = "0", y = "0"
                if pip {
                    let col = c.pos % 3, row = c.pos / 3
                    x = col == 0 ? "24" : (col == 1 ? "(W-w)/2" : "W-w-24")
                    y = row == 0 ? "24" : (row == 1 ? "(H-h)/2" : "H-h-24")
                    if let fx = c.posX, let fy = c.posY { x = "(W-w)*\(n(fx))"; y = "(H-h)*\(n(fy))" }
                    if let b = c.box { x = "\(Int((b.x * Double(W)).rounded()))"; y = "\(Int((b.y * Double(H)).rounded()))" }
                    if let m = keyMargin { x = "\(-m.0)"; y = "\(-m.1)" }
                }
                if let si = slideIn {
                    let s0 = n(si.s), d0 = n(si.d)
                    // резкая панорама: движение с двойным сглаживанием — быстро в середине
                    let pw = "clip((t-\(s0))/\(d0),0,1)"
                    let e1 = "(\(pw)*\(pw)*(3-2*\(pw)))"
                    let prog = si.whip ? "(\(e1)*\(e1)*(3-2*\(e1)))" : pw
                    func move(_ cur: String, _ from: String) -> String {
                        if si.whip { return "if(lt(t,\(s0)),\(from),if(lt(t,\(s0)+\(d0)),\(from)+((\(cur))-(\(from)))*\(prog),\(cur)))" }
                        return "if(lt(t,\(s0)),\(from),if(lt(t,\(s0)+\(d0)),\(from)+((\(cur))-(\(from)))*(t-\(s0))/\(d0),\(cur)))"
                    }
                    if si.dx != 0 { x = move(x, si.dx > 0 ? "\(W)" : "-\(W)") }
                    if si.dy != 0 { y = move(y, si.dy > 0 ? "\(H)" : "-\(H)") }
                    if si.push {
                        // всё, что уже собрано под клипом, уезжает в противоположную сторону
                        let ex = -si.dx * W, ey = -si.dy * H
                        let k = "\(step)"
                        parts.append("[\(cur)]split[pa\(k)][pb\(k)]")
                        parts.append("color=c=black:s=\(W)x\(H):r=\(fps):d=\(n(D)),format=yuv420p[pk\(k)]")
                        let bl = si.whip ? "gblur=sigma=\(max(10, W / 60)):sigmaV=0:enable='between(t,\(s0),\(n(si.s + si.d)))'," : ""
                        parts.append("[pb\(k)]\(bl)null[pbb\(k)]")
                        parts.append("[pk\(k)][pbb\(k)]overlay=x='\(ex)*\(prog)':y='\(ey)*\(prog)':eof_action=pass[ps\(k)]")
                        parts.append("[pa\(k)][ps\(k)]overlay=eof_action=pass:enable='between(t,\(s0),\(n(si.s + si.d)))'[pm\(k)]")
                        cur = "pm\(k)"
                    }
                }
                if enE <= enS { enE = enS + 0.04 }
                if let bm = c.blendMode.flatMap({ MBlend(rawValue: $0) }) {
                    // режим наложения: слой ставится на прозрачный кадр, смешивается с тем, что под ним, и кладётся поверх по своей прозрачности
                    let k = "\(step)"
                    // метка стола используется в графе один раз, поэтому он делится на три копии: для смешивания, для прозрачного холста того же размера и для подкладки
                    parts.append("[\(cur)]split=3[bs1\(k)][bs2\(k)][bs3\(k)]")
                    parts.append("[bs2\(k)]format=rgba,colorchannelmixer=rr=0:gg=0:bb=0:aa=0[bc\(k)]")
                    parts.append("[bc\(k)][\(lab)]overlay=x='\(x)':y='\(y)':eof_action=pass:format=auto,format=rgba,split[bf\(k)][bg\(k)]")
                    parts.append("[bg\(k)]alphaextract[bm\(k)]")
                    parts.append("[bs1\(k)]format=gbrp[bb\(k)]")
                    parts.append("[bf\(k)]format=gbrp[bt\(k)]")
                    parts.append("[bb\(k)][bt\(k)]blend=all_mode=\(bm.rawValue):eof_action=pass[bx\(k)]")
                    parts.append("[bx\(k)][bm\(k)]alphamerge[by\(k)]")
                    parts.append("[bs3\(k)][by\(k)]overlay=eof_action=pass:enable='gte(t,\(n(enS)))*lt(t,\(n(enE)))'[\(next)]")
                } else {
                parts.append("[\(cur)][\(lab)]overlay=x='\(x)':y='\(y)':eof_action=pass:enable='gte(t,\(n(enS)))*lt(t,\(n(enE)))'[\(next)]")
                }
                cur = next
                haveVideo = true
                if extra.count == 2 {
                    step += 1
                    let fl = "f\(step)", nx = "o\(step)"
                    parts.append("\(extra[0])[\(fl)]")
                    parts.append("[\(cur)][\(fl)]overlay=eof_action=pass:enable='between(t,\(extra[1]))'[\(nx)]")
                    cur = nx
                }
            }
            _ = haveVideo
            if transparentBase {
                parts = parts.map { $0.contains("overlay=") && !$0.contains("format=auto") ? $0.replacingOccurrences(of: "overlay=", with: "overlay=format=auto:") : $0 }
            }

            // итоговая цепочка: размер и формат вывода
            if let s = exportSettings {
                let f = s.format
                var chain: [String] = []
                if s.compoundOut == 2 {
                    chain.append("scale=trunc(iw/2)*2:trunc(ih/2)*2")
                    chain.append("format=yuva444p10le")
                } else if f == .gif {
                    chain.append("fps=\(s.quality.gifFPS)")
                    chain.append("scale=w=min(\(s.quality.gifWidth)\\,iw):h=-2:flags=lanczos")
                    chain.append("split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5")
                } else {
                    if let side = s.size.side {
                        chain.append("scale=w=if(gte(iw\\,ih)\\,-2\\,min(\(side)\\,iw)):h=if(gte(iw\\,ih)\\,min(\(side)\\,ih)\\,-2):flags=lanczos")
                    }
                    chain.append("scale=trunc(iw/2)*2:trunc(ih/2)*2")
                    chain.append("format=yuv420p")
                }
                parts.append("[\(cur)]" + chain.joined(separator: ",") + "[vout]")
            } else {
                parts.append("[\(cur)]format=yuv420p[vout]")
            }
        }

        // звук
        var audioLabels: [String] = []
        var audioTrackOf: [Int] = []
        if !isStill {
            var k = 0
            let muteSet = Set(project.muteTracks ?? []), soloSet = Set(project.soloTracks ?? [])
            for v in vcs where v.c.hasOwnSound && v.c.off != true {
                let c = v.c
                let tn = MTracks.name(c.track)
                if soloSet.isEmpty ? muteSet.contains(tn) : !soloSet.contains(tn) { continue }
                var af: [String] = c.isRev ? ["asetpts=PTS-STARTPTS", "areverse", "asetpts=PTS-STARTPTS"] : ["asetpts=PTS-STARTPTS"]
                af += tempoChain(c.speed)
                if let vx = c.voice, vx.isActive {
                    if vx.lowCut { af.append("highpass=f=80") }
                    if vx.iso == true { af += MVoice.isolation }
                    if vx.noise > 0 { af.append("afftdn=nr=\([10, 16, 24][min(2, vx.noise - 1)]):nf=-35:tn=1") }
                    if vx.comp > 0 {
                        let i = min(2, vx.comp - 1)
                        af.append("acompressor=threshold=\(n(pow(10, [-18.0, -22.0, -26.0][i] / 20))):ratio=\([2.0, 3.0, 4.0][i]):attack=10:release=120:makeup=\([1.6, 2.2, 3.2][i])")
                    }
                }
                if let fx = c.fx, fx.isActive { af += fx.pre }
                let gdb = min(0, c.normalize == true ? (c.normGain ?? 0) : 0) + min(0, c.gainDB ?? 0)     // нормализация и ослабление клипа; усиление вверх — в конце, с ограничителем
                if abs(gdb) > 0.05 { af.append("volume=\(n(gdb))dB") }
                do {
                    let ks = c.keys ?? []
                    let off = v.cs - c.start
                    var cmds: [String] = []
                    let cmdAt = af.count
                    if c.animEqL {
                        af.append("bass@el=g=0:f=120")
                        cmds.append(cmdScript(ks, off: off, target: "bass@el", params: [("g", 1)], base: c.eqLow ?? 0) { $0.eqL })
                    } else if let g = c.eqLow, abs(g) > 0.05 { af.append("bass=g=\(n(g)):f=120") }
                    if c.animEqM {
                        af.append("equalizer@em=f=1200:t=q:w=0.7:g=0")
                        cmds.append(cmdScript(ks, off: off, target: "equalizer@em", params: [("g", 1)], base: c.eqMid ?? 0) { $0.eqM })
                    } else if let g = c.eqMid, abs(g) > 0.05 { af.append("equalizer=f=1200:t=q:w=0.7:g=\(n(g))") }
                    if c.animEqH {
                        af.append("treble@eh=g=0:f=6000")
                        cmds.append(cmdScript(ks, off: off, target: "treble@eh", params: [("g", 1)], base: c.eqHigh ?? 0) { $0.eqH })
                    } else if let g = c.eqHigh, abs(g) > 0.05 { af.append("treble=g=\(n(g)):f=6000") }
                    let script = cmds.filter { !$0.isEmpty }.joined(separator: ";")
                    if !script.isEmpty { af.insert("asendcmd=c='\(script)'", at: cmdAt) }
                }
                if c.animVol, let ks = c.keys {
                    // громкость по ключевым кадрам: считается на каждом отрезке звука
                    af.append("volume='\(keyExpr(ks, local: "(t+\(n(v.cs - c.start)))", ease: true) { $0.vol ?? c.volume })':eval=frame")
                } else if abs(c.volume - 1) > 0.01 { af.append("volume=\(n(c.volume))") }
                if let fx = c.fx, fx.isActive { af += fx.post }
                let dur = v.e - v.s
                let startsHere = c.start >= a - 0.0001
                if startsHere && c.fadeIn > 0.01 { af.append("afade=t=in:st=0:d=\(n(min(c.fadeIn, dur)))") }
                if startsHere, let tin = transitionIn(c, among: project.clips), tin.prev != nil {
                    af.append("afade=t=in:st=0:d=\(n(min(tin.d, dur)))")
                }
                if let tout = transitionOut(c, among: project.clips) {
                    af.append("afade=t=out:st=\(n(max(0, tout.next.start - v.cs))):d=\(n(tout.d))")
                }
                // звук заехал на соседний звук той же дорожки (звук клипа с переходом): плавная смена по нахлёсту
                if let ao = MontageRender.audioOverlap(c, among: project.clips) {
                    if startsHere && ao.inD > 0.01 { af.append("afade=t=in:st=0:d=\(n(min(ao.inD, dur)))") }
                    if ao.outD > 0.01 { af.append("afade=t=out:st=\(n(max(0, c.start + ao.outAt - v.cs))):d=\(n(ao.outD))") }
                }
                if c.fadeOut > 0.01 {
                    let fo = min(c.fadeOut, dur)
                    af.append("afade=t=out:st=\(n(max(0, c.end - fo - v.cs))):d=\(n(fo))")
                }
                af.append("aformat=sample_rates=48000:channel_layouts=stereo")
                if c.animPan, let ks = c.keys {
                    // панорама по ключам: доля каждого канала считается по времени клипа
                    let pe = keyExpr(ks, local: "(t+\(n(v.cs - c.start)))", ease: true) { min(1, max(-1, $0.pan ?? (c.pan ?? 0))) }
                    af.append("aeval=exprs='val(0)*min(1,1-(\(pe)))|val(1)*min(1,1+(\(pe)))':c=same")
                } else if let pn = c.pan, abs(pn) > 0.01 {
                    let p = min(1, max(-1, pn))
                    af.append("pan=stereo|c0=\(n(min(1, 1 - p)))*c0|c1=\(n(min(1, 1 + p)))*c1")
                }
                // усиление выше 100 %: в самом конце звука клипа, с ограничителем на −1 дБ — как в просмотре нового движка
                if let gb = c.gainDB, gb > 0.05 {
                    af.append("volume=\(n(min(12, gb)))dB")
                    af.append("alimiter=limit=0.891:attack=1:release=80:level=0")
                }
                let ms = Int(max(0, v.s) * 1000)
                af.append("adelay=\(ms)|\(ms)")
                k += 1
                parts.append("[\(v.index):a]" + af.joined(separator: ",") + "[a\(k)]")
                audioLabels.append("[a\(k)]")
                audioTrackOf.append(c.track)
            }
            // дакинг: дорожки диктора → управляющий сигнал → остальной звук притухает
            let voiceOrd = Set(project.duckTracks ?? [])
            let isVoice = audioLabels.indices.map { voiceOrd.contains(audioTrackOf[$0] - MTracks.video) }
            let voiceL = audioLabels.indices.filter { isVoice[$0] }.map { audioLabels[$0] }
            let otherL = audioLabels.indices.filter { !isVoice[$0] }.map { audioLabels[$0] }
            if project.duckOn == true, !voiceL.isEmpty, !otherL.isEmpty {
                let depth = min(40, max(1, project.duckDepth ?? 12))
                let thr = max(0.001, pow(10, -depth / 0.95 / 20))
                let att = min(2000, max(1, project.duckAttack ?? 120))
                let rel = min(9000, max(10, project.duckRelease ?? 700))
                parts.append(voiceL.count >= 2 ? voiceL.joined() + "amix=inputs=\(voiceL.count):duration=longest:normalize=0[dvm]" : "\(voiceL[0])anull[dvm]")
                parts.append("[dvm]asplit=2[dv1][dv2]")
                parts.append(otherL.count >= 2 ? otherL.joined() + "amix=inputs=\(otherL.count):duration=longest:normalize=0[dom]" : "\(otherL[0])anull[dom]")
                // голос → «включено/выключено»: гейт убирает шум, огромное усиление и лимитер делают уровень постоянным
                parts.append("[dv2]agate=threshold=0.015:ratio=10:attack=10:release=80,volume=50dB,alimiter=limit=1:attack=0.1:release=1:level=0[dctl]")
                parts.append("[dom][dctl]sidechaincompress=threshold=\(n(thr)):ratio=20:attack=\(n(att)):release=\(n(rel)):makeup=1:knee=1:detection=peak[dod]")
                parts.append("[dod][dv1]amix=inputs=2:duration=longest:normalize=0[aout]")
            } else if audioLabels.count >= 2 {
                parts.append(audioLabels.joined() + "amix=inputs=\(audioLabels.count):duration=longest:normalize=0[aout]")
            } else if audioLabels.count == 1 {
                parts.append("\(audioLabels[0])anull[aout]")
            }
        }
        if !audioLabels.isEmpty, case .export(let es) = mode {
            var post: [String] = []
            if let g = project.masterVolume, abs(g - 1) > 0.01 { post.append("volume=\(n(g))") }
            if es.loudness && es.compoundOut == 0 { post.append("loudnorm=I=\(n(es.loudTarget)):TP=-1.5:LRA=11") }
            if !post.isEmpty, let k = parts.lastIndex(where: { $0.hasSuffix("[aout]") }) {
                parts[k] = String(parts[k].dropLast("[aout]".count)) + "[amst]"
                parts.append("[amst]" + post.joined(separator: ",") + ",aformat=sample_rates=48000:channel_layouts=stereo[aout]")
            }
        }
        let haveAudio = !audioLabels.isEmpty

        var args = ["-hide_banner", "-nostdin", "-y"] + inputs
        args += ["-filter_complex", parts.joined(separator: ";")]

        if isStill {
            args += ["-map", "[vout]", "-ss", n(skip), "-frames:v", "1", "-an", "-loglevel", "error",
                     "-f", "image2pipe", "-c:v", "png", "pipe:1"]
            return Plan(args: args, duration: 0, temp: temps)
        }
        if case .preview = mode {
            args += ["-map", "[vout]"]
            if haveAudio { args += ["-map", "[aout]"] }
            args += ["-ss", n(skip), "-t", n(b - t0),
                     "-c:v", "libx264", "-preset", "ultrafast", "-crf", "30", "-pix_fmt", "yuv420p", "-r", "\(fps)"]
            // звук без сжатия: у AAC в начале и конце каждого куска есть «подушка», которая даёт щелчок или паузу на стыке кусков
            args += haveAudio ? ["-c:a", "pcm_s16le", "-ar", "48000", "-ac", "2"] : ["-an"]
            args += ["-movflags", "+faststart", "-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", "mov", "__OUTPUT__"]
            return Plan(args: args, duration: b - t0, temp: temps)
        }
        // вывод
        guard let s = exportSettings else { throw MError("") }
        if s.soundOnly {
            guard haveAudio else { throw MError(T("В проекте нет звука")) }
            let af = s.audioFormat
            guard t.has(encoder: af.encoder) else { throw MError(LF("common.noEncoder", af.encoder)) }
            args += ["-map", "[aout]", "-t", n(D)]
            args += af.encodeArgs(kbps: s.audioKbps)
            args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", af.muxer, "__OUTPUT__"]
            return Plan(args: args, duration: D, temp: temps)
        }
        if s.compoundOut != 0 {
            args += ["-map", "[vout]"]
            if haveAudio { args += ["-map", "[aout]"] }
            args += ["-t", n(D)]
            if s.compoundOut == 2 {
                guard t.has(encoder: "prores_ks") else { throw MError(LF("common.noEncoder", "prores_ks")) }
                args += ["-c:v", "prores_ks", "-profile:v", "4", "-qscale:v", "14", "-pix_fmt", "yuva444p10le", "-vendor", "apl0"]
            } else {
                args += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "12", "-pix_fmt", "yuv420p"]
            }
            args += haveAudio ? ["-c:a", "pcm_s16le", "-ar", "48000", "-ac", "2"] : ["-an"]
            args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", "mov", "__OUTPUT__"]
            return Plan(args: args, duration: D, temp: temps)
        }
        let f = s.format
        let enc: String
        switch f {
        case .webm: enc = "libvpx-vp9"
        case .gif: enc = "gif"
        case .avi: enc = "mpeg4"
        default: enc = s.codec == .hevc ? "libx265" : "libx264"
        }
        guard t.has(encoder: enc) else { throw MError(LF("common.noEncoder", enc)) }
        let audio = f.hasAudio && haveAudio
        args += ["-map", "[vout]"]
        if audio { args += ["-map", "[aout]"] }
        args += ["-t", n(D)]
        if s.hardware, [.mp4, .mov, .mkv].contains(f), t.has(encoder: s.codec == .hevc ? "hevc_videotoolbox" : "h264_videotoolbox") {
            // аппаратное кодирование: качество задаётся битрейтом от размера кадра и частоты кадров
            let bpp: Double = { switch s.quality { case .best: return 0.13; case .transparent: return 0.085; case .small: return 0.055 } }()
            let k = s.codec == .hevc ? 0.65 : 1.0
            let mbps = s.videoKbps.map { Double($0) / 1000 } ?? max(1.0, Double(W * H * fps) * bpp * k / 1_000_000)
            if s.codec == .hevc {
                args += ["-c:v", "hevc_videotoolbox", "-b:v", "\(Int(mbps * 1000))k", "-allow_sw", "1"]
                if f != .mkv { args += ["-tag:v", "hvc1"] }
            } else {
                args += ["-c:v", "h264_videotoolbox", "-b:v", "\(Int(mbps * 1000))k", "-profile:v", "high", "-allow_sw", "1"]
            }
        } else {
            args += VideoConverter.videoEncodeArgs(f, codec: s.codec, quality: s.quality, preset: s.speed.preset, videoKbps: s.videoKbps)
        }
        if audio { args += VideoConverter.audioEncodeArgs(f, quality: s.quality) } else { args += ["-an"] }
        if f == .mp4 || f == .mov { args += ["-movflags", "+faststart"] }
        args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", f.muxer, "__OUTPUT__"]
        return Plan(args: args, duration: D, temp: temps)
    }

    static func runStill(_ t: FFTools, _ plan: Plan) -> NSImage? {
        let p = Process()
        p.executableURL = t.ffmpeg
        p.arguments = plan.args
        let pipe = Pipe()
        p.standardOutput = pipe
        // ошибки ffmpeg пишутся в файл: если кадр не собрался, там видно почему (при успехе файл убирается)
        let logURL = ToolsManager.supportDir.appendingPathComponent("montage-frame-error.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let logHandle = try? FileHandle(forWritingTo: logURL)
        p.standardError = logHandle ?? FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let ok = p.terminationStatus == 0
        if let h = logHandle {
            if !ok { h.write(Data(("\n--- команда ---\n" + plan.args.joined(separator: " ") + "\n").utf8)) }
            try? h.close()
            if ok { try? FileManager.default.removeItem(at: logURL) }
        }
        return ok ? NSImage(data: data) : nil
    }
}

// MARK: - Модель

final class MontageModel: ObservableObject {
    static let shared = MontageModel()

    @Published var project = MProject() { didSet { clipIndex = nil; totalCache = nil; menuRev &+= 1; syncTracks(); keyCache = nil; projectChanged(old: oldValue) } }

    func syncTracks() {
        MTracks.video = min(max(project.vTracks ?? 3, 1), MTracks.maxVideo)
        MTracks.audio = min(max(project.aTracks ?? 3, 1), MTracks.maxAudio)
    }

    // Кеш предпросмотра: кадры и собранные отрезки привязаны к состоянию проекта,
    // поэтому после правки устаревшие не используются, а после отмены правки находятся снова
    /// Пока тянут край клипа, в окне просмотра показывается кадр на этом краю (nil — кадр под красным маркером)
    var scrubTime: Double?
    var frameTime: Double {
        if mouseHeld { return playhead }          // кнопка мыши зажата — кадр только из-под красного маркера (ни наведение, ни край обрезки)
        return scrubTime ?? playhead
    }

    /// «Монтаж» — в окне просмотра весь монтаж; «Выбранный» — только выделенные клипы, даже если выше что-то лежит
    @Published var soloMode = false {
        didSet {
            refreshView()
        }
    }

    /// Состав видимых дорожек изменился: кадр или идущий просмотр пересобираются на том же месте, с тем же «играет/пауза»
    func refreshView() {
        keyCache = nil
        updateEngine()
        if engineActive { return }
        if playerURL != nil { restartPreviewSoon() } else { requestFrame(delay: 0) }
    }

    /// Что показывается в окне просмотра
    /// Идёт запись голоса: в просмотр входит только монтаж без записанных дублей, поэтому собранные куски переживают каждый новый дубль
    var recordingMode = false { didSet { if oldValue != recordingMode { updateEngine() } } }
    /// Конец монтажа без записанных с микрофона клипов
    var contentEnd: Double { project.clips.filter { $0.rec != true }.map { $0.end }.max() ?? 0 }

    var viewProject: MProject {
        let p = viewProjectFull
        return titlesInLayer ? Self.stripLayerTitles(p) : p
    }

    /// Простые титры в окне просмотра рисует слой поверх плеера (MontageTitleLayer.swift), а не ffmpeg в куске; в полноэкранном просмотре слоя нет — там титры в куске
    var titlesInLayer: Bool { Self.titleLayerEnabled && !fullscreenOpen && !wantFullscreen }

    /// Монтаж целиком, со всеми титрами (снимок кадра, полноэкранный просмотр)
    var viewProjectFull: MProject {
        if let tp = transitionPreview { return materialized(tp) }
        if recordingMode {
            var p = project
            p.clips = p.clips.filter { $0.rec != true }
            return materialized(p)
        }
        guard soloMode, selection != nil else { return materialized(project) }
        var p = project
        let ids = Set(selectedIDs)
        p.clips = p.clips.filter { ids.contains($0.id) }
        return materialized(p)
    }

    /// Клип с доворотом, но без ключей, собирается как клип с двумя ключами (в начале и в конце) с тем же положением и углом
    func materialized(_ p0: MProject) -> MProject {
        var p = p0
        // нормализация: поправка по пику звука клипа (по уже посчитанной волне файла)
        for i in p.clips.indices where p.clips[i].normalize == true && p.clips[i].hasOwnSound {
            let c = p.clips[i]
            p.clips[i].normGain = MontageThumbs.shared.normGainDB(c.path, c.inPoint, c.outPoint) ?? 0
            if p.clips[i].normGain == 0 { MontageThumbs.shared.ensure(c) }
        }
        guard p.clips.contains(where: { ($0.kind == .video || $0.kind == .image) && (abs($0.angle ?? 0) > 0.05 || $0.quad != nil) && ($0.keys ?? []).isEmpty }) else { return Self.cropBeforeQuad(p) }
        var q = p
        for i in q.clips.indices {
            let c = q.clips[i]
            let a = c.angle ?? 0
            guard c.kind == .video || c.kind == .image, abs(a) > 0.05 || c.quad != nil, (c.keys ?? []).isEmpty else { continue }
            var k0 = snapshotKey(c, at: 0), k1 = snapshotKey(c, at: c.duration)
            if abs(a) > 0.05 { k0.ang = a; k1.ang = a }
            // номера служебных ключей выводятся из номера клипа: случайные меняли бы отпечаток настроек при каждой сборке,
            // и подготовка эффектов начиналась бы заново без конца
            var u = c.id.uuid
            u.15 ^= 1; k0.id = UUID(uuid: u)
            u.15 ^= 3; k1.id = UUID(uuid: u)
            q.clips[i].keys = [k0, k1]
        }
        return Self.cropBeforeQuad(q)
    }

    /// «Геометрия» относится к видимому (обрезанному) кадру — по нему стоят углы и контуры масок. Ключ с обрезкой означает
    /// для вывода «искажать весь исходник и обрезать потом», поэтому неизменная обрезка переносится из ключей в сам клип
    private static func cropBeforeQuad(_ p0: MProject) -> MProject {
        var p = p0
        for i in p.clips.indices {
            let c = p.clips[i]
            guard c.hasQuad, c.animCrop, var ks = c.keys else { continue }
            let crops = ks.map { $0.crop ?? c.crop ?? MCrop() }
            guard let first = crops.first, crops.allSatisfy({ $0 == first }) else { continue }
            for j in ks.indices { ks[j].crop = nil }
            p.clips[i].keys = ks
            p.clips[i].crop = first.isActive ? first : nil
        }
        return p
    }

    /// Доворот клипа на маркере: у клипа с ключами — значение ключа под маркером (ключ создаётся, если его нет), иначе — обычный угол
    func angleAt(_ c: MClip, local: Double? = nil) -> Double {
        if let ks = c.keys, !ks.isEmpty { return c.animAng ? mkInterp(ks, local ?? keyLocal(c), ease: c.linearKeys != true) { $0.ang ?? 0 } : 0 }
        return c.angle ?? 0
    }

    func setAngle(_ id: UUID, _ v: Double) {
        edit(id) { c in
            guard var ks = c.keys, !ks.isEmpty else { c.angle = abs(v) < 0.05 ? nil : v; return }
            let local = keyLocal(c)
            let i: Int
            if let f = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) { i = f }
            else { ks.append(snapshotKey(c, at: local)); ks.sort { $0.t < $1.t }; i = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) ?? 0 }
            ks[i].ang = v
            c.keys = ks
        }
    }
    var viewTotal: Double { total }
    private var keyCache: String?
    private let frameCache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 150; return c }()
    private var previewCache: [(key: String, from: Double, len: Double, url: URL)] = []
    static let chunkLen = 10.0
    /// Сколько кусков просмотра собрано за сеанс (в журнале каждая сборка с отрезком): по нему видно, какая правка вызывает пересборку
    static var chunkBuilds = 0
    /// Последние сборки кусков с причинами (окно «Журнал пересборок просмотра»)
    static var buildLog: [String] = []
    private var projectKey: String {
        if let k = keyCache { return k }
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        let k = (try? e.encode(viewProject)).map { String($0.hashValue) } ?? UUID().uuidString
        keyCache = k
        return k
    }
    private func frameKey(_ time: Double) -> NSString {
        let f = Double(max(1, project.fps))
        return "\(projectKey)@\(Int((time * f).rounded()))" as NSString
    }
    /// Меняется при правке проекта, выборе и буфере: нужен «замороженным» меню на время проигрывания
    var menuRev = 0
    @Published var selection: UUID? {
        didSet {
            menuRev &+= 1
            libraryFocus = false
            UserDefaults.standard.set(selection?.uuidString, forKey: "mt.sel")
            if selection != nil { activeTrack = nil; extraTracks = [] }
            if let s = selection { sourcePath = nil; mediaSel = nil; mediaMulti.removeAll(); extra.remove(s) } else { extra.removeAll() }
            if soloMode { refreshView() }
        }
    }
    /// Исходный файл, который показывается в окне просмотра вместо монтажа (nil — показывается монтаж).
    @Published var sourcePath: String?
    @Published var sourceIsImage = false
    @Published var mediaSel: UUID?
    @Published var mediaMulti: Set<UUID> = []   // несколько файлов библиотеки, выбранных с ⇧ или ⌘ (для удаления разом)
    /// Последним выбирали в библиотеке: Delete убирает файл из неё и не трогает монтаж
    var libraryFocus = false
    @Published var libraryQuery = ""   // строка поиска по библиотеке
    @Published var scrollTick = 0      // каждый раз, когда библиотеку надо прокрутить к выбранному файлу
    /// Режим рамки в окне просмотра: false — размер и место, true — обрезка
    @Published var cropMode = false
    @Published var warpMode = false       // квадратики тянут углы по отдельности («Геометрия»)
    /// При изменении размера сохранять пропорции
    @Published var keepAspect = true
    func showSource(_ x: MMedia) { mediaSel = x.id; sourceIsImage = x.isImage; sourcePath = x.path }
    func showSource(of c: MClip) {
        sourceIsImage = (c.kind == .image)
        sourcePath = c.path
        mediaSel = project.media.first(where: { $0.path == c.path })?.id     // файл подсвечивается в библиотеке слева
        libraryQuery = ""                  // чтобы файл не оказался скрыт поиском
        scrollTick += 1
    }
    func closeSource() { sourcePath = nil; mediaSel = nil }
    /// Когда маркер получил последнее значение: между обновлениями плеера положение маркера оценивается по времени (плавное слежение)
    var playheadStamp = Date()
    var userSeek: ((Double) -> Void)?        // перемотка проигрывания на время (её выставляет плеер)
    /// Снять кадр ровно так, как его показывает окно просмотра нового движка (для «Сравнить кадр с выводом»)
    var engineGrab: ((Double, @escaping (CGImage?) -> Void) -> Void)?
    /// Перерисовать кадр нового движка без пересборки (шторка «до и после» на паузе)
    var engineRedraw: (() -> Void)?
    /// Кадр, который сейчас на мониторе нового движка (без перемотки): для живых скопов
    var engineFrameNow: (() -> CGImage?)?
    /// J / L: направление и скорость проигрывания (0 — обычная скорость playSpeed; −1, −2, −4 — назад; 1, 2, 4 — вперёд)
    @Published var shuttle: Double = 0
    /// Скорость просмотра (0,5×, 1×, 1,5×, 2×) — звук без смены высоты; запоминается
    @Published var playSpeed: Double = UserDefaults.standard.object(forKey: "montagePlaySpeed") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(playSpeed, forKey: "montagePlaySpeed") }
    }
    /// Повтор отрезка между метками «вход» и «выход»; запоминается
    @Published var loopMarks: Bool = UserDefaults.standard.bool(forKey: "montageLoopMarks") {
        didSet { UserDefaults.standard.set(loopMarks, forKey: "montageLoopMarks") }
    }
    /// «До и после» на мониторе: где шторка (доля ширины кадра); nil — выключено
    @Published var splitCompare: Double? = nil {
        didSet {
            let was = MEngine.split != nil
            MEngine.split = splitCompare.map { CGFloat($0) }
            if (MEngine.split != nil) != was { engineRev &+= 1 }          // включили или выключили — новая раскладка (исходники запечённых клипов)
            else { engineRedraw?() }      // на паузе ли — решает сам плеер (признак isPlaying бывает «да» при стоящем плеере)
        }
    }
    var effectiveRate: Double { shuttle != 0 ? shuttle : playSpeed }
    /// Отрезок повтора, если он есть
    var loopRange: (Double, Double)? {
        if let r = transitionLoop { return r }
        guard loopMarks, let a = project.markIn, let b = project.markOut, b - a > 0.2 else { return nil }
        return (a, b)
    }
    /// Где сейчас плеер нового движка (nil — не играет): маркер берёт время прямо у плеера
    var engineTimeNow: (() -> Double?)?
    func estimatedPlayhead(_ now: Date) -> Double {
        // новый движок: время берётся у самого плеера — без угадывания вперёд. Угадывание (+0,25 с от последнего обновления)
        // при пуске забегало вперёд, пока плеер ещё не тронулся, и маркер отскакивал назад, будто пуск идёт несколько раз
        if playerURL == MEngine.liveURL {
            if isPlaying, let t = engineTimeNow?() { return min(max(0, t), max(total, playhead)) }
            return playhead
        }
        let e = playhead + (restarting ? 0 : min(0.25, max(0, now.timeIntervalSince(playheadStamp))))
        return min(max(0, e), max(total, playhead))
    }
    /// Красный маркер. Правка рукой (щелчок, клавиши, ползунок) оповещает интерфейс; во время проигрывания плеер пишет время
    /// «тихо» (setPlayheadQuietly) — иначе 10 раз в секунду пересчитывались бы все панели: стол, каждый клип, свойства, библиотека.
    /// Что должно двигаться вживую (маркер на столе, полоса и время под просмотром, титры слоем, приборы), берёт время у плеера сам (MLive)
    private var playheadStore: Double = 0
    var playhead: Double {
        get { playheadStore }
        set {
            objectWillChange.send()
            let old = playheadStore
            playheadStore = clampPlayhead(newValue)
            playheadStamp = Date()
            if abs(playheadStore - old) > 0.001 { requestFrame(); if !prepRunning { schedulePrep(delay: 2) } }
            if !isPlaying { savePlayheadSoon() }
        }
    }
    /// Маркер в настройки — один раз, когда он полсекунды не двигался (а не на каждом шаге при перетаскивании маркера и прокрутке)
    private var playheadSaveWork: DispatchWorkItem?
    private func savePlayheadSoon() {
        playheadSaveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            UserDefaults.standard.set(self.playheadStore, forKey: "mt.playhead")
        }
        playheadSaveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    /// Маркер не уходит за пределы монтажа (щелчок правее последнего клипа, кадр под мышью при пуске, шаг вправо в конце):
    /// пуск всегда идёт с маркера, а за концом играть нечего
    private func clampPlayhead(_ v: Double) -> Double {
        let tot = total
        if v < 0 { return 0 }
        if tot > 0.05, v > tot { return tot }
        return v
    }
    /// Время от плеера во время проигрывания: значение обновляется, интерфейс не пересчитывается
    func setPlayheadQuietly(_ v: Double) {
        playheadStore = clampPlayhead(v)
        playheadStamp = Date()
    }
    /// Ширина видимой части стола, пиксели (сообщает сам стол)
    var tlViewW: Double = 0
    /// Масштаб «весь проект в окне стола»: все клипы на экране и виден хвостик после последнего (⇧Z)
    var fitPps: Double {
        guard tlViewW > 50 else { return 1 }
        return min(60, max(0.05, tlViewW / (total * 1.1 + 3)))
    }
    /// Самый мелкий масштаб: весь проект занимает пятую часть видимой ширины стола (но не крупнее масштаба «весь проект в окне»)
    var minPps: Double {
        guard tlViewW > 50 else { return 1 }
        return min(fitPps, max(0.005, tlViewW / (5 * max(total, 1))))
    }
    /// Самый крупный масштаб (подбирается): одна секунда на всю видимую ширину стола
    var maxPps: Double { max(minPps * 2, tlViewW > 50 ? tlViewW : 1200) }
    /// Положение ползунка масштаба: 0 … 1 (от самого мелкого до самого крупного, по логарифму)
    var zoomPos: Double {
        // у мелкого края ход ползунка замедлен (степень 1,8): масштаб не схлопывается рывком у самого предела
        get { let lo = minPps; let f = min(1, max(0, log(max(pps, lo) / lo) / log(maxPps / lo))); return pow(f, 1 / 1.8) }
        set { let lo = minPps; pps = lo * pow(maxPps / lo, pow(min(1, max(0, newValue)), 1.8)) }
    }
    var zoomHook: ((Double) -> Void)?       // вызывается перед сменой масштаба: стол запоминает, что держать на месте
    @Published var pps: Double = 60 {
        willSet { if abs(newValue - pps) > 0.0001 { zoomHook?(newValue) } }
        didSet { UserDefaults.standard.set(pps, forKey: "mt.pps") }
    }
    @Published var snap = true { didSet { UserDefaults.standard.set(snap, forKey: "mt.snap") } }
    /// Прилипание в окне просмотра (направляющие) — отдельно от прилипания на столе
    @Published var frameSnap: Bool = UserDefaults.standard.object(forKey: "montageFrameSnap") as? Bool ?? true {
        didSet { UserDefaults.standard.set(frameSnap, forKey: "montageFrameSnap") }
    }
    @Published var previewImage: NSImage?
    @Published var playerURL: URL?
    @Published var previewBase: Double = 0
    @Published var isPlaying = false      // при запуске просмотр стоит (было true — тогда до первого пуска кадр на паузе не перерисовывался после правок)
    @Published var restarting = false      // просмотр пересобирается после перемотки: на экране неподвижный кадр
    var buildingChunk = false
    @Published var waitingNext = false
    var previewSession = UUID()
    /// Новый движок просмотра (MontageEngine.swift): почему он сейчас не годится (nil — годится) и счётчик правок для окна просмотра
    @Published var engineReason: String? = ""
    @Published var engineRev = 0
    /// Долгие дела в фоне (MontageBackground.swift): окно не закрывают, ход виден слева внизу
    @Published var bgTasks: [MBgTask] = []
    /// Сколько фоновых дел сейчас пишут в библиотеку (закладки файлов, каталог): пока они идут, отмена правки монтажа их не стирает
    var bgMetaWriters = 0
    var engineActive: Bool { engineReason == nil && !(fullscreenOpen && !fullscreenEngine) && !wantFullscreen }
    /// Полноэкранный просмотр идёт новым движком (свой плеер с той же сборкой, титры рисует движок)
    var fullscreenEngine = false
    var currentURL: URL?
    var previewLen: Double = 0
    @Published var fullscreenOpen = false
    @Published var bookmarksOpen = false      // окно «Закладки монтажа»
    private var wantFullscreen = false
    private var pendingPlay = true
    @Published var rendering: Double?
    @Published var exporting: Double?
    /// Прогноз при выводе: «осталось … · размер ≈ …»; считается по ходу работы, пока не набралось достаточно — пусто
    @Published var exportInfo: String?
    @Published var exportResult: String?
    @Published var exportedURL: URL?
    var projectEpoch = 0                       // растёт, когда открыт другой проект: вывод в фоне не кладёт готовый файл в чужую библиотеку
    var exportSheetOpen = false                // окно «Вывод в файл» открыто: итог неудачи видно в нём, иначе — табличкой
    @Published var message: String? {          // короткое сообщение: показывается плашкой поверх всех окон (MToast)
        didSet {
            guard message != nil else { return }
            // на следующем шаге: кто забирает текст себе (помощник по фото), успевает это сделать
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let t = self.message else { return }
                self.message = nil
                MToast.shared.show(t)
            }
        }
    }
    @Published var busyProgress: Double?       // доля готового у долгой операции (nil — неизвестно, полоса бегает)
    @Published var busyText: String? {        // идёт долгая операция: окно закрыто табличкой, пока она не кончится
        didSet { if busyText == nil { busyCancellable = false } }
    }
    /// У таблички есть кнопка «Отмена»: так помечены операции помощника ИИ (запрос, перевод, расшифровка)
    @Published var busyCancellable = false
    /// Номер «поколения» долгой операции: отмена увеличивает его, и запоздавший ответ помощника отбрасывается
    var busyEpoch = 0

    func cancelBusy() {
        if compoundBusy { cancelWork() }      // сборка составного клипа: останавливаем ffmpeg
        busyEpoch += 1
        busyText = nil
        busyProgress = nil
        message = T("Отменено")
    }
    @Published var compoundBusy = false     // идёт сборка составного клипа
    /// Файл, в который проект сохранён или из которого открыт (⌘S пишет сюда)
    @Published var projectURL: URL? {
        didSet {
            if let u = projectURL { UserDefaults.standard.set(u.path, forKey: "mt.url") }
            else { UserDefaults.standard.removeObject(forKey: "mt.url") }
        }
    }

    var undoStack: [MProject] = []
    private var redoStack: [MProject] = []
    private var lastCheckpoint = Date.distantPast
    private var saveWork: DispatchWorkItem?
    private var frameWork: DispatchWorkItem?
    private var frameBusy = false
    private var frameQueued = false
    private let lock = NSLock()
    private var process: Process?
    var stopRequested = false

    static var projectDir: URL {
        let u = ToolsManager.supportDir.appendingPathComponent("Montage", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// Собранные куски просмотра: отдельная папка, чтобы её мог найти и очистить инструмент «Очистка мусора»
    static var cacheDir: URL {
        let u = projectDir.appendingPathComponent("PreviewCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static var autosaveURL: URL { projectDir.appendingPathComponent("project.json") }

    /// Кнопка мыши зажата (перетаскивание, маркер, ползунок): просмотр наведением (кадр под мышью и тонкая оранжевая линия) отключён, кадр — из-под маркера;
    /// при отпускании наведение включается обратно
    var mouseHeld = false {      // не @Published: щелчок мышью не должен перерисовывать всё окно (иначе в открытом окне сообщения не нажимается «OK»)
        didSet {
            if mouseHeld, !oldValue { heldCheckpointed = false; endSkim(); NotificationCenter.default.post(name: .montageMouseHeld, object: nil); requestFrame(delay: 0) }
            if !mouseHeld, oldValue {
                // отложенная на время зажатой кнопки сборка просмотра — сразу (если перетаскивание уже закончилось; иначе её сделает endDrag)
                if dragBase == nil, !gestureHold, dragEngineDirty { dragEngineDirty = false; updateEngine() }
                else if engineActive { engineRev &+= 1 }      // кадр под маркером перерисовывается по нынешнему монтажу
                requestFrame(delay: 0)
            }
        }
    }
    private var heldTimer: Timer?
    private func watchMouseButton() {
        for kind in [NSEvent.EventTypeMask.leftMouseDown, .leftMouseUp] {
            NSEvent.addLocalMonitorForEvents(matching: kind) { [weak self] e in
                guard let self = self else { return e }
                if e.type == .leftMouseDown {
                    // только жесты на монтажном столе (клипы, края, маркер); ползунки свойств и прочее — как обычно, с живым просмотром
                    guard MSkimOverlay.V.onTimeline(e) else { return e }
                    self.mouseHeld = true
                    self.heldTimer?.invalidate()
                    // кнопку отпустили внутри элемента, который сам забирает события (ползунок), — монитор отпускания его не видит; поэтому ещё и опрос
                    let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] tm in
                        if NSEvent.pressedMouseButtons & 1 == 0 { self?.mouseHeld = false; tm.invalidate() }
                    }
                    RunLoop.main.add(t, forMode: .common)
                    self.heldTimer = t
                } else {
                    self.mouseHeld = false
                    self.heldTimer?.invalidate()
                }
                return e
            }
        }
    }

    init() {
        watchMouseButton()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshMissing()
            MontageThumbs.shared.retryFailed()
        }
        // собранные отрезки просмотра от прошлого запуска остаются, если их отпечаток записан в индексе; всё прочее — лишнее
        loadPreviewIndex()
        // готова лёгкая копия файла, который система не читает: монтаж может перейти на новый движок
        NotificationCenter.default.addObserver(forName: .montageProxyChanged, object: nil, queue: .main) { [weak self] _ in self?.updateEngine() }
        MEnginePrep.model = self            // разворот, стабилизация и обработка звука готовятся в фоне — ход слева внизу
        NotificationCenter.default.addObserver(forName: .montageEngineCube, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.engineActive else { return }
            self.engineRev &+= 1            // готова точная таблица цвета — кадр перерисовывается по ней
        }
        DispatchQueue.main.async { [weak self] in self?.updateEngine() }
        if let d = try? Data(contentsOf: Self.autosaveURL), let p = try? JSONDecoder().decode(MProject.self, from: d) {
            project = p
            syncTracks()
        }
        // где остановились: указатель, масштаб, выбранный клип и файл проекта
        let d = UserDefaults.standard
        let pp = d.double(forKey: "mt.pps")
        if pp >= 1 && pp <= 300 { pps = pp }
        if d.object(forKey: "mt.snap") != nil { snap = d.bool(forKey: "mt.snap") }
        playhead = max(0, d.double(forKey: "mt.playhead"))
        if let s = d.string(forKey: "mt.sel"), let id = UUID(uuidString: s), project.clips.contains(where: { $0.id == id }) { selection = id }
        if let path = d.string(forKey: "mt.url"), FileManager.default.fileExists(atPath: path) { projectURL = URL(fileURLWithPath: path) }
        NotificationCenter.default.addObserver(forName: .toolsReady, object: nil, queue: .main) { [weak self] _ in
            self?.probeMissing()
            self?.requestFrame(delay: 0)
            self?.schedulePrep(delay: 3)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.flush()
        }
    }

    /// Записывает проект немедленно (при закрытии окна и выходе)
    func flush() {
        saveWork?.cancel()
        if let d = try? JSONEncoder().encode(project) { try? d.write(to: Self.autosaveURL, options: .atomic) }
    }

    var total: Double {
        if let t = totalCache { return t }
        let t = project.clips.map { $0.end }.max() ?? 0
        totalCache = t
        return t
    }
    var selected: MClip? { selection.flatMap { id in project.clips.first { $0.id == id } } }

    // MARK: сохранение и отмена

    /// Только то, что влияет на картинку и звук просмотра: заметки, закладки, папки библиотеки, отметки вывода, общая громкость и т. п. отброшены
    static func previewProjection(_ p: MProject) -> MProject {
        var q = p
        // звуковые дорожки нумеруются после видео: добавление дорожки видео (например, под новый титр) сдвигает номера всех звуковых клипов,
        // хотя ни картинка, ни звук не меняются; поэтому номера звуковых дорожек считаются от их начала, а число дорожек отбрасывается
        let v = q.vTracks ?? 3
        q.vTracks = nil; q.aTracks = nil
        for i in q.clips.indices where q.clips[i].track >= v { q.clips[i].track = 1000 + q.clips[i].track - v }
        q.folders = nil; q.bookmarks = nil; q.bookmarkLabels = nil; q.markIn = nil; q.markOut = nil; q.masterVolume = nil; q.lockTracks = nil
        for i in q.media.indices {
            q.media[i].folder = nil; q.media[i].note = nil; q.media[i].marks = nil; q.media[i].bookmark = nil
            q.media[i].catalog = nil; q.media[i].probed = false
        }
        return q
    }

    private func projectChanged(old: MProject) {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.flush()
            self.refreshMissing()
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
        // монтаж стал короче и маркер остался за его концом (удаление, вырезание, отмена, обрезка) — маркер встаёт на конец; во время перетаскивания не трогаем
        if dragBase == nil, !gestureHold, total > 0.05, playheadStore > total + 0.001 { playhead = total }
        // Правка, не меняющая ни картинку, ни звук (заметки, закладки, папки, разбор библиотеки и т. п.), просмотр не трогает:
        // не обрывает воспроизведение и ничего не пересобирает
        if previewKey(old) == previewKey(project) { return }
        // перетаскивание и обрезка клипа: сборка плеера — не чаще 4 раз в секунду (раньше — на каждом движении мыши, до 60 раз в секунду),
        // окончательная — когда кнопку отпустили (endDrag). Кадр на краю всё это время показывает плеер
        if dragBase != nil || gestureHold, engineActive {
            // кнопка мыши зажата — просмотр не пересобирается (иначе окно моргает): стоит кадр под маркером, сборка — при отпускании
            if mouseHeld { dragEngineDirty = true; return }
            dragEngineUpdate(); return
        }
        updateEngine()
        if engineActive { return }          // новый движок пересчитает кадр сам, ничего не собирая
        // Собранный просмотр больше не соответствует монтажу — убираем его, кадр обновится сам
        if rendering != nil { cancelWork() }
        if playerURL != nil { closePreview() } else { requestFrame() }
        schedulePrep(delay: 2)
    }

    /// Точка отмены для правок подряд (ползунок, перетаскивание): пока кнопка мыши зажата — одна на весь жест (на его начало),
    /// иначе — если с прошлой правки прошло больше секунды
    private var heldCheckpointed = false
    func softCheckpoint() {
        if mouseHeld {
            if !heldCheckpointed { checkpoint(); heldCheckpointed = true }
            lastCheckpoint = Date()
            return
        }
        if Date().timeIntervalSince(lastCheckpoint) > 1.0 { checkpoint() }
    }

    func checkpoint() {
        undoStack.append(project)
        if undoStack.count > 80 { undoStack.removeFirst() }
        redoStack.removeAll()
        lastCheckpoint = Date()
    }

    /// Пока фоновое дело размечает библиотеку, отмена и повтор правок монтажа не трогают закладки и каталог файлов
    private func keepBgMeta(_ p: MProject) -> MProject {
        guard bgMetaWriters > 0 else { return p }
        var q = p
        for i in q.media.indices {
            if let cur = project.media.first(where: { $0.id == q.media[i].id }) { q.media[i].marks = cur.marks; q.media[i].catalog = cur.catalog }
        }
        return q
    }

    func undo() {
        guard let p = undoStack.popLast() else { return }
        redoStack.append(project)
        project = keepBgMeta(p)
        if let s = selection, !project.clips.contains(where: { $0.id == s }) { selection = nil }
    }

    func redo() {
        guard let p = redoStack.popLast() else { return }
        undoStack.append(project)
        project = keepBgMeta(p)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Правка свойств клипа; подряд идущие правки (ползунок) попадают в одну отмену
    func edit(_ id: UUID, _ f: (inout MClip) -> Void) {
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
        softCheckpoint()
        lastCheckpoint = Date()
        var c = project.clips[i]
        f(&c)
        project.clips[i] = c
    }

    func newProject() {
        projectEpoch &+= 1
        clearPreviewCache()
        checkpoint()
        project = MProject()
        projectURL = nil
        selection = nil
        playhead = 0
    }

    func saveProject(to url: URL) {
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(project).write(to: url, options: .atomic)
            projectURL = url
        } catch {
            message = T("Не удалось сохранить") + ": " + error.localizedDescription
        }
    }

    func openProject(_ url: URL) {
        guard let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(MProject.self, from: d) else {
            message = T("Не удалось открыть проект")
            return
        }
        projectEpoch &+= 1
        clearPreviewCache()
        checkpoint()
        project = p
        projectURL = url
        selection = nil
        playhead = 0
        let missing = p.media.filter { !FileManager.default.fileExists(atPath: $0.path) }.map { $0.name }
        if !missing.isEmpty {
            message = Tf("Не найдены файлы: %@", missing.prefix(5).joined(separator: ", ") + (missing.count > 5 ? "…" : ""))
        }
    }

    // MARK: библиотека файлов

    /// Перетаскивание в окно. Программы вроде браузера не отдают путь к файлу, а только временную копию, которая потом стирается —
    /// такой файл «потерял бы» путь, поэтому его не принимаем: его добавляют кнопкой «Добавить в библиотеку»
    func dropFiles(_ urls: [URL]) {
        let real = urls.filter { !$0.path.contains("/dc-drop-") }
        if real.count < urls.count {
            message = T("Не удалось получить путь к файлу (так бывает при перетаскивании из браузера, а также если у «Пуска» нет доступа к папке файла), и файл потерялся бы. Добавьте его кнопкой «Добавить в библиотеку».")
            let d = dropDiagQueue_snapshot()
            if !d.isEmpty { message! += "\n" + d }
        }
        if !real.isEmpty { addFiles(real) }
    }

    func addFiles(_ urls: [URL]) {
        // папки не добавляем: случайный двойной щелчок по большой папке тянул в проект всё её содержимое
        var skippedFolders = 0
        let plain = urls.filter { u in
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue { skippedFolders += 1; return false }
            return true
        }
        if skippedFolders > 0 { message = T("Папки в проект не добавляются — выберите файлы.") }
        let files = plain.filter { isMediaFile($0) || ImageConverter.isImage($0) }
        var added = false
        for f in files {
            if project.media.contains(where: { $0.path == f.path }) { continue }
            var m = MMedia(path: f.path, name: f.lastPathComponent)
            m.bookmark = try? f.bookmarkData()
            m.isImage = ImageConverter.isImage(f) && !isVideoFile(f)
            m.hasVideo = !isAudioOnlyFile(f)
            project.media.append(m)
            added = true
        }
        if added { probeMissing() }
    }

    func probeMissing() {
        guard let t = ToolsManager.shared.tools else { return }
        ensureCompounds()
        for x in project.media where x.heavy == true { MProxy.ensure(x.path, duration: x.duration) }
        let targets = project.media.filter { (!$0.probed || $0.aspect == nil || ($0.pw == nil && $0.hasVideo) || ($0.heavy == nil && $0.hasVideo) || ($0.codec == nil && $0.hasVideo)) && !$0.isImage }.map { ($0.id, URL(fileURLWithPath: $0.path)) }
        for i in project.media.indices where project.media[i].isImage {
            project.media[i].probed = true
            if project.media[i].aspect == nil || project.media[i].pw == nil, let im = NSImage(contentsOfFile: project.media[i].path), im.size.height > 0 {
                project.media[i].aspect = Double(im.size.width / im.size.height)
                if let rep = im.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 { project.media[i].pw = rep.pixelsWide; project.media[i].ph = rep.pixelsHigh }
                applyPendingSize(project.media[i].path)
            }
        }
        guard !targets.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            for (id, url) in targets {
                let info = MediaInfo.probe(t, url)
                DispatchQueue.main.async {
                    guard let i = self.project.media.firstIndex(where: { $0.id == id }) else { return }
                    self.project.media[i].duration = info.duration ?? 0
                    self.project.media[i].hasAudio = info.hasAudio
                    self.project.media[i].hdr = info.isHDR
                    self.project.media[i].hdrPQ = info.transfer == "smpte2084" ? true : nil
                    self.project.media[i].heavy = info.isHeavy
                    self.project.media[i].codec = info.codec ?? "?"
                    if info.isHeavy { MProxy.ensure(self.project.media[i].path, duration: info.duration) }
                    self.project.media[i].aspect = info.aspect
                    if let w = info.width, let h = info.height, w > 0, h > 0 {
                        let r = Int(abs(info.rotation).rounded()) % 180 == 90
                        self.project.media[i].pw = r ? h : w; self.project.media[i].ph = r ? w : h
                    }
                    self.project.media[i].probed = true
                    self.applyPendingSize(self.project.media[i].path)
                }
            }
        }
    }

    /// Пропорции исходника клипа (если неизвестны — как у кадра проекта)
    func aspect(of c: MClip) -> Double {
        let a = project.media.first(where: { $0.path == c.path })?.aspect ?? Double(project.width) / Double(max(1, project.height))
        return (c.rot ?? 0) % 2 == 1 ? 1 / max(0.01, a) : a       // после поворота на 90° стороны меняются местами
    }

    /// Где клип лежит в кадре проекта (в пикселях кадра) — по тем же правилам, что и при сборке
    func frameRect(_ c: MClip, local: Double? = nil) -> CGRect? {
        guard c.kind == .video || c.kind == .image else { return nil }
        let W = Double(project.width), H = Double(project.height)
        if let kb = keyedBox(c, local: local ?? keyLocal(c)) { return CGRect(x: kb.x * W, y: kb.y * H, width: kb.w * W, height: kb.h * H) }
        if let b = c.box { return CGRect(x: b.x * W, y: b.y * H, width: b.w * W, height: b.h * H) }
        var a = aspect(of: c)
        if let k = c.crop, k.isActive { a *= max(0.1, 1 - k.l - k.r) / max(0.1, 1 - k.t - k.b) }
        var w: Double, h: Double, x: Double, y: Double
        if c.scale < 0.999 {
            w = Double(Int(W * c.scale) / 2 * 2); h = w / a
            if let fx = c.posX, let fy = c.posY { x = (W - w) * fx; y = (H - h) * fy }
            else {
                let col = c.pos % 3, row = c.pos / 3
                x = col == 0 ? 24 : (col == 1 ? (W - w) / 2 : W - w - 24)
                y = row == 0 ? 24 : (row == 1 ? (H - h) / 2 : H - h - 24)
            }
        } else {
            if a >= W / H { w = W; h = W / a } else { h = H; w = H * a }
            x = (W - w) / 2; y = (H - h) / 2
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Размер текста титра в пикселях кадра (по шрифту клипа; многострочный — по самой длинной строке)
    func titleTextSize(_ c: MClip, size: Double) -> CGSize {
        let H = Double(project.height)
        let px = CGFloat(max(8, (H * size).rounded(.down)))
        var tr: NSFontTraitMask = []
        if c.bold == true { tr.insert(.boldFontMask) }
        if c.italic == true { tr.insert(.italicFontMask) }
        let fam = (c.fontName?.isEmpty == false) ? c.fontName! : "Arial"
        // тот самый файл шрифта, которым рисует ffmpeg (иначе рамка считается по другому шрифту и ложится мимо текста)
        var ff: NSFont? = nil
        if let path = MFonts.file(family: c.fontName, bold: c.bold == true, italic: c.italic == true) ?? MontageRender.fontPath(),
           let ds = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor], let d = ds.first {
            ff = CTFontCreateWithFontDescriptor(d, px, nil) as NSFont
        }
        let f = ff ?? NSFontManager.shared.font(withFamily: fam, traits: tr, weight: 5, size: px) ?? NSFont.systemFont(ofSize: px)
        let lines = (c.text.isEmpty ? " " : c.text).components(separatedBy: "\n")
        let w = lines.map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? px
        // ffmpeg считает высоту текста по самим буквам: от верха самой высокой до низа самой низкой, а строки идут с шагом высоты строки шрифта
        let lh = f.ascender - f.descender + f.leading
        var top: CGFloat = 0, bottom: CGFloat = 0
        for l in lines {
            let ct = CTLineCreateWithAttributedString(NSAttributedString(string: l, attributes: [.font: f]))
            let r = CTLineGetBoundsWithOptions(ct, .useGlyphPathBounds)
            top = max(top, r.maxY)
            bottom = max(bottom, -r.minY)
        }
        if top < 1 { top = f.ascender * 0.7 }
        return CGSize(width: max(w, px * 0.5), height: top + lh * CGFloat(lines.count - 1) + bottom)
    }

    /// Размер текста титра и доли места (X, Y) в момент local — по ключам, по свободному положению или по готовой настройке
    func titleState(_ c: MClip, local: Double) -> (fx: Double, fy: Double, size: Double) {
        let ks = c.keys ?? []
        if !ks.isEmpty {
            return (mkInterp(ks, local, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.x }, mkInterp(ks, local, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.y },
                    c.animSize ? mkInterp(ks, local, ease: c.linearKeys != true) { $0.tsize ?? c.textSize } : c.textSize)
        }
        return (c.tx ?? Double(c.textPos % 3) / 2, c.ty ?? Double(c.textPos / 3) / 2, c.textSize)
    }

    /// Где титр лежит в кадре проекта (в пикселях кадра; размер текста считается приблизительно по шрифту)
    func titleRect(_ c: MClip) -> CGRect? {
        guard c.kind == .title else { return nil }
        let W = Double(project.width), H = Double(project.height)
        if c.plate != nil {
            // подложка: рамка — сама картинка подложки (центр tx, ty и размеры в долях кадра), а не крошечный пустой текст
            let pw = max(32, (W * (c.plateW ?? 0.8)).rounded()), ph = max(32, (H * (c.plateH ?? 0.2)).rounded())
            return CGRect(x: (W * (c.tx ?? 0.5)).rounded() - (pw / 2).rounded(.down), y: (H * (c.ty ?? 0.5)).rounded() - (ph / 2).rounded(.down), width: pw, height: ph)
        }
        let st = titleState(c, local: keyLocal(c))
        let sz = titleTextSize(c, size: st.size)
        let x = 24 + (W - Double(sz.width) - 48) * st.fx
        let y = 24 + (H - Double(sz.height) - 48) * st.fy
        return CGRect(x: x, y: y, width: Double(sz.width), height: Double(sz.height))
    }

    /// Место (доли свободного места по X и Y) и размер текста титра на маркере; пустое значение остаётся как есть.
    /// У титра с ключами правится ключ под маркером (или создаётся), иначе — обычные место и размер
    func applyTitleState(_ c: inout MClip, fx: Double? = nil, fy: Double? = nil, size: Double? = nil) {
        guard c.kind == .title else { return }
        let local = keyLocal(c)
        let st = titleState(c, local: local)
        let nx = min(max(fx ?? st.fx, 0), 1), ny = min(max(fy ?? st.fy, 0), 1), ns = min(max(size ?? st.size, 0.03), 0.25)
        guard var ks = c.keys, !ks.isEmpty else {
            c.tx = nx; c.ty = ny; c.textSize = ns
            if fx != nil || fy != nil { c.textPos = min(2, Int((nx * 2).rounded())) + 3 * min(2, Int((ny * 2).rounded())) }
            return
        }
        let i: Int
        if let f = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) { i = f }
        else { ks.append(snapshotKey(c, at: local)); ks.sort { $0.t < $1.t }; i = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) ?? 0 }
        ks[i].x = nx; ks[i].y = ny; ks[i].tsize = ns
        c.keys = ks
    }

    /// Новое место и размер титра (рамкой в окне просмотра): у титра с ключами правится ключ на указателе (или создаётся), иначе — обычное положение
    func applyTitleRect(_ c: inout MClip, rect: CGRect) {
        guard let cur = titleRect(c), cur.height > 1 else { return }
        let W = Double(project.width), H = Double(project.height)
        if c.plate != nil {
            c.plateW = min(max(Double(rect.width) / W, 0.02), 1.5)
            c.plateH = min(max(Double(rect.height) / H, 0.02), 1.5)
            c.tx = min(max(Double(rect.midX) / W, -0.2), 1.2)
            c.ty = min(max(Double(rect.midY) / H, -0.2), 1.2)
            return
        }
        let local = keyLocal(c)
        let st = titleState(c, local: local)
        let ratio = Double(rect.height / cur.height)
        let size = abs(ratio - 1) < 0.002 ? st.size : min(max(st.size * ratio, 0.03), 0.25)
        let sz = titleTextSize(c, size: size)
        let fx = min(max(Double(rect.minX - 24) / max(1, W - Double(sz.width) - 48), 0), 1)
        let fy = min(max(Double(rect.minY - 24) / max(1, H - Double(sz.height) - 48), 0), 1)
        guard var ks = c.keys, !ks.isEmpty else {
            c.tx = fx; c.ty = fy; c.textSize = size
            return
        }
        if !c.hasMotion && c.animatesOther {
            for j in ks.indices { ks[j].x = fx; ks[j].y = fy; if ks[j].tsize != nil || abs(size - st.size) > 0.0001 { ks[j].tsize = size } }
            c.keys = ks
            return
        }
        if c.motionKind != 0 { c.animKind = 0 }
        let i: Int
        if let f = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) { i = f }
        else { ks.append(snapshotKey(c, at: local)); ks.sort { $0.t < $1.t }; i = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) ?? 0 }
        ks[i].x = fx; ks[i].y = fy; ks[i].tsize = size
        c.keys = ks
    }

    // MARK: ключевые кадры

    /// Секунды от начала клипа до указателя (в пределах клипа)
    func keyLocal(_ c: MClip) -> Double { min(max(0, playhead - c.start), c.duration) }

    /// Совместная правка в кадре: клип сдвигается или растягивается преобразованием f целиком — без ключей его место и размер,
    /// с ключами движения каждый ключ (весь путь) тем же преобразованием
    func transformInFrame(_ id: UUID, _ f: (CGRect) -> CGRect) {
        guard let c0 = clip(id), !isLocked(c0) else { return }
        let W = CGFloat(project.width), H = CGFloat(project.height)
        edit(id) { c in
            guard var ks = c.keys, !ks.isEmpty, c.plate == nil else {
                if c.kind == .title {
                    if let r = titleRect(c) { applyTitleRect(&c, rect: f(r)) }
                } else if let r = frameRect(c) {
                    let n = f(r)
                    applyBox(&c, MBox(x: Double(n.minX / W), y: Double(n.minY / H), w: Double(n.width / W), h: Double(n.height / H)))
                }
                return
            }
            for i in ks.indices {
                if c.kind == .title {
                    // рамка титра в этом ключе: клип с одним этим ключом, поставленным на маркер
                    var tmp = c
                    var k = ks[i]; k.t = keyLocal(c); tmp.keys = [k]
                    guard let r = titleRect(tmp) else { continue }
                    applyTitleRect(&tmp, rect: f(r))
                    if let nk = tmp.keys?.first { ks[i].x = nk.x; ks[i].y = nk.y; ks[i].tsize = nk.tsize }
                } else {
                    guard ks[i].w > 0, ks[i].h > 0 else { continue }
                    let n = f(CGRect(x: CGFloat(ks[i].x) * W, y: CGFloat(ks[i].y) * H, width: CGFloat(ks[i].w) * W, height: CGFloat(ks[i].h) * H))
                    ks[i].x = Double(n.minX / W); ks[i].y = Double(n.minY / H); ks[i].w = Double(n.width / W); ks[i].h = Double(n.height / H)
                }
            }
            c.keys = ks
        }
    }

    func keyedBox(_ c: MClip, local: Double) -> MBox? {
        guard let ks = c.keys, !ks.isEmpty, c.kind != .title else { return nil }
        let e = true
        return MBox(x: mkInterp(ks, local, ease: e, spline: c.pathSpline == true) { $0.x }, y: mkInterp(ks, local, ease: e, spline: c.pathSpline == true) { $0.y },
                    w: mkInterp(ks, local, ease: e) { $0.w }, h: mkInterp(ks, local, ease: e) { $0.h })
    }

    /// Обрезка клипа в момент local: по ключам, если они её задают, иначе обычная
    func cropAt(_ c: MClip, local: Double? = nil) -> MCrop? {
        guard c.animCrop, let ks = c.keys else { return c.crop }
        let t = local ?? keyLocal(c)
        func of(_ k: MKey) -> MCrop { k.crop ?? c.crop ?? MCrop() }
        return MCrop(l: mkInterp(ks, t, ease: true) { of($0).l }, r: mkInterp(ks, t, ease: true) { of($0).r },
                     t: mkInterp(ks, t, ease: true) { of($0).t }, b: mkInterp(ks, t, ease: true) { of($0).b })
    }

    /// Ключ со всем, что клип показывает в момент local (значения между уже стоящими ключами или обычные)
    /// «Наезд / отъезд / панорама» (эффект Кена Бёрнса) для выбранных видео и картинок: два ключа положения и размера.
    /// kind: 0 — наезд, 1 — отъезд, 2 — панорама вправо, 3 — влево, 4 — вверх, 5 — вниз; amount — на сколько приближается кадр (0,1 = на 10 %)
    func kenBurns(_ kind: Int, amount: Double) {
        let W = Double(project.width), H = Double(project.height)
        guard !selectedIDs.isEmpty else { return }
        if selLocked() { return }
        if kind < 0 {       // «Без эффекта»: убрать наезд, отъезд или панораму — клип стоит неподвижно, как был
            editSelected { c in
                guard c.kind == .image || c.kind == .video, c.keys != nil else { return }
                c.keys = nil; c.linearKeys = nil; c.pathSpline = nil; c.animKind = nil
            }
            return
        }
        editSelected { c in
            guard c.kind == .image || c.kind == .video else { return }
            // основа: клип такой, каким он стоит сейчас (без прежних ключей): первый кадр эффекта не прыгает в размере
            var base = CGRect(x: 0, y: 0, width: 1, height: 1)
            var plain = c
            plain.keys = nil
            if let r = frameRect(plain) { base = CGRect(x: r.minX / W, y: r.minY / H, width: r.width / W, height: r.height / H) }
            // положение кадра внутри увеличенной картинки: u, v от 0 (левый/верхний край) до 1
            func box(_ s: Double, _ u: Double, _ v: Double) -> MKey {
                let w = base.width * s, h = base.height * s
                var k = MKey(t: 0, x: base.minX + (base.width - w) * u, y: base.minY + (base.height - h) * v)
                k.w = w; k.h = h
                return k
            }
            let z = 1 + max(0.02, amount)
            var a: MKey, b: MKey
            switch kind {
            case 1: a = box(z, 0.5, 0.5); b = box(1, 0.5, 0.5)
            case 2: a = box(z, 0, 0.5); b = box(z, 1, 0.5)
            case 3: a = box(z, 1, 0.5); b = box(z, 0, 0.5)
            case 4: a = box(z, 0.5, 1); b = box(z, 0.5, 0)
            case 5: a = box(z, 0.5, 0); b = box(z, 0.5, 1)
            default: a = box(1, 0.5, 0.5); b = box(z, 0.5, 0.5)
            }
            a.t = 0; b.t = max(0.2, c.duration)
            c.keys = [a, b]
            c.linearKeys = true
            c.animKind = 2
        }
    }

    /// Путь по готовой фигуре: ключи вокруг текущего положения клипа на участке от `from` до `to` (доли длины клипа).
    /// kind: 0 круг, 1 овал, 2 восьмёрка, 3 волна, 4 зигзаг, 5 спираль, 6 отскок, 7 облёт (по овалу, вдали клип меньше)
    func applyPath(_ kind: Int, turns: Double, amount: Double, from: Double = 0, to: Double = 1) {
        guard !selectedIDs.isEmpty, !selLocked() else { return }
        let W = Double(project.width), H = Double(project.height)
        let n = max(0.5, turns), amp = max(0.02, amount)
        let t0 = min(max(from, 0), 0.95), t1 = min(max(to, t0 + 0.05), 1)
        struct P { var u: Double; var dx: Double; var dy: Double; var sc: Double = 1; var ease: Int = 0 }
        var pts: [P] = []
        switch kind {
        case 4:     // зигзаг: n «зубцов» туда-обратно
            let m = max(2, Int((2 * n).rounded()))
            for j in 0...m { let u = Double(j) / Double(m); pts.append(P(u: u, dx: 2 * u - 1, dy: j % 2 == 0 ? 0 : -1)) }
        case 6:     // отскок: падение разгоняется, подъём тормозит
            let m = max(2, Int((2 * n).rounded()))
            for j in 0...m { let u = Double(j) / Double(m); pts.append(P(u: u, dx: 2 * u - 1, dy: j % 2 == 0 ? 0 : -1.6, ease: j % 2 == 0 ? 3 : 2)) }
        default:
            let per = kind == 3 ? 8.0 : 12.0
            let steps = max(8, Int((per * n).rounded()))
            for i in 0...steps {
                let u = Double(i) / Double(steps), th = 2 * Double.pi * n * u
                switch kind {
                case 1: pts.append(P(u: u, dx: sin(th), dy: 0.5 * (cos(th) - 1)))
                case 2: pts.append(P(u: u, dx: sin(th), dy: 0.5 * sin(2 * th)))
                case 3: pts.append(P(u: u, dx: 2 * u - 1, dy: 0.5 * sin(th)))
                case 5: pts.append(P(u: u, dx: u * sin(th), dy: u * (cos(th) - 1)))
                case 7: pts.append(P(u: u, dx: sin(th), dy: 0.35 * (cos(th) - 1), sc: 1 - amp * (1 - cos(th))))
                default: pts.append(P(u: u, dx: sin(th), dy: cos(th) - 1))
                }
            }
        }
        let first = pts[0]
        let curved = [0, 1, 2, 3, 5, 7].contains(kind)
        editSelected { c in
            guard c.kind == .image || c.kind == .video || c.kind == .title else { return }
            let dur = max(0.2, c.duration)
            let cur = snapshotKey(c, at: 0)
            func key(_ q: P, at t: Double) -> MKey {
                var k = cur
                k.id = UUID()
                k.t = t
                k.ease = q.ease
                let dx = (q.dx - first.dx) * amp, dy = (q.dy - first.dy) * amp * (c.kind == .title ? 1 : W / H)
                if c.kind == .title {
                    k.x = min(1, max(0, cur.x + dx)); k.y = min(1, max(0, cur.y + dy))
                } else {
                    let w = cur.w * q.sc, h = cur.h * q.sc
                    k.x = cur.x + dx - (w - cur.w) / 2; k.y = cur.y + dy - (h - cur.h) / 2
                    k.w = w; k.h = h
                }
                return k
            }
            var out: [MKey] = []
            if t0 > 0.001 { out.append(key(pts[0], at: 0)) }
            for q in pts { out.append(key(q, at: (t0 + (t1 - t0) * q.u) * dur)) }
            if t1 < 0.999 { var e = key(pts[pts.count - 1], at: dur); e.ease = 0; out.append(e) }
            out.sort { $0.t < $1.t }
            // совпавшие по времени ключи (начало 0) не нужны
            var clean: [MKey] = []
            for k in out where !(clean.last.map { abs($0.t - k.t) < 0.02 } ?? false) { clean.append(k) }
            c.keys = clean
            c.linearKeys = true
            c.animKind = 1
            c.pathSpline = curved ? true : nil
        }
    }

    func snapshotKey(_ c: MClip, at local: Double) -> MKey {
        var k = MKey(t: local, x: 0, y: 0)
        let ks = c.keys ?? []
        if c.kind == .title {
            if !ks.isEmpty {
                k.x = mkInterp(ks, local, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.x }
                k.y = mkInterp(ks, local, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.y }
            } else {
                k.x = c.tx ?? Double(c.textPos % 3) / 2
                k.y = c.ty ?? Double(c.textPos / 3) / 2
            }
            k.tsize = c.animSize ? mkInterp(ks, local, ease: c.linearKeys != true) { $0.tsize ?? c.textSize } : c.textSize
            k.ang = c.animAng ? mkInterp(ks, local, ease: c.linearKeys != true) { $0.ang ?? 0 } : (ks.isEmpty ? c.angle : nil)
        } else if c.kind == .video || c.kind == .image {
            var tmp = c
            tmp.keys = ks
            let W = Double(project.width), H = Double(project.height)
            if let kb = keyedBox(c, local: local) {
                k.x = kb.x; k.y = kb.y; k.w = kb.w; k.h = kb.h
            } else if let r = frameRect(tmp) {
                k.x = Double(r.minX) / W; k.y = Double(r.minY) / H; k.w = Double(r.width) / W; k.h = Double(r.height) / H
            }
            k.bri = c.animBri ? mkInterp(ks, local, ease: true) { $0.bri ?? (c.color?.brightness ?? 0) } : (c.color?.brightness ?? 0)
            if c.animCrop { k.crop = cropAt(c, local: local) }
            else if c.crop?.isActive == true { k.crop = c.crop }
            if c.hasQuad { k.quad = c.quadAt(ks, local) }
        }
        // остальные свойства запоминаются в новом ключе, только если уже анимируются (иначе остаются обычными)
        if c.kind != .title {
            let b = c.color ?? MColorAdj()
            func cur(_ on: Bool, _ base: Double, _ kp: KeyPath<MKey, Double?>) -> Double? {
                on ? mkInterp(ks, local, ease: true) { $0[keyPath: kp] ?? base } : nil
            }
            k.con = cur(c.animCon, b.contrast, \.con); k.sat = cur(c.animSat, b.saturation, \.sat)
            k.gam = cur(c.animGam, b.gamma, \.gam); k.hue = cur(c.animHue, b.hue, \.hue)
            k.warm = cur(c.animWarm, b.warmth, \.warm); k.sharp = cur(c.animSharp, b.sharpness, \.sharp)
            k.blur = cur(c.animBlur, b.blur, \.blur)
            k.exp = cur(c.animExp, b.exposure, \.exp); k.blk = cur(c.animBlk, b.blackPoint, \.blk)
            k.wht = cur(c.animWht, b.whitePoint, \.wht); k.tnt = cur(c.animTnt, b.tint, \.tnt)
            k.ang = c.animAng ? cur(c.animAng, 0, \.ang) : (ks.isEmpty ? c.angle : nil)
            k.opa = cur(c.animOpa, c.opacity ?? 1, \.opa)
            k.eqL = cur(c.animEqL, c.eqLow ?? 0, \.eqL); k.eqM = cur(c.animEqM, c.eqMid ?? 0, \.eqM); k.eqH = cur(c.animEqH, c.eqHigh ?? 0, \.eqH)
        }
        if c.kind == .title {
            k.opa = c.animOpa ? mkInterp(ks, local, ease: true) { $0.opa ?? (c.opacity ?? 1) } : nil
        }
        if c.hasOwnSound {
            k.vol = c.animVol ? mkInterp(ks, local, ease: true) { $0.vol ?? c.volume } : c.volume
            k.pan = c.animPan ? mkInterp(ks, local, ease: true) { $0.pan ?? (c.pan ?? 0) } : nil
        }
        return k
    }

    /// Ключ на момент local (секунды от начала клипа) с теми же значениями, что получились бы по ключам клипа; свойства, которые клип
    /// не анимирует, в него не попадают (иначе они стали бы анимированными)
    func boundaryKey(_ c: MClip, at local: Double) -> MKey {
        var k = snapshotKey(c, at: local)
        if !c.animBri { k.bri = nil }
        if !c.animVol { k.vol = nil }
        if !c.animCrop { k.crop = nil }
        if !c.animSize { k.tsize = nil }
        if !c.animAng { k.ang = nil }
        if !c.animQuad { k.quad = nil }
        return k
    }

    /// Ключи двух половинок клипа, разрезанного на моменте local: у левой остаются ключи до разреза (плюс ключ на самом разрезе),
    /// у правой — после него, со сдвигом к её началу (плюс ключ на её начале), чтобы анимация продолжалась с того же места
    func splitKeys(_ c: MClip, at local: Double) -> (left: [MKey], right: [MKey])? {
        guard let ks = c.keys, !ks.isEmpty else { return nil }
        let sorted = ks.sorted { $0.t < $1.t }
        var edge = boundaryKey(c, at: local)
        var left = sorted.filter { $0.t < local - 0.001 }
        edge.t = local
        left.append(edge)
        var right = [MKey]()
        var first = edge
        first.id = UUID(); first.t = 0
        right.append(first)
        for var k in sorted where k.t > local + 0.001 { k.t -= local; right.append(k) }
        return (left, right)
    }

    /// Сдвиг центра клипа (или титра) от центра кадра в долях ширины и высоты кадра в момент маркера: 0 — по середине
    func centerOffset(_ c: MClip) -> (x: Double, y: Double)? {
        guard let r = frameRect(c) ?? titleRect(c) else { return nil }
        let W = Double(project.width), H = Double(project.height)
        return (Double(r.midX) / W - 0.5, Double(r.midY) / H - 0.5)
    }

    /// Ставит центр клипа (или титра) со сдвигом от центра кадра; размер не меняется. У клипа с ключами правится ключ на маркере
    func setCenterOffset(_ id: UUID, x: Double? = nil, y: Double? = nil) {
        guard let c0 = clip(id), let r = frameRect(c0) ?? titleRect(c0), let cur = centerOffset(c0) else { return }
        let W = Double(project.width), H = Double(project.height)
        let ox = x ?? cur.x, oy = y ?? cur.y
        let rect = CGRect(x: (0.5 + ox) * W - Double(r.width) / 2, y: (0.5 + oy) * H - Double(r.height) / 2,
                          width: Double(r.width), height: Double(r.height))
        edit(id) { c in
            if c.kind == .title { applyTitleRect(&c, rect: rect) }
            else { applyBox(&c, MBox(x: rect.minX / W, y: rect.minY / H, w: rect.width / W, h: rect.height / H)) }
        }
    }

    /// Размер клипа относительно «вписан в кадр» (1 — вписан, 2 — вдвое крупнее) по его текущей рамке
    func sizeFactor(_ c: MClip) -> Double {
        guard let r = frameRect(c), r.height > 0, r.width > 0 else { return 1 }
        let W = Double(project.width), H = Double(project.height)
        let a = Double(r.width / r.height)
        return Double(r.width) / max(1, a >= W / H ? W : H * a)
    }

    /// Меняет размер клипа от 25 % до 400 % «вписанного» вокруг его центра; место центра не меняется
    func setSizeFactor(_ id: UUID, _ f: Double) {
        guard let c0 = clip(id), let r = frameRect(c0), r.height > 0, r.width > 0 else { return }
        let W = Double(project.width), H = Double(project.height)
        let a = Double(r.width / r.height)
        let nw = (a >= W / H ? W : H * a) * min(4, max(0.25, f)), nh = nw / a
        let x = Double(r.midX) - nw / 2, y = Double(r.midY) - nh / 2
        edit(id) { c in
            c.scale = 1
            applyBox(&c, MBox(x: x / W, y: y / H, w: nw / W, h: nh / H))
        }
    }

    /// Новый размер и место клипа: у клипа с ключами правится ключ на указателе (или создаётся), иначе — обычная рамка
    func applyBox(_ c: inout MClip, _ b: MBox, crop: MCrop? = nil, setCrop: Bool = false) {
        guard var ks = c.keys, !ks.isEmpty else {
            c.box = b
            if setCrop { c.crop = (crop?.isActive == true) ? crop : nil }
            return
        }
        // ключи без движения (только громкость, яркость…): клип просто переставляется, движение не появляется
        if !setCrop && !c.hasMotion && c.animatesOther {
            for j in ks.indices { ks[j].x = b.x; ks[j].y = b.y; ks[j].w = b.w; ks[j].h = b.h }
            c.keys = ks
            return
        }
        if c.motionKind != 0 { c.animKind = 0 }      // правка ключа на маркере превращает готовую анимацию в ручную
        let local = keyLocal(c)
        let i: Int
        if let f = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) { i = f }
        else { ks.append(snapshotKey(c, at: local)); ks.sort { $0.t < $1.t }; i = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) ?? 0 }
        ks[i].x = b.x; ks[i].y = b.y; ks[i].w = b.w; ks[i].h = b.h
        if setCrop {
            let others = ks.indices.contains { $0 != i && ks[$0].crop != nil }
            ks[i].crop = crop?.isActive == true ? crop : ((others || c.crop?.isActive == true) ? MCrop() : nil)
        }
        c.keys = ks
    }

    /// Правка обрезки из обычных ползунков: без ключей — обычная обрезка, с ключами — значение на маркере
    /// (ключ на маркере меняется, а между ключами появляется новый)
    func editCrop(_ c: inout MClip, _ f: (inout MCrop) -> Void) {
        var cr = cropAt(c) ?? MCrop()
        f(&cr)
        if let ks = c.keys, !ks.isEmpty, let b = keyedBox(c, local: keyLocal(c)) {
            applyBox(&c, b, crop: cr, setCrop: true)
        } else {
            c.crop = cr.isActive ? cr : nil
            c.box = nil
        }
    }

    func resetCrop(_ c: inout MClip) {
        c.crop = nil
        if var ks = c.keys { for i in ks.indices { ks[i].crop = nil }; c.keys = ks }
    }

    /// Ключевой кадр на месте указателя с тем, что клип показывает сейчас
    func addKey(_ id: UUID) {
        guard let c = clip(id), c.kind != .audio || c.hasOwnSound else { return }
        let local = keyLocal(c)
        if let ks = c.keys, ks.contains(where: { abs($0.t - local) < 0.04 }) { return }
        let k = snapshotKey(c, at: local)
        checkpoint()
        edit(id) { var ks = $0.keys ?? []; ks.append(k); ks.sort { $0.t < $1.t }; $0.keys = ks; $0.animKind = 0 }
    }

    func editKey(_ id: UUID, _ key: UUID, _ f: (inout MKey) -> Void) {
        edit(id) { c in
            guard var ks = c.keys, let i = ks.firstIndex(where: { $0.id == key }) else { return }
            f(&ks[i])
            c.keys = ks
        }
    }

    /// Передвинуть ключ по времени клипа; соседние ключи не перепрыгивает, к маркеру прилипает
    private var keyDragBase: (UUID, Double)?
    func beginKeyDrag(_ id: UUID, _ key: UUID) {
        guard let k = clip(id)?.keys?.first(where: { $0.id == key }) else { return }
        checkpoint()
        keyDragBase = (key, k.t)
    }
    func dragKey(_ id: UUID, _ key: UUID, dx: Double) {
        if keyDragBase?.0 != key { beginKeyDrag(id, key) }
        guard let c = clip(id), let base = keyDragBase, base.0 == key else { return }
        var t = base.1 + dx / pps
        let pl = playhead - c.start
        if abs(t - pl) * pps < 6 { t = pl }
        setKeyTime(id, key, t, checkpointed: true)
    }
    func endKeyDrag() { keyDragBase = nil }
    func setKeyTime(_ id: UUID, _ key: UUID, _ time: Double, checkpointed: Bool = false) {
        guard let c = clip(id), let ks = c.keys?.sorted(by: { $0.t < $1.t }),
              let i = ks.firstIndex(where: { $0.id == key }) else { return }
        let gap = 0.04
        let lo = i > 0 ? ks[i - 1].t + gap : 0
        let hi = i < ks.count - 1 ? ks[i + 1].t - gap : c.duration
        let t = min(max(time, lo), max(lo, hi))
        if abs(t - ks[i].t) < 0.0005 { return }
        if !checkpointed { checkpoint() }
        editKey(id, key) { $0.t = t }
    }

    func deleteKey(_ id: UUID, _ key: UUID) {
        guard let c = clip(id) else { return }
        if (c.keys ?? []).count <= 1 { clearKeys(id); return }
        checkpoint()
        edit(id) { $0.keys = $0.keys?.filter { $0.id != key } }
    }

    /// Клип, размер которого меняют щипком в окне просмотра (тот же, чью рамку можно тянуть)
    var frameEditID: UUID? {
        guard sourcePath == nil, !(playerURL != nil && isPlaying), let c = selected, !isLocked(c),
              c.kind == .video || c.kind == .image || (c.kind == .title && c.adj != true && c.crawl != true) else { return nil }
        return c.id
    }

    /// Масштаб окна просмотра (щипок): 1 — кадр вписан (или поле вокруг кадра, если выбранный клип больше кадра); сдвиг — в точках экрана
    @Published var viewZoom: CGFloat = 1 { didSet { checkEngineSide() } }
    @Published var viewPan: CGSize = .zero
    var previewArea: CGSize = .zero { didSet { checkEngineSide() } }
    /// Размер кадра движка по большей стороне — по реальному окну просмотра (с Retina и масштабом щипком): 640, 960, 1280 или 1920.
    /// В маленьком окне меньше работы, на большом экране кадр не мягкий; пока размер окна не известен — 1280
    var engineSide: CGFloat {
        let A = previewArea
        guard A.width > 20, A.height > 20 else { return 1280 }
        let W = CGFloat(max(1, project.width)), H = CGFloat(max(1, project.height))
        let fit = min(A.width / W, A.height / H)                  // кадр, вписанный в окно, точки экрана
        let px = max(W, H) * fit * max(1, viewZoom) * (NSScreen.main?.backingScaleFactor ?? 2)
        return [640, 960, 1280].first(where: { $0 >= px * 0.9 }) ?? 1920
    }
    private var lastEngineSide: CGFloat = 0
    /// Окно просмотра сменило ступень размера — кадр пересобирается в новом размере (только на переходе ступени, а не на каждом движении)
    private func checkEngineSide() {
        let s = engineSide
        guard s != lastEngineSide else { return }
        let first = lastEngineSide == 0
        lastEngineSide = s
        if !first, engineActive { updateEngine() }
    }

    /// Во сколько раз кадр меньше вписанного, чтобы выбранный клип (если он больше кадра) был виден целиком с квадратиками
    func autoFrameRatio() -> CGFloat {
        let A = previewArea
        guard A.width > 20, A.height > 20, frameEditID != nil, let c = selected else { return 1 }
        let W = CGFloat(project.width), H = CGFloat(project.height)
        var rects = selectedClips.compactMap { mc -> CGRect? in
            (mc.kind == .video || mc.kind == .image || (mc.kind == .title && mc.adj != true)) ? (frameRect(mc) ?? titleRect(mc)) : nil
        }
        if let r = frameRect(c) ?? titleRect(c) { rects.append(r) }
        var hx = W / 2, hy = H / 2
        for r in rects { hx = max(hx, W / 2 - r.minX, r.maxX - W / 2); hy = max(hy, H / 2 - r.minY, r.maxY - H / 2) }
        guard hx > W / 2 + 0.5 || hy > H / 2 + 0.5 else { return 1 }
        let s0 = min(A.width / W, A.height / H)
        let s = min((A.width - 24) / (2 * hx), (A.height - 24) / (2 * hy))
        return min(1, max(0.3, s / s0))
    }

    /// Щипок: масштаб просмотра (не размер клипа); первый щипок начинается с того, что сейчас на экране
    func zoomView(by f: CGFloat) {
        let cur = viewZoom == 1 ? autoFrameRatio() : viewZoom
        var z = min(8, max(0.2, cur * f))
        if abs(z - 1) < 0.02 { z = 1.0001 }       // ровно 1 — это «как обычно» (с автоматическим полем), а щипок держит свой масштаб
        viewZoom = z
        clampPan()
    }
    func panView(dx: CGFloat, dy: CGFloat) {
        viewPan = CGSize(width: viewPan.width + dx, height: viewPan.height + dy)
        clampPan()
    }
    func resetView() { viewZoom = 1; viewPan = .zero }
    private func clampPan() {
        let A = previewArea
        let W = CGFloat(project.width), H = CGFloat(project.height)
        let s = min(A.width / max(1, W), A.height / max(1, H)) * (viewZoom == 1 ? 1 : viewZoom)
        let mx = max(0, W * s / 2 + A.width / 2 - 40), my = max(0, H * s / 2 + A.height / 2 - 40)
        viewPan = CGSize(width: min(mx, max(-mx, viewPan.width)), height: min(my, max(-my, viewPan.height)))
    }

    /// Готовую анимацию (путь, наезд, камеру) сделать ручной: рамка в кадре начнёт править ключ на маркере
    func makeAnimManual(_ id: UUID) {
        checkpoint()
        edit(id) { $0.animKind = 0 }
    }

    /// Убрать анимацию: клип остаётся таким, каким он сейчас на месте указателя
    func clearKeys(_ id: UUID) {
        guard let c = clip(id) else { return }
        let local = keyLocal(c)
        let kb = keyedBox(c, local: local)
        let kc = cropAt(c, local: local)
        let ks = c.keys ?? []
        checkpoint()
        edit(id) { c in
            c.animKind = nil
            if let b = kb { c.box = b }
            if c.animCrop { c.crop = (kc?.isActive == true) ? kc : nil }
            if c.animBri || c.animCon || c.animSat || c.animGam || c.animHue || c.animWarm || c.animSharp || c.animBlur
                || c.animExp || c.animBlk || c.animWht || c.animTnt {
                var k = c.color ?? MColorAdj()
                func at(_ kp: KeyPath<MKey, Double?>, _ base: Double) -> Double { mkInterp(ks, local, ease: true) { $0[keyPath: kp] ?? base } }
                if c.animBri { k.brightness = at(\.bri, k.brightness) }
                if c.animCon { k.contrast = at(\.con, k.contrast) }
                if c.animSat { k.saturation = at(\.sat, k.saturation) }
                if c.animGam { k.gamma = at(\.gam, k.gamma) }
                if c.animHue { k.hue = at(\.hue, k.hue) }
                if c.animWarm { k.warmth = at(\.warm, k.warmth) }
                if c.animSharp { k.sharpness = at(\.sharp, k.sharpness) }
                if c.animBlur { k.blur = at(\.blur, k.blur) }
                if c.animExp { k.exposure = at(\.exp, k.exposure) }
                if c.animBlk { k.blackPoint = at(\.blk, k.blackPoint) }
                if c.animWht { k.whitePoint = at(\.wht, k.whitePoint) }
                if c.animTnt { k.tint = at(\.tnt, k.tint) }
                c.color = k.isActive ? k : nil
            }
            func eqAt(_ kp: KeyPath<MKey, Double?>, _ base: Double?) -> Double? {
                let g = mkInterp(ks, local, ease: true) { $0[keyPath: kp] ?? (base ?? 0) }
                return abs(g) < 0.05 ? nil : g
            }
            if c.animEqL { c.eqLow = eqAt(\.eqL, c.eqLow) }
            if c.animEqM { c.eqMid = eqAt(\.eqM, c.eqMid) }
            if c.animEqH { c.eqHigh = eqAt(\.eqH, c.eqHigh) }
            if c.animVol { c.volume = mkInterp(ks, local, ease: true) { $0.vol ?? c.volume } }
            if c.animPan {
                let pn = mkInterp(ks, local, ease: true) { $0.pan ?? (c.pan ?? 0) }
                c.pan = abs(pn) < 0.04 ? nil : pn
            }
            if c.animOpa {
                let o = mkInterp(ks, local, ease: true) { $0.opa ?? (c.opacity ?? 1) }
                c.opacity = o < 0.999 ? o : nil
            }
            if c.kind == .title, !ks.isEmpty {
                let x = mkInterp(ks, local, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.x }
                let y = mkInterp(ks, local, ease: c.linearKeys != true, spline: c.pathSpline == true) { $0.y }
                c.textPos = min(2, Int((y * 2).rounded())) * 3 + min(2, Int((x * 2).rounded()))
                c.tx = x; c.ty = y
                if c.animSize { c.textSize = mkInterp(ks, local, ease: c.linearKeys != true) { $0.tsize ?? c.textSize } }
            }
            c.keys = nil
            c.keyEase = nil
            c.pathSpline = nil
            c.linearKeys = nil
        }
    }

    /// Подгоняет клип под кадр проекта: fill == false — вписать по большей стороне (видно всё), true — на весь кадр (лишнее уходит за края)
    /// Повернуть на четверть оборота (по часовой — 1, против — −1). Рамка и обрезка сбрасываются: после поворота они не подходят
    func rotateClip(_ id: UUID, by d: Int) {
        edit(id) { $0.rot = ((($0.rot ?? 0) + d) % 4 + 4) % 4 }
        resetGeometryAll(id, orientation: false)
    }

    /// Отзеркалить; обрезка зеркалится вместе с картинкой
    func flipClip(_ id: UUID, horizontal: Bool) {
        edit(id) { c in
            if horizontal { c.flipH = c.flipH == true ? nil : true } else { c.flipV = c.flipV == true ? nil : true }
            func mirror(_ k: inout MCrop?) {
                guard var cr = k else { return }
                if horizontal { swap(&cr.l, &cr.r) } else { swap(&cr.t, &cr.b) }
                k = cr
            }
            mirror(&c.crop)
            if var ks = c.keys { for i in ks.indices { mirror(&ks[i].crop) }; c.keys = ks }
        }
    }

    /// Кнопка «Вернуть размер и место по умолчанию». Маркер на ключе — откатывается этот ключ (положение, размер, обрезка, доворот)
    /// и разворот с зеркалом клипа; иначе откатываются обычные свойства клипа (рамка, обрезка, разворот, зеркало), а ключи не трогаются
    func resetGeometry(_ id: UUID) {
        guard let c0 = clip(id) else { return }
        let local = keyLocal(c0)
        if c0.kind == .title {
            // титр: место (внизу по центру), размер текста и поворот; если маркер на ключе — откатывается только этот ключ
            if let ks = c0.keys, let ki = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) {
                let key = ks[ki].id
                edit(id) { c in
                    guard var ks = c.keys, let i = ks.firstIndex(where: { $0.id == key }) else { return }
                    ks[i].x = 0.5; ks[i].y = 1; ks[i].tsize = 0.08; ks[i].ang = nil
                    c.keys = ks
                }
            } else {
                edit(id) { c in c.tx = nil; c.ty = nil; c.textPos = 7; c.textSize = 0.08; c.angle = nil }
            }
            return
        }
        if c0.kind != .title, let ks = c0.keys, let ki = ks.firstIndex(where: { abs($0.t - local) < 0.04 }) {
            let W = Double(project.width), H = Double(project.height)
            // разворот и зеркало — свойства всего клипа: откат сбрасывает и их, а размер считается уже без разворота
            var upright = c0
            upright.rot = nil
            let a = aspect(of: upright)
            let w: Double, h: Double
            if a >= W / H { w = W; h = W / a } else { h = H; w = H * a }
            let key = ks[ki].id
            edit(id) { c in
                c.rot = nil; c.flipH = nil; c.flipV = nil; c.angle = nil; c.quad = nil
                guard var ks = c.keys, let i = ks.firstIndex(where: { $0.id == key }) else { return }
                ks[i].x = (W - w) / 2 / W; ks[i].y = (H - h) / 2 / H; ks[i].w = w / W; ks[i].h = h / H
                ks[i].crop = nil; ks[i].ang = nil; ks[i].quad = nil
                c.keys = ks
            }
            return
        }
        edit(id) { c in
            c.box = nil; c.scale = 1; c.posX = nil; c.posY = nil; c.crop = nil
            c.rot = nil; c.flipH = nil; c.flipV = nil; c.angle = nil; c.quad = nil
        }
    }

    /// Откат всех геометрических правок клипа вместе со всеми ключами (после поворота на 90°): размер, место, обрезка и геометрия ключей.
    /// Ключи, в которых были только положение и размер, убираются; в остальных (яркость, звук…) остаётся только их содержимое.
    func resetGeometryAll(_ id: UUID, orientation: Bool = true) {
        guard var c0 = clip(id) else { return }
        if orientation { c0.rot = nil }
        // положение по умолчанию — «вписать в кадр» (так клип стоит без правок)
        var def: MBox?
        let a0 = aspect(of: c0)
        if c0.kind == .video || c0.kind == .image {
            let W = Double(project.width), H = Double(project.height)
            let a = a0
            let w: Double, h: Double
            if a >= W / H { w = W; h = W / a } else { h = H; w = H * a }
            def = MBox(x: (W - w) / 2 / W, y: (H - h) / 2 / H, w: w / W, h: h / H)
        }
        edit(id) { c in
            c.box = nil; c.scale = 1; c.posX = nil; c.posY = nil; c.crop = nil
            if orientation { c.rot = nil; c.flipH = nil; c.flipV = nil; c.angle = nil }
            c.quad = nil
            guard var ks = c.keys else { return }
            for i in ks.indices {
                ks[i].crop = nil; ks[i].ang = nil; ks[i].quad = nil
                if c.kind != .title, let d = def { ks[i].x = d.x; ks[i].y = d.y; ks[i].w = d.w; ks[i].h = d.h }
            }
            ks.removeAll { $0.vol == nil && $0.bri == nil && $0.tsize == nil && $0.con == nil && $0.sat == nil && $0.gam == nil
                && $0.hue == nil && $0.warm == nil && $0.sharp == nil && $0.blur == nil && $0.eqL == nil && $0.eqM == nil && $0.eqH == nil && $0.opa == nil
                && $0.exp == nil && $0.blk == nil && $0.wht == nil && $0.tnt == nil && $0.pan == nil && c.kind != .title }
            c.keys = ks.isEmpty ? nil : ks
        }
    }

    func fitClip(_ id: UUID, fill: Bool) {
        guard let c = clip(id), let r = frameRect(c), r.height > 0 else { return }
        let W = Double(project.width), H = Double(project.height)
        let a = Double(r.width / r.height)
        var w: Double, h: Double
        if (a >= W / H) != fill { w = W; h = W / a } else { h = H; w = H * a }
        edit(id) { applyBox(&$0, MBox(x: (W - w) / 2 / W, y: (H - h) / 2 / H, w: w / W, h: h / H)) }
    }

    // MARK: связанные клипы

    @Published var linkingFrom: UUID?
    @Published var matchPicking = false          // режим «Подобрать цвет»: ждём щелчка по клипу-образцу
    var matchTargets: [UUID] = []

    // MARK: выбор нескольких клипов (⇧-щелчок)

    /// Остальные выбранные клипы; главный — selection
    @Published var extra: Set<UUID> = [] {
        didSet { if soloMode && oldValue != extra { refreshView() } }
    }

    var selectedIDs: [UUID] {
        guard let s = selection else { return [] }
        return [s] + project.clips.map { $0.id }.filter { extra.contains($0) }
    }
    var selectedClips: [MClip] { selectedIDs.compactMap { clip($0) } }
    func isSelected(_ id: UUID) -> Bool { selection == id || extra.contains(id) }

    func toggleSelect(_ id: UUID) {
        guard let s = selection else { selection = id; return }
        if id == s {
            if let n = extra.first { extra.remove(n); selection = n } else { selection = nil }
        } else if extra.contains(id) {
            extra.remove(id)
        } else {
            extra.insert(id)
        }
    }

    /// Обычный щелчок или начало перетаскивания: если клип уже в выборе — выбор не трогаем
    func touch(_ id: UUID) {
        if !isSelected(id) { extra.removeAll(); selection = id }
    }

    /// Выбранные клипы вместе со всеми, с кем они связаны
    func expandedSelection() -> [MClip] {
        var seen = Set<UUID>()
        var out: [MClip] = []
        for id in selectedIDs { for g in group(of: id) where !seen.contains(g.id) { seen.insert(g.id); out.append(g) } }
        return out
    }

    /// Правка всех выбранных клипов разом
    func editSelected(_ f: (inout MClip) -> Void) {
        var ids = Set(selectedIDs)
        guard !ids.isEmpty else { return }
        let open = ids.filter { id in clip(id).map { !isLocked($0) } ?? false }
        if open.count < ids.count { warnLocked() }
        ids = open
        guard !ids.isEmpty else { return }
        softCheckpoint()
        lastCheckpoint = Date()
        var cl = project.clips
        for i in cl.indices where ids.contains(cl[i].id) { f(&cl[i]) }
        project.clips = cl
    }

    /// Скорость выбранных клипов. Длительность меняется, поэтому при включённом «прилипании» всё, что правее на той же дорожке, сдвигается
    /// вместе (если скорость меняется у нескольких клипов, сдвиги складываются): расстановка клипов сохраняется, клипы не налезают друг на друга
    func setSpeed(_ v: Double) {
        var ids = Set(selectedIDs)
        guard !ids.isEmpty else { return }
        let open = ids.filter { id in clip(id).map { !isLocked($0) } ?? false }
        if open.count < ids.count { warnLocked() }
        ids = open
        guard !ids.isEmpty else { return }
        softCheckpoint()
        lastCheckpoint = Date()
        var cl = project.clips
        var old: [UUID: MClip] = [:]
        for c in cl { old[c.id] = c }
        var tracks = Set<Int>()
        for i in cl.indices where ids.contains(cl[i].id) {
            if abs(cl[i].speed - v) > 0.0001 { tracks.insert(cl[i].track) }
            cl[i].speed = v
        }
        if snap {
            // всё считается по прежним положениям (old), потом двигается: тянутся только клипы, стоявшие встык или внахлёст (переход)
            // с изменившимся клипом, цепочкой до первого разрыва; после разрыва клипы остаются на месте
            let eps = 0.04
            var moved: [UUID: Double] = [:]
            for tr in tracks {
                let idx = cl.indices.filter { cl[$0].track == tr }.sorted { (old[cl[$0].id]?.start ?? 0) < (old[cl[$1].id]?.start ?? 0) }
                var acc = 0.0
                var prevEnd = -Double.infinity
                for i in idx {
                    guard let o = old[cl[i].id] else { continue }
                    if o.start > prevEnd + eps { acc = 0 }          // разрыв: цепочка закончилась
                    if abs(acc) > 0.0001 { cl[i].start = max(0, o.start + acc); moved[o.id] = cl[i].start - o.start }
                    acc += cl[i].duration - o.duration
                    prevEnd = max(prevEnd, o.start + o.duration)
                }
            }
            // связанный звук (или картинка) стоит рядом с сдвинувшимся клипом на другой дорожке: едет с ним
            for (id, d) in moved {
                guard let l = old[id]?.linkID else { continue }
                for j in cl.indices where cl[j].linkID == l && cl[j].id != id && !tracks.contains(cl[j].track) && moved[cl[j].id] == nil {
                    cl[j].start = max(0, (old[cl[j].id]?.start ?? cl[j].start) + d)
                }
            }
        }
        project.clips = cl
    }

    /// Кто едет вместе с клипом при переносе: связанные и остальные выбранные
    func companions(of id: UUID) -> [MClip] {
        var ids = Set(group(of: id).map { $0.id })
        if isSelected(id) { for c in expandedSelection() { ids.insert(c.id) } }
        ids.remove(id)
        return project.clips.filter { ids.contains($0.id) }
    }

    /// Разворот выбранных клипов; оторванный звук — отдельный клип, его разворот видео не затрагивает
    func setReversed(_ on: Bool) {
        if selLocked() { return }
        let ids = Set(selectedIDs)
        checkpoint()
        for i in project.clips.indices where ids.contains(project.clips[i].id) && (project.clips[i].kind == .video || project.clips[i].kind == .audio) {
            project.clips[i].reversed = on ? true : nil
        }
    }

    /// Клип по номеру — через словарь «номер → место в списке» (раньше перебор всех клипов на каждом обращении: стол, свойства, перетаскивание)
    func clip(_ id: UUID) -> MClip? {
        if clipIndex == nil {
            var d: [UUID: Int] = [:]
            d.reserveCapacity(project.clips.count)
            for (i, c) in project.clips.enumerated() { d[c.id] = i }
            clipIndex = d
        }
        guard let i = clipIndex?[id], i < project.clips.count, project.clips[i].id == id else { return nil }
        return project.clips[i]
    }
    /// Словарь для clip(_:) и длина монтажа: считаются один раз на правку проекта (сбрасываются в project.didSet)
    private var clipIndex: [UUID: Int]?
    private var totalCache: Double?

    /// Кому достаётся цветокоррекция: выбранный корректирующий слой, иначе клип под указателем — из нескольких верхний, тот, что виден на экране;
    /// если под указателем пусто — выбранный видео/фото клип
    var gradeTarget: MClip? {
        if let s = selected, s.kind == .title, s.adj == true, s.hide == nil { return s }
        let t = playhead
        let under = project.clips.filter { ($0.kind == .video || $0.kind == .image) && $0.start <= t + 0.001 && $0.end > t + 0.001 }
        if let top = under.max(by: { $0.track < $1.track }) { return top }
        if let s = selected, s.kind == .video || s.kind == .image { return s }
        return nil
    }

    /// Правка одного клипа (с учётом замка дорожки)
    func editClip(_ id: UUID, _ f: (inout MClip) -> Void) {
        guard let c = clip(id) else { return }
        if isLocked(c) { warnLocked(); return }
        softCheckpoint()
        lastCheckpoint = Date()
        var cl = project.clips
        if let i = cl.firstIndex(where: { $0.id == id }) { f(&cl[i]) }
        project.clips = cl
    }

    /// Клип вместе со всеми, с кем он связан
    func group(of id: UUID) -> [MClip] {
        guard let c = clip(id) else { return [] }
        guard let l = c.linkID else { return [c] }
        return project.clips.filter { $0.linkID == l }
    }

    /// Связанные с выбранным клипом (без него самого)
    func partners(ofSelected c: MClip) -> Bool {
        guard let s = selection, s != c.id, let l = c.linkID else { return false }
        return clip(s)?.linkID == l
    }

    func linkedNames(_ id: UUID) -> [String] {
        group(of: id).filter { $0.id != id }.map { MTracks.name($0.track) + " · " + ($0.kind == .title ? T("Титр") : $0.name) }
    }

    /// Связывает два клипа (и всё, что уже связано с каждым из них)
    func link(_ a: UUID, _ b: UUID) {
        guard let ca = clip(a), let cb = clip(b), a != b else { return }
        checkpoint()
        let l = ca.linkID ?? cb.linkID ?? UUID()
        let la = ca.linkID, lb = cb.linkID
        for i in project.clips.indices {
            let x = project.clips[i]
            if x.id == a || x.id == b || (la != nil && x.linkID == la) || (lb != nil && x.linkID == lb) { project.clips[i].linkID = l }
        }
    }

    /// Связывает все выбранные клипы между собой
    func linkSelected() {
        let ids = selectedIDs
        guard ids.count > 1 else { return }
        checkpoint()
        // все выбранные клипы получают одну общую связь (вместе с теми, с кем они уже были связаны)
        let old = Set(project.clips.filter { ids.contains($0.id) }.compactMap { $0.linkID })
        let l = old.first ?? UUID()
        for i in project.clips.indices {
            let x = project.clips[i]
            if ids.contains(x.id) || (x.linkID != nil && old.contains(x.linkID!)) { project.clips[i].linkID = l }
        }
    }

    /// Отвязывает выбранный клип: связь с теми, с кем он был связан, забывается совсем (вся эта связка распадается),
    /// иначе при новой связи клип снова потянул бы за собой прежних
    func unlinkSelected() {
        guard let s = selection, let c = clip(s), let l = c.linkID else { return }
        checkpoint()
        for i in project.clips.indices where project.clips[i].linkID == l { project.clips[i].linkID = nil }
    }

    var canDetachAudio: Bool {
        guard let c = selected else { return false }
        return c.kind == .video && c.hasAudio && !c.muted
    }

    /// Звук видеоклипа переносится на свободную звуковую дорожку точно на то же время и связывается с видео
    func detachAudio() {
        if selLocked() { return }
        guard let s = selection, let i = project.clips.firstIndex(where: { $0.id == s }), canDetachAudio else { return }
        let c = project.clips[i]
        guard let tr = MTracks.audioTracks.first(where: { overlapping($0, c.start, c.end, excluding: c.id).isEmpty }) else {
            message = T("На этом месте нет свободной звуковой дорожки")
            return
        }
        checkpoint()
        var a = c
        a.id = UUID()
        a.kind = .audio
        a.track = tr
        a.transition = .none
        a.crop = nil; a.box = nil; a.posX = nil; a.posY = nil; a.scale = 1
        a.muted = false
        a.hasAudio = true
        let l = c.linkID ?? UUID()
        a.linkID = l
        project.clips[i].muted = true
        project.clips[i].linkID = l
        project.clips.append(a)
    }

    /// Выбран клип, у которого звук оторван и лежит отдельно
    var canReattachAudio: Bool {
        guard let s = selection, let c = clip(s) else { return false }
        let v = c.kind == .audio ? group(of: s).first(where: { $0.kind == .video && $0.muted && $0.path == c.path }) : (c.kind == .video && c.muted ? c : nil)
        guard let vv = v else { return false }
        return group(of: vv.id).contains { $0.kind == .audio && $0.path == vv.path }
    }

    /// Возвращает оторванный звук обратно в видео
    func reattachAudio() {
        if selLocked() { return }
        guard canReattachAudio, let s = selection, let c = clip(s) else { return }
        let vid = c.kind == .audio ? group(of: s).first(where: { $0.kind == .video && $0.muted && $0.path == c.path })! : c
        checkpoint()
        let audios = group(of: vid.id).filter { $0.kind == .audio && $0.path == vid.path }.map { $0.id }
        project.clips.removeAll { audios.contains($0.id) }
        if let i = project.clips.firstIndex(where: { $0.id == vid.id }) {
            project.clips[i].muted = false
            let l = project.clips[i].linkID
            if let l = l, project.clips.filter({ $0.linkID == l }).count == 1 { project.clips[i].linkID = nil }
        }
        selection = vid.id
    }

    // MARK: потерянные файлы

    /// Пути исходников, которых больше нет на диске
    @Published var missingPaths: Set<String> = []
    /// Почему файлы не найдены (нет доступа к папке, файл в iCloud не скачан, диск отключён…)
    @Published var missingNote = ""
    @Published var missingAccess = false

    private func diagnoseMissing(_ paths: Set<String>) -> (String, Bool) {
        let fm = FileManager.default
        var reasons: [String] = []
        var access = false
        func add(_ r: String) { if !reasons.contains(r) { reasons.append(r) } }
        for p in paths {
            let dir = (p as NSString).deletingLastPathComponent
            let name = (p as NSString).lastPathComponent
            if fm.fileExists(atPath: dir), (try? fm.contentsOfDirectory(atPath: dir)) == nil {
                add(Tf("У «Пуска» нет доступа к папке «%@» — файлы там могут лежать. Разрешите доступ: Системные настройки → Конфиденциальность и безопасность → Файлы и папки (или Полный доступ к диску).", (dir as NSString).lastPathComponent))
                access = true
            } else if fm.fileExists(atPath: dir + "/." + name + ".icloud") {
                add(T("Файл в iCloud и не скачан на этот Мак — скачайте его в Finder."))
            } else if !fm.fileExists(atPath: dir) {
                add(Tf("Папки «%@» нет: возможно, отключён диск или папку переименовали.", (dir as NSString).lastPathComponent))
            } else {
                add(T("В папке нет файла с таким именем — его удалили или переименовали."))
            }
        }
        let shown = paths.sorted().prefix(2).map { $0 }.joined(separator: "\n")
        return ((reasons.prefix(2) + [T("Ищу по пути") + ":\n" + shown]).joined(separator: " "), access)
    }

    /// Другие написания того же пути (юникод-нормализация, неразрывные пробелы)
    private func pathVariants(_ p: String) -> [String] {
        let nb = p.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        return [p.precomposedStringWithCanonicalMapping, p.decomposedStringWithCanonicalMapping,
                nb, nb.precomposedStringWithCanonicalMapping, nb.decomposedStringWithCanonicalMapping]
    }

    /// Имя для сравнения: без различий в юникод-нормализации, регистре и видах пробелов (macOS в именах записей экрана ставит перед
    /// «AM/PM» узкий неразрывный пробел, а при копировании пути он легко превращается в обычный)
    private func looseName(_ n: String) -> String {
        let spaces = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{00A0}\u{202F}\u{2009}\u{200A}\u{2007}\u{3000}"))
        let parts = n.precomposedStringWithCanonicalMapping.lowercased().components(separatedBy: spaces).filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    }

    /// Ищет в той же папке файл, имя которого отличается только такими мелочами
    private func looseMatch(_ path: String) -> String? {
        let dir = (path as NSString).deletingLastPathComponent
        let want = looseName((path as NSString).lastPathComponent)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        let hits = names.filter { looseName($0) == want }
        return hits.count == 1 ? (dir as NSString).appendingPathComponent(hits[0]) : nil
    }

    func refreshMissing() {
        let fm = FileManager.default
        var fixes: [String: String] = [:]
        var miss = Set<String>()
        var newBookmarks: [String: Data] = [:]
        let marks = Dictionary(project.media.map { ($0.path, $0.bookmark) }, uniquingKeysWith: { a, _ in a })
        for p in Set(project.media.map { $0.path } + project.clips.filter { !$0.path.isEmpty }.map { $0.path }) {
            if fm.fileExists(atPath: p) {
                // файл на месте — запоминаем, как его найти, если потом переместят или переименуют
                if let known = marks[p], known == nil, let d = try? URL(fileURLWithPath: p).bookmarkData() { newBookmarks[p] = d }
                continue
            }
            if let alt = pathVariants(p).first(where: { $0 != p && fm.fileExists(atPath: $0) }) { fixes[p] = alt; continue }
            if let alt = looseMatch(p) { fixes[p] = alt; continue }
            // файл переместили или переименовали — находим по закладке файловой системы
            if let known = marks[p], let data = known {
                var stale = false
                if let u = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
                   fm.fileExists(atPath: u.path) {
                    fixes[p] = u.path
                    if let d = try? u.bookmarkData() { newBookmarks[u.path] = d }
                    continue
                }
            }
            miss.insert(p)
        }
        if !fixes.isEmpty || !newBookmarks.isEmpty {
            for i in project.media.indices {
                let old = project.media[i].path
                if let n = fixes[old] {
                    if project.media[i].name == (old as NSString).lastPathComponent { project.media[i].name = (n as NSString).lastPathComponent }
                    project.media[i].path = n
                }
                if let d = newBookmarks[project.media[i].path] { project.media[i].bookmark = d }
            }
            for i in project.clips.indices { if let n = fixes[project.clips[i].path] { project.clips[i].path = n } }
            if !fixes.isEmpty { rethumb(Set(fixes.values)) }
        }
        let back = missingPaths.subtracting(miss)
        if miss != missingPaths {
            missingPaths = miss
            let d = diagnoseMissing(miss)
            missingNote = d.0; missingAccess = d.1
        }
        for p in back { MontageThumbs.shared.retry(p) }      // файл вернулся — миниатюры считаем заново
    }

    /// Файлы нашлись на новом месте (папку перенесли, файл переименовали): значки библиотеки, кадры и волна на столе считаются заново по новым путям
    func rethumb(_ paths: Set<String>) {
        let th = MontageThumbs.shared
        for n in paths { th.retry(n) }
        for x in project.media where paths.contains(x.path) {
            if x.hasVideo || x.isImage { th.ensureQuickPoster(x.path) }
            th.ensureMedia(x)
        }
        for c in project.clips where paths.contains(c.path) { th.ensure(c) }
    }

    /// Подставляет новый путь вместо потерянного — и в библиотеке, и во всех клипах
    func relink(_ old: String, to new: URL) {
        checkpoint()
        for i in project.media.indices where project.media[i].path == old {
            project.media[i].path = new.path
            project.media[i].name = new.lastPathComponent
            project.media[i].probed = false
            project.media[i].aspect = nil
        }
        for i in project.clips.indices where project.clips[i].path == old {
            project.clips[i].path = new.path
            project.clips[i].name = new.lastPathComponent
        }
        refreshMissing()
        rethumb([new.path])
        probeMissing()
        requestFrame(delay: 0)
    }

    /// Ищет потерянные файлы по имени в выбранной папке (со вложенными) и подключает найденные
    func relinkSearch(in folder: URL) {
        let wanted = missingPaths
        guard !wanted.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var byName: [String: URL] = [:]
            let names = Set(wanted.map { ($0 as NSString).lastPathComponent })
            if let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                for case let u as URL in en where names.contains(u.lastPathComponent) {
                    if byName[u.lastPathComponent] == nil { byName[u.lastPathComponent] = u }
                    if byName.count == names.count { break }
                }
            }
            DispatchQueue.main.async {
                var n = 0
                for old in wanted {
                    if let u = byName[(old as NSString).lastPathComponent] { self.relink(old, to: u); n += 1 }
                }
                self.message = T("Подключено файлов") + ": \(n) / \(wanted.count)"
            }
        }
    }

    /// Диалог выбора одного файла вместо потерянного
    func relinkAsk(_ old: String) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.message = T("Где теперь лежит файл") + " " + (old as NSString).lastPathComponent + "?"
        if p.runModal() == .OK, let u = p.url { relink(old, to: u) }
    }

    func relinkAskFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.message = T("Укажите папку, в которой искать потерянные файлы (с вложенными)")
        if p.runModal() == .OK, let u = p.url { relinkSearch(in: u) }
    }

    // MARK: папки библиотеки

    @Published var openFolders: Set<UUID> = []

    // MARK: закладки и заметки к файлам

    @Published var notesMedia: UUID?        // файл, для которого открыто окно заметок
    @Published var propsMedia: UUID?        // файл, для которого открыто окно свойств
    @Published var sourceSeek: Double?      // просьба перемотать показанный исходник
    var sourceTime: Double = 0              // где сейчас показанный исходник

    func media(path: String) -> MMedia? { project.media.first(where: { $0.path == path }) }

    func setNote(_ id: UUID, _ text: String) {
        guard let i = project.media.firstIndex(where: { $0.id == id }) else { return }
        project.media[i].note = text.isEmpty ? nil : text
    }

    @discardableResult
    func addMark(_ id: UUID, time: Double, text: String) -> UUID? {
        guard let i = project.media.firstIndex(where: { $0.id == id }) else { return nil }
        checkpoint()
        let mk = MMark(time: max(0, time), text: text)
        var arr = project.media[i].marks ?? []
        arr.append(mk)
        arr.sort { $0.time < $1.time }
        project.media[i].marks = arr
        return mk.id
    }

    func updateMark(_ media: UUID, _ mark: UUID, time: Double? = nil, text: String? = nil, color: Int? = nil) {
        guard let i = project.media.firstIndex(where: { $0.id == media }),
              var arr = project.media[i].marks, let j = arr.firstIndex(where: { $0.id == mark }) else { return }
        if let c = color { checkpoint(); arr[j].color = c }
        if let t = time { arr[j].time = max(0, t) }
        if let s = text { arr[j].text = s }
        project.media[i].marks = arr
    }

    func deleteMark(_ media: UUID, _ mark: UUID) {
        guard let i = project.media.firstIndex(where: { $0.id == media }) else { return }
        checkpoint()
        let arr = (project.media[i].marks ?? []).filter { $0.id != mark }
        project.media[i].marks = arr.isEmpty ? nil : arr
    }

    /// Закладки на линии времени монтажа (на столе, а не в файле)
    func addTimelineMark(at time: Double, text: String, color: Int? = nil) {
        checkpoint()
        var arr = project.bookmarks ?? []
        arr.append(MMark(time: max(0, time), text: text, color: color ?? MMarkPalette.base))
        arr.sort { $0.time < $1.time }
        project.bookmarks = arr
    }

    func renameTimelineMark(_ id: UUID, _ text: String) {
        guard var arr = project.bookmarks, let i = arr.firstIndex(where: { $0.id == id }) else { return }
        checkpoint()
        arr[i].text = text
        project.bookmarks = arr
    }

    /// Правка закладки из списка: текст и время без отдельной точки отмены на каждую букву, цвет — с ней
    func updateTimelineMark(_ id: UUID, time: Double? = nil, text: String? = nil, color: Int? = nil) {
        guard var arr = project.bookmarks, let i = arr.firstIndex(where: { $0.id == id }) else { return }
        if color != nil { checkpoint() }
        if let t = time { arr[i].time = max(0, t) }
        if let s = text { arr[i].text = s }
        if let c = color { arr[i].color = c }
        arr.sort { $0.time < $1.time }
        project.bookmarks = arr
    }

    var timelineLabelsOn: Bool { project.bookmarkLabels != false }
    func setTimelineLabels(_ on: Bool) { project.bookmarkLabels = on ? nil : false }

    /// Перенос маркера к предыдущей или следующей закладке на линии времени
    func jumpTimelineMark(forward: Bool) {
        let arr = (project.bookmarks ?? []).map { $0.time }.sorted()
        if forward { if let t = arr.first(where: { $0 > playhead + 0.01 }) { playhead = t } }
        else if let t = arr.last(where: { $0 < playhead - 0.01 }) { playhead = t }
    }

    /// Убирает все закладки: линии времени (media == nil) или одного файла, после вопроса
    func confirmClearMarks(media id: UUID?) {
        let n: Int
        if let id = id { n = project.media.first(where: { $0.id == id })?.marks?.count ?? 0 } else { n = project.bookmarks?.count ?? 0 }
        guard n > 0 else { return }
        let a = NSAlert()
        a.messageText = String(format: T("Удалить все закладки: %d?"), n)
        a.informativeText = id == nil ? T("Закладки на линии времени будут убраны. Это можно отменить.") : T("Закладки этого файла будут убраны. Это можно отменить.")
        a.addButton(withTitle: T("Удалить"))
        a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        checkpoint()
        if let id = id, let i = project.media.firstIndex(where: { $0.id == id }) { project.media[i].marks = nil }
        else if id == nil { project.bookmarks = nil }
    }

    func deleteTimelineMark(_ id: UUID) {
        checkpoint()
        let arr = (project.bookmarks ?? []).filter { $0.id != id }
        project.bookmarks = arr.isEmpty ? nil : arr
    }

    /// Показывает исходник и перематывает его на закладку
    func goToMark(_ x: MMedia, _ time: Double) {
        if sourcePath != x.path { showSource(x) }
        sourceSeek = time
    }

    var folders: [MFolder] { project.folders ?? [] }

    @discardableResult
    func addFolder(named name: String) -> UUID {
        checkpoint()
        let f = MFolder(name: name)
        var all = project.folders ?? []
        all.append(f)
        project.folders = all
        openFolders.insert(f.id)
        return f.id
    }

    func renameFolder(_ id: UUID, to name: String) {
        guard var all = project.folders, let i = all.firstIndex(where: { $0.id == id }) else { return }
        checkpoint()
        all[i].name = name
        project.folders = all
    }

    /// Файлы удалённой папки возвращаются в корень библиотеки
    func deleteFolder(_ id: UUID) {
        checkpoint()
        for i in project.media.indices where project.media[i].folder == id { project.media[i].folder = nil }
        project.folders = (project.folders ?? []).filter { $0.id != id }
        if project.folders?.isEmpty == true { project.folders = nil }
    }

    func moveMedia(_ id: UUID, to folder: UUID?) {
        guard let i = project.media.firstIndex(where: { $0.id == id }), project.media[i].folder != folder else { return }
        checkpoint()
        project.media[i].folder = folder
        if let f = folder { openFolders.insert(f) }
    }

    /// Щелчок по файлу в библиотеке: с ⇧ или ⌘ файл добавляется в выбор или убирается из него, без них — выбран только он
    func mediaClick(_ x: MMedia, additive: Bool) {
        selection = nil                 // выбор на столе снимается: Delete после щелчка в библиотеке — про библиотеку
        libraryFocus = true
        guard additive else { mediaMulti.removeAll(); showSource(x); return }
        if mediaMulti.isEmpty, let cur = mediaSel { mediaMulti.insert(cur) }
        if mediaMulti.contains(x.id) { mediaMulti.remove(x.id) } else { mediaMulti.insert(x.id) }
        if let any = mediaMulti.first, mediaMulti.count == 1 { mediaMulti.removeAll(); if let y = project.media.first(where: { $0.id == any }) { showSource(y) } }
    }

    /// Выделение рамкой в библиотеке: пока тянут — список выбранных
    func mediaBand(_ ids: Set<UUID>) {
        guard ids != mediaMulti || mediaSel != nil || selection != nil || !libraryFocus else { return }
        selection = nil
        closeSource()
        libraryFocus = true
        mediaMulti = ids
    }

    /// Рамку отпустили: один файл — выбран как обычным щелчком
    func mediaBandEnd() {
        guard mediaMulti.count == 1, let y = project.media.first(where: { mediaMulti.contains($0.id) }) else { return }
        mediaMulti.removeAll()
        showSource(y)
    }

    /// Убрать из библиотеки сразу несколько файлов; те, что лежат на дорожках, остаются
    func removeMedia(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let used = Set(project.clips.map { $0.path })
        let doomed = project.media.filter { ids.contains($0.id) && !used.contains($0.path) }
        let kept = ids.count - doomed.count
        if !doomed.isEmpty {
            checkpoint()
            let gone = Set(doomed.map { $0.id })
            project.media.removeAll { gone.contains($0.id) }
            if let s = mediaSel, gone.contains(s) { closeSource() }
        }
        mediaMulti.removeAll()
        if kept > 0 { message = String(format: T("Файлов оставлено, потому что они на дорожках: %d"), kept) }
    }

    func removeMedia(_ id: UUID) {
        guard let m = project.media.first(where: { $0.id == id }) else { return }
        if project.clips.contains(where: { $0.path == m.path }) {
            message = T("Файл используется на дорожках — сначала уберите его клипы")
            return
        }
        checkpoint()
        project.media.removeAll { $0.id == id }
        if mediaSel == id { closeSource() }
    }

    // MARK: клипы

    func freeTrack(_ video: Bool, at t: Double, length: Double) -> Int {
        let range = video ? MTracks.videoTracks : MTracks.audioTracks
        for tr in range where !trackLocked(tr) && !project.clips.contains(where: { $0.track == tr && $0.start < t + length - 0.01 && $0.end > t + 0.01 }) { return tr }
        return range[0]
    }

    /// Кладёт файл на дорожку (если дорожка не указана — на первую свободную)
    // MARK: размер кадра по клипу

    static let sizeFromFirstKey = "montageSizeFromFirst"
    /// Настройка: кадр проекта берёт размер и пропорции первого видео или картинки, положенных на пустой стол
    static var sizeFromFirst: Bool { UserDefaults.standard.object(forKey: sizeFromFirstKey) as? Bool ?? true }      // по умолчанию включено
    private var pendingSizePath: String? { get { _pendingSize } set { _pendingSize = newValue } }

    /// Ставит кадр проекта по размеру файла (чётные стороны, от 64 до 8192); false — размер файла ещё не известен
    @discardableResult
    func setFrameSize(from path: String) -> Bool {
        guard let x = project.media.first(where: { $0.path == path }), let w = x.pw, let h = x.ph, w > 0, h > 0 else { return false }
        let nw = min(8192, max(64, w / 2 * 2)), nh = min(8192, max(64, h / 2 * 2))
        if nw != project.width || nh != project.height { project.width = nw; project.height = nh }
        return true
    }

    /// Кадр по выбранному клипу (видео или картинке)
    func frameSizeFromSelected() {
        guard let c = selected, c.kind == .video || c.kind == .image else { return }
        checkpoint()
        if !setFrameSize(from: c.path) { dropCheckpoint(); message = T("Размер кадра этого файла ещё не известен — попробуйте через пару секунд") }
    }

    var canFrameSizeFromSelected: Bool {
        guard let c = selected, c.kind == .video || c.kind == .image else { return false }
        return project.media.first(where: { $0.path == c.path })?.pw != nil
    }

    fileprivate func applyPendingSize(_ path: String) {
        guard pendingSizePath == path else { return }
        pendingSizePath = nil
        setFrameSize(from: path)
    }

    /// Двойной щелчок в библиотеке: файл всегда в конец первой дорожки (видео и картинки — V1, звук — A1)
    /// Единое правило вставки по указателю на одну дорожку (меню библиотеки «по месту указателя» и др.): клипы не режутся.
    /// at — куда встаёт вставляемое, from — с какого места всё правее раздвигается (у перехода — начало правого клипа, левее at).
    /// Указатель в зоне разреза (четверть длины соседних клипов, не уже ~24 точек экрана) — в разрез; в свободном месте — на указатель;
    /// внутри клипа вне зоны разреза — nil (вставить нельзя)
    func insertSpot(track tr: Int, near t0: Double) -> (at: Double, from: Double)? {
        let tol = 24 / max(1, pps)
        let onTrack = project.clips.filter { $0.track == tr }
        for r in onTrack {
            // слева от r — всё, что кончается раньше него; промежуток между ними и r считается разрезом
            let lefts = onTrack.filter { $0.id != r.id && $0.start < r.start - 0.001 && $0.end < r.end - 0.001 }
            let leftClip = lefts.max(by: { $0.end < $1.end })
            let le = leftClip?.end ?? 0
            if lefts.isEmpty && onTrack.contains(where: { $0.id != r.id && $0.start < r.start }) { continue }
            let zl = max(tol, 0.25 * (leftClip?.duration ?? 0))
            let zr = max(tol, 0.25 * r.duration)
            if t0 >= min(r.start, le) - zl && t0 <= max(r.start, le) + zr {
                if le > r.start { return (le, r.start) }                      // стык с переходом: после левого клипа, правый клип отъезжает
                let at = min(max(t0, le), r.start)
                return (at, at)
            }
        }
        // указатель внутри клипа: ближе к концу — после него (всё правее раздвигается, с учётом перехода), ближе к началу — перед ним
        if let h = onTrack.first(where: { $0.start < t0 - 0.001 && $0.end > t0 + 0.001 }) {
            if t0 - h.start >= h.end - t0 {
                let nx = onTrack.filter { $0.id != h.id && $0.start > h.start + 0.001 }.min(by: { $0.start < $1.start })
                if let n = nx, n.start < h.end - 0.001 { return (h.end, n.start) }
                return (h.end, h.end)
            }
            if let l = onTrack.filter({ $0.id != h.id && $0.start < h.start - 0.001 && $0.end > h.start + 0.001 }).max(by: { $0.end < $1.end }) { return (l.end, h.start) }
            return (h.start, h.start)
        }
        return (t0, t0)
    }

    /// Пункт меню библиотеки «по месту указателя»: на выбранную дорожку (если не выбрана — на первую своего вида), на маркер;
    /// в промежуток или в разрез (правое раздвигается до конца вставленного); внутри клипа — предупреждение
    func addAtMarker(_ m: MMedia) {
        let mine = (m.isImage || m.hasVideo) ? 0 : MTracks.audioTracks[0]
        let tr = litTrack ?? mine     // выбранная дорожка: подсвеченная щелчком по ней или дорожка выбранного клипа
        if trackLocked(tr) { warnLocked(); return }
        guard let sp = insertSpot(track: tr, near: max(0, playhead)) else {
            message = T("Здесь клип: поставьте маркер в промежуток или на стык")
            return
        }
        add(m, track: tr, at: sp.at, exact: true)
    }

    /// Выбранные файлы библиотеки в порядке библиотеки (папки по очереди, потом остальные)
    func libraryOrdered(_ ids: Set<UUID>) -> [MMedia] {
        var out: [MMedia] = []
        for f in folders { out += project.media.filter { $0.folder == f.id && ids.contains($0.id) } }
        out += project.media.filter { x in ids.contains(x.id) && (x.folder == nil || !folders.contains(where: { $0.id == x.folder })) }
        return out
    }

    /// Несколько файлов библиотеки брошены на стол: первый встаёт, куда бросили, остальные — друг за другом следом, в порядке библиотеки.
    /// Видео и картинки идут на дорожку, куда бросили; звуковые файлы — каждые на свою звуковую дорожку (брошено на звуковую — на неё,
    /// на видеодорожку — на первую звуковую), тоже цепочкой. Отмена — одним шагом
    func addSequence(_ ids: Set<UUID>, track: Int, at t: Double) {
        let list = libraryOrdered(ids)
        guard !list.isEmpty else { return }
        let base = undoStack.count
        var next: [Int: Double] = [:]
        for x in list {
            var tr = track
            if !x.isImage && !x.hasVideo && MTracks.isVideo(track) { tr = MTracks.audioTracks[0] }
            if let s = next[tr] { add(x, track: tr, at: s, exact: true) } else { add(x, track: tr, at: t) }
            if let id = selection, let c = project.clips.first(where: { $0.id == id }), c.path == x.path { next[tr] = c.end }
        }
        if undoStack.count > base + 1 { undoStack.removeSubrange((base + 1)...) }
    }

    func addAtEnd(_ m: MMedia, track: Int? = nil) {
        let tr = track ?? ((m.isImage || m.hasVideo) ? 0 : MTracks.audioTracks[0])
        let end = project.clips.filter { $0.track == tr }.map { $0.end }.max() ?? 0
        add(m, track: tr, at: end)
    }

    func add(_ m: MMedia, track: Int?, at time: Double?, exact: Bool = false, pushFrom: Double? = nil) {
        if let tr = track, trackLocked(tr) { warnLocked(); return }
        // первое видео или картинка на пустом столе задаёт кадр проекта (если включено в настройках)
        if Self.sizeFromFirst, m.hasVideo || m.isImage, !project.clips.contains(where: { $0.kind == .video || $0.kind == .image }) {
            if !setFrameSize(from: m.path) { pendingSizePath = m.path }
        }
        let t0 = max(0, time ?? playhead)
        let audioOnlyFile = !m.hasVideo
        var c = MClip(kind: .video, track: 0)
        c.path = m.path; c.name = m.name; c.hdr = m.hdr; c.hdrPQ = m.hdrPQ
        c.start = t0
        if m.isImage {
            c.kind = .image
            c.inPoint = 0; c.outPoint = 5
            c.track = track.map { MTracks.isVideo($0) ? $0 : -1 } ?? freeTrack(true, at: t0, length: 5)
        } else if audioOnlyFile {
            c.kind = .audio
            c.srcDuration = m.duration
            c.outPoint = max(0.1, m.duration)
            c.hasAudio = true
            c.track = track.map { !MTracks.isVideo($0) ? $0 : -1 } ?? freeTrack(false, at: t0, length: c.outPoint)
        } else {
            c.srcDuration = m.duration
            c.outPoint = max(0.1, m.duration)
            c.hasAudio = m.hasAudio
            if let tr = track, !MTracks.isVideo(tr) {
                // видеофайл на звуковую дорожку: берётся только звук
                guard m.hasAudio else { message = T("В этом файле нет звука"); return }
                c.kind = .audio
                c.track = tr
            } else {
                c.track = track ?? freeTrack(true, at: t0, length: c.outPoint)
            }
        }
        if c.track < 0 { message = T("Сюда этот файл не положить"); return }
        if m.duration <= 0 && !m.isImage { message = T("Длительность файла ещё не определена"); return }
        let savedProject = project, savedUndo = undoStack, savedRedo = redoStack, savedLast = lastCheckpoint
        checkpoint()
        // файл перетащили на конкретное место дорожки — остальное раздвигается, а не мешает
        if time != nil && track != nil {
            // попали в середину занятого клипа — файл не режет его, а встаёт к ближайшему краю (клип или следующие сдвигаются)
            if !exact, let hit = project.clips.first(where: { $0.track == c.track && $0.start < c.start - 0.001 && $0.end > c.start + 0.001 }) {
                c.start = (c.start - hit.start) < (hit.end - c.start) ? hit.start : hit.end
            }
            // прилипание: файл притягивается к концу ближайшего клипа слева или к началу дорожки (фотографии, как и титры, встают точно, куда положили)
            if !exact && snap && !m.isImage {
                let left = project.clips.filter { $0.track == c.track && $0.start < c.start - 0.001 }.max(by: { $0.start < $1.start })
                c.start = left?.end ?? 0
            }
            // всё, во что файл упирается, раздвигается по общим законам (MontageRules); мешает замок — вставки нет, ничего не меняется
            let before = project
            project.clips.append(c)
            if !settleInserted([c.id], before: before) {
                project = savedProject; undoStack = savedUndo; redoStack = savedRedo; lastCheckpoint = savedLast
                warnPasteLocked()
                return
            }
            selection = c.id
            return
        }
        guard let s0 = settle(c.start, dur: c.duration, track: c.track, id: c.id) else { message = T("Сюда этот файл не положить"); return }
        c.start = s0
        project.clips.append(c)
        selection = c.id
    }

    func addTitle(at time: Double? = nil, adjustment: Bool = false) {
        let t0 = max(0, time ?? playhead)
        var c = MClip(kind: .title, track: MTracks.video - 1)
        c.name = adjustment ? T("Корректирующий слой") : T("Титр")
        c.text = adjustment ? T("Корректирующий слой") : T("Текст титра")
        c.start = t0
        c.outPoint = adjustment ? 5 : 4
        if adjustment { c.adj = true } else { c.fadeIn = 0.4; c.fadeOut = 0.4 }
        // титры — на самую верхнюю свободную дорожку видео; места нет — дорожка добавляется сама
        func topFree() -> Int? {
            MTracks.videoTracks.reversed().first(where: { tr in
                !project.clips.contains(where: { $0.track == tr && $0.start < t0 + 4 - 0.01 && $0.end > t0 + 0.01 })
            })
        }
        var found = topFree()
        var cp = false
        while found == nil, MTracks.video < MTracks.maxVideo {
            if !cp { checkpoint(); cp = true }
            insertVideoTrack()
            found = topFree()
        }
        guard let tr = found else { message = T("Дорожка занята — титр не добавлен"); return }
        c.track = tr
        if !cp { checkpoint() }
        project.clips.append(c)
        selection = c.id
    }

    /// Художественный титр из библиотеки: один клип или два связанных (заголовок и подзаголовок).
    /// track — дорожка, на которую бросили (если это видеодорожка), иначе берётся самая верхняя свободная
    func addTitleTemplate(_ tpl: MTitleTemplate, at time: Double? = nil, track: Int? = nil, text: String? = nil, sub: String? = nil) {
        let t0 = max(0, time ?? playhead)
        let made = tpl.makeClips(text: text, sub: sub, frame: CGSize(width: CGFloat(project.width), height: CGFloat(project.height)))
        placeTitleClips(made, t0: t0, track: track)
    }

    /// Подложка из «Моих титров»: подложка и связанный с ней текст
    func addUserPlate(_ item: MUserPlate, at time: Double? = nil, track: Int? = nil) {
        var made = item.clips
        for i in made.indices { made[i].id = UUID() }
        placeTitleClips(made, t0: max(0, time ?? playhead), track: track)
    }

    /// Сохраняет выделенную подложку (и связанные с ней тексты) в «Мои титры»
    func saveUserPlate(_ id: UUID, name: String) {
        guard let c = clip(id), c.plate != nil else { return }
        let texts = group(of: id).filter { $0.kind == .title && $0.plate == nil }.sorted { $0.track < $1.track }
        MyPlateStore.shared.add(name: name, clips: texts + [c])
        message = T("Титр сохранён в «Мои титры»")
    }

    /// Ставит готовые слои титра столбиком дорожек (подложка, если есть, — последним слоем)
    func placeTitleClips(_ made: [MClip], t0: Double, track: Int?) {
        guard !made.isEmpty else { return }
        let link: UUID? = made.count > 1 ? UUID() : nil
        // титр встаёт только на свободное место; если свободных дорожек не хватает, видео-дорожки добавляются сами (до предела)
        // Слои встают плотным столбиком дорожек: на брошенную дорожку — подложка (если есть), выше — текстовые слои, так что подложка
        // всегда под текстом и всё рядом с местом, куда бросили. Проверяется только время самого титра на этих дорожках.
        let hasPlate = made.last?.plate != nil
        let bottomUp: [Int] = hasPlate ? [made.count - 1] + Array(0..<(made.count - 1)) : Array(0..<made.count)
        func fits(_ s0: Int) -> Bool {
            for (k, i) in bottomUp.enumerated() {
                if trackLocked(s0 + k) { return false }
                let c = made[i]
                let cs = t0 + c.start, ce = cs + c.duration
                if project.clips.contains(where: { $0.track == s0 + k && $0.start < ce - 0.01 && $0.end > cs + 0.01 }) { return false }
            }
            return true
        }
        func place() -> [MClip]? {
            let top = MTracks.video, n = made.count
            guard top >= n else { return nil }
            var starts: [Int] = []
            if let tr = track, MTracks.isVideo(tr) {
                // бросили на дорожку: столбик растёт от неё вверх; не хватило места — сначала добавляются дорожки сверху
                if tr <= top - n { starts = Array(tr...(top - n)) }
                if !starts.contains(where: { fits($0) }), MTracks.video < MTracks.maxVideo { return nil }
            }
            if starts.isEmpty || !starts.contains(where: { fits($0) }) { starts += Array((0...(top - n)).reversed()).filter { !starts.contains($0) } }
            guard let s0 = starts.first(where: { fits($0) }) else { return nil }
            var out = made
            for i in out.indices {
                out[i].start = t0 + out[i].start
                out[i].linkID = link
                out[i].track = s0 + (bottomUp.firstIndex(of: i) ?? 0)
            }
            return out
        }
        var result = place()
        var cp = false
        while result == nil, MTracks.video < MTracks.maxVideo {
            if !cp { checkpoint(); cp = true }
            insertVideoTrack()
            result = place()
        }
        guard let placed = result else { message = T("Дорожка занята — титр не добавлен"); return }
        if !cp { checkpoint() }
        project.clips.append(contentsOf: placed)
        selection = placed[0].id
    }

    func split() {
        let t = (skimming ? scrubTime : nil) ?? playhead      // просмотр наведением включён и мышь над дорожками: режем по оранжевой линии, иначе по маркеру
        var ids: [UUID] = []
        if selection != nil {
            ids = expandedSelection().filter { $0.start + 0.05 < t && $0.end - 0.05 > t }.map { $0.id }
        }
        else if selection == nil { ids = project.clips.filter { $0.start + 0.05 < t && $0.end - 0.05 > t }.map { $0.id } }
        let openIDs = ids.filter { id in clip(id).map { !isLocked($0) } ?? false }
        if openIDs.count < ids.count { warnLocked() }
        ids = openIDs
        guard !ids.isEmpty else { return }
        checkpoint()
        var newLinks: [UUID: UUID] = [:]
        var rightOf: [UUID: UUID] = [:]            // левая половинка → правая
        let oldSel = selectedIDs
        for id in ids {
            guard let i = project.clips.firstIndex(where: { $0.id == id }) else { continue }
            var a = project.clips[i]
            var b = a
            b.id = UUID()
            if let l = a.linkID {                       // правые половинки связанных клипов тоже связаны между собой
                if newLinks[l] == nil { newLinks[l] = UUID() }
                b.linkID = newLinks[l]
            }
            let cut = (t - a.start) * a.speed
            if a.kind == .image || a.kind == .title {
                b.outPoint = a.outPoint - cut
                a.outPoint = cut
            } else if a.isRev {
                // развёрнутый клип: левая часть на столе — это конец отрезка в исходнике
                let src = a.outPoint - cut
                b.outPoint = src
                a.inPoint = src
            } else {
                let src = a.inPoint + cut
                b.inPoint = src
                a.outPoint = src
            }
            b.start = t
            b.fadeIn = 0; b.transition = .none
            a.fadeOut = 0
            if let k = splitKeys(project.clips[i], at: t - a.start) { a.keys = k.left; b.keys = k.right }
            project.clips[i] = a
            project.clips.append(b)
            rightOf[id] = b.id
        }
        // после разрезки выделены правые куски (разрезанные клипы), остальное выделение остаётся как было
        let newSel = (oldSel.isEmpty ? ids : oldSel).map { rightOf[$0] ?? $0 }
        if let first = newSel.first {
            selection = first
            extra = Set(newSel.dropFirst())
        }
    }

    /// Стоп-кадр: на маркере клип режется, кадр под маркером растягивается на secs секунд, остальное сдвигается вправо
    func insertFreeze(_ secs: Double) {
        if selLocked() { return }
        let t = playhead
        let pick = selected.flatMap { c -> MClip? in (c.kind == .video && c.freeze != true && c.start + 0.05 < t && c.end - 0.05 > t) ? c : nil }
            ?? project.clips.filter({ $0.kind == .video && $0.freeze != true && $0.start + 0.05 < t && $0.end - 0.05 > t }).max(by: { $0.track < $1.track })
        guard let c = pick else { message = T("Поставьте маркер внутрь видеоклипа"); return }
        let src = c.srcTime(at: t - c.start)
        var frozenKey: MKey?
        if !(c.keys ?? []).isEmpty { var k = boundaryKey(c, at: t - c.start); k.t = 0; frozenKey = k }     // положение и размер на этот момент
        selection = c.id; extra = []
        split()
        let tracks = Set(expandedSelection().map { $0.track })
        for i in project.clips.indices where tracks.contains(project.clips[i].track) && project.clips[i].start >= t - 0.001 { project.clips[i].start += secs }
        var f = c
        f.id = UUID(); f.linkID = nil; f.start = t; f.inPoint = 0; f.outPoint = secs; f.speed = 1; f.reversed = nil
        f.hasAudio = false; f.freeze = true; f.freezeAt = src; f.fadeIn = 0; f.fadeOut = 0; f.transition = .none; f.keys = frozenKey.map { [$0] }; f.srcDuration = 0; f.stab = nil
        project.clips.append(f)
        selection = f.id; extra = []
    }

    /// Склеивает клипы из ids, которые стоят встык на одной дорожке и идут по одному файлу без разрыва (и с той же скоростью, в ту же сторону)
    private func mergeHalves(_ ids0: Set<UUID>) {
        var ids = ids0
        let eps = 0.02
        for a in project.clips where ids.contains(a.id) && a.freeze != true {
            guard let ai = project.clips.firstIndex(where: { $0.id == a.id }) else { continue }
            let x = project.clips[ai]
            // у развёрнутого клипа левая половинка на столе — конец отрезка в исходнике: стык там, где её начало совпадает с концом правой
            guard let b = project.clips.first(where: { y in
                ids.contains(y.id) && y.id != x.id && y.track == x.track && y.path == x.path && y.speed == x.speed && y.freeze != true
                    && y.isRev == x.isRev && abs(y.start - x.end) < eps
                    && (x.isRev ? abs(y.outPoint - x.inPoint) < 0.05 : abs(y.inPoint - x.outPoint) < 0.05) }) else { continue }
            if x.isRev { project.clips[ai].inPoint = b.inPoint } else { project.clips[ai].outPoint = b.outPoint }
            project.clips[ai].fadeOut = b.fadeOut
            project.clips.removeAll { $0.id == b.id }
            ids.remove(b.id)
        }
    }

    /// y идёт сразу за x на той же дорожке, по тому же файлу без разрыва (та же скорость и сторона) — их можно склеить
    private func joinable(_ x: MClip, _ y: MClip) -> Bool {
        x.kind == y.kind && (x.kind == .video || x.kind == .audio) && x.freeze != true && y.freeze != true
            && x.track == y.track && x.path == y.path && x.speed == y.speed && x.isRev == y.isRev && abs(y.start - x.end) < 0.02
            && (x.isRev ? abs(y.outPoint - x.inPoint) < 0.05 : abs(y.inPoint - x.outPoint) < 0.05)
    }

    /// Цепочки кусков, которые склеятся: из выбранных клипов (если выбран один — вся непрерывная цепочка вокруг него на дорожке)
    private func joinChains() -> [[MClip]] {
        let sel = selectedIDs.compactMap { clip($0) }.filter { $0.kind == .video || $0.kind == .audio }
        var pool: [MClip]
        if sel.count == 1, let one = sel.first {
            // один клип: ролик нарезали на куски — собираем всю цепочку соседей по тому же файлу влево и вправо
            let same = project.clips.filter { $0.track == one.track }
            var chain = [one]
            while let p = same.first(where: { joinable($0, chain[0]) }) { chain.insert(p, at: 0) }
            while let n = same.first(where: { joinable(chain[chain.count - 1], $0) }) { chain.append(n) }
            pool = chain
        } else {
            pool = sel
        }
        var chains: [[MClip]] = []
        for c in pool.sorted(by: { ($0.track, $0.start) < ($1.track, $1.start) }) {
            if var last = chains.last, let tail = last.last, joinable(tail, c) { last.append(c); chains[chains.count - 1] = last }
            else { chains.append([c]) }
        }
        return chains.filter { $0.count >= 2 }
    }
    var canJoin: Bool { !joinChains().isEmpty }

    /// Склеить: два и больше выбранных куска одного ролика, стоящих встык, становятся снова одним клипом (одна отмена).
    /// Выбран один кусок — склеивается вся непрерывная цепочка кусков того же файла вокруг него. Связанный звук склеивается так же
    func joinSelected() {
        if selLocked() { return }
        let chains = joinChains()
        guard !chains.isEmpty else { return }
        checkpoint()
        var ids = Set<UUID>()
        for ch in chains { for c in ch { group(of: c.id).forEach { ids.insert($0.id) } } }
        // склейка идёт по парам: повторяем, пока что-то склеивается (цепочка из многих кусков)
        var before = project.clips.count
        repeat {
            before = project.clips.count
            mergeHalves(ids)
            ids = ids.filter { id in project.clips.contains { $0.id == id } }
        } while project.clips.count < before
        let firsts = chains.compactMap { $0.first?.id }.filter { id in project.clips.contains { $0.id == id } }
        selection = firsts.first; extra = Set(firsts.dropFirst())
        let pieces = chains.reduce(0) { $0 + $1.count }
        message = String(format: T("Склеено кусков: %d → клипов: %d"), pieces, chains.count)
    }

    // MARK: переход на стыке клипов одной дорожки
    /// Предыдущий клип на той же дорожке, стоящий встык (без нахлёста)
    func abutPrevious(of c: MClip) -> MClip? {
        project.clips.filter { $0.id != c.id && $0.track == c.track && $0.isVisual && abs($0.end - c.start) < 0.05 }.max(by: { $0.end < $1.end })
    }

    /// Нахлёст с предыдущим клипом, если он уже есть
    func overlapWithPrevious(of c: MClip) -> Double {
        let p = project.clips.filter { $0.id != c.id && $0.track == c.track && $0.isVisual && $0.start < c.start && $0.end > c.start + 0.05 }.max(by: { $0.start < $1.start })
        return p.map { min($0.end, c.end) - c.start } ?? 0
    }

    /// Выбирает тип перехода; при включённом прилипании клип сам втягивается на левый клип на длину перехода
    func setTransition(_ t: MTransition) {
        if selLocked() { return }
        let ids = selectedIDs
        editSelected { $0.transition = t }
        if t == .none {
            // без перехода нахлёста быть не может: клип выталкивается вправо до конца левого соседа и толкает всё правее (и связанные)
            for id in ids { pushOutOverlap(id) }
        } else if snap { snapJunctions(ids) }
    }

    /// Втягивает на левый клип каждый из выбранных клипов (слева направо: после каждого сдвига положения читаются заново),
    /// так что переход, поставленный сразу на несколько кусков, не оставляет их стоять встык
    private func snapJunctions(_ ids: [UUID], shrinkOnly: Bool = false) {
        let order = ids.compactMap { clip($0) }.filter { $0.isVisual }.sorted { ($0.track, $0.start) < ($1.track, $1.start) }.map { $0.id }
        for id in order { snapJunction(id, shrinkOnly: shrinkOnly) }
    }

    // MARK: примерка перехода (новый движок)
    /// Монтаж с переходом «на пробу»: его показывает просмотр, сам проект и отмена не меняются
    @Published var transitionPreview: MProject? = nil
    /// Отрезок вокруг стыка, который повторяется во время примерки
    var transitionLoop: (Double, Double)?
    private var tryPlayhead: Double?

    /// Наведение на переход в списке: стык выбранного клипа сразу повторяется в просмотре с этим переходом
    func previewTransition(_ t: MTransition) {
        guard engineActive, selectedIDs.count == 1, let id = selectedIDs.first, let c0 = clip(id), c0.isVisual, !isLocked(c0) else { return }
        if transitionPreview == nil { tryPlayhead = playhead }
        let saved = project, su = undoStack, sr = redoStack, lc = lastCheckpoint
        setTransition(t)
        let tried = project
        undoStack = su; redoStack = sr; lastCheckpoint = lc
        project = saved
        guard let c = tried.clips.first(where: { $0.id == id }) else { return }
        let d = t == .none ? 0 : min(3, c.transitionDur ?? 0.6)
        let end = tried.clips.map { $0.end }.max() ?? c.end
        let a = max(0, c.start - 1.2), b = min(end, c.start + d + 1.2)
        guard b - a > 0.3 else { return }
        transitionLoop = (a, b)
        transitionPreview = tried
        updateEngine()
        playhead = a
        if playerURL != MEngine.liveURL { startEngine(play: true); playhead = a } else { isPlaying = true }
    }

    /// Конец примерки: просмотр снова показывает проект, маркер возвращается на место
    func endTransitionPreview() {
        guard transitionPreview != nil || transitionLoop != nil else { return }
        isPlaying = false
        transitionPreview = nil
        transitionLoop = nil
        updateEngine()
        if let t = tryPlayhead { playhead = t }
        tryPlayhead = nil
    }

    /// Щелчок в списке примерки: переход ставится по-настоящему (с отменой)
    func applyTriedTransition(_ t: MTransition) {
        endTransitionPreview()
        setTransition(t)
    }

    /// Убирает нахлёст клипа с левым соседом по дорожке (клип и всё правее него едут вправо)
    private func pushOutOverlap(_ id: UUID) {
        guard let c = clip(id), let p = project.clips.filter({ $0.id != c.id && $0.track == c.track && $0.start < c.start - 0.001 && $0.end > c.start + 0.001 })
            .max(by: { $0.end < $1.end }) else { return }
        if !moveUnit(c.id, by: p.end - c.start) { warnLocked() }
    }

    /// Меняет длительность перехода; при включённом прилипании клип сдвигается так, чтобы нахлёст был равен длине перехода
    func setTransitionDur(_ v: Double) {
        let ids = selectedIDs
        editSelected { $0.transitionDur = v }
        // с прилипанием нахлёст всегда равен длине перехода; без прилипания клип только отъезжает, если нахлёст стал длиннее перехода
        snapJunctions(ids, shrinkOnly: !snap)
    }

    /// Ставит нахлёст клипа с левым соседом равным длине перехода: клип и всё правее него (и связанные с ним, вместе со своими дорожками) едут вместе
    private func snapJunction(_ id: UUID, shrinkOnly: Bool = false) {
        guard let c = clip(id), c.isVisual, c.transition != .none else { return }
        let prevs = project.clips.filter { $0.id != c.id && $0.track == c.track && $0.isVisual && $0.start < c.start - 0.001
            && ($0.end > c.start + 0.05 || abs($0.end - c.start) < 0.05) }
        guard let p = prevs.max(by: { $0.start < $1.start }) else { return }
        let d = min(3.0, c.transitionDur ?? 0.6, p.duration - 0.1, c.duration / 2)
        guard d >= 0.1 else { return }
        let delta = (p.end - d) - c.start
        guard abs(delta) > 0.02, !(shrinkOnly && delta < 0) else { return }
        // по общим законам: влево — до преграды (прилипшее едет следом), вправо — толкает
        if !moveUnit(c.id, by: delta) { warnLocked() }
    }

    /// Перенос на другую дорожку после отпускания мыши: из положения до перетаскивания (base) и того, куда встала группа, монтаж
    /// собирается заново по правилам. На дорожке клипа под мышью группа стоит в стыке: если её начало чуть заехало на клип слева
    /// (магнит, округление), группа целиком встаёт к ближайшему краю этого клипа. На каждой дорожке группы всё, что кончается правее
    /// её начала, встаёт за ней (раздвигается на её длину); левее — не двигается. С прилипанием родная дорожка подтягивается, как при удалении.
    /// Мешает замок — остаётся то, что было при перетаскивании
    private func finishForeignMove(_ moved: Set<UUID>, base: MProject, grabbed: UUID?) {
        guard !moved.isEmpty else { return }
        var p = base
        var cur: [UUID: MClip] = [:]
        for q in project.clips where moved.contains(q.id) { cur[q.id] = q }
        for k in p.clips.indices { if let q = cur[p.clips[k].id] { p.clips[k].track = q.track; p.clips[k].start = q.start } }
        alignGroupToCuts(&p, moved)
        _ = grabbed
        var lo: [Int: Double] = [:], hiKey: [Int: Double] = [:]
        for m in p.clips where moved.contains(m.id) {
            lo[m.track] = min(lo[m.track] ?? .infinity, m.start)
            hiKey[m.track] = max(hiKey[m.track] ?? -.infinity, m.start)
        }
        var behind: [UUID: Double] = [:]
        for q in p.clips where !moved.contains(q.id) {
            guard let f = lo[q.track], let k = hiKey[q.track] else { continue }
            if q.end > f + 0.001 { behind[q.id] = k }
        }
        guard resolvePush(&p, anchors: moved, base: base, behind: behind, keepTransitions: false) else { return }
        // дорожки, откуда ушли клипы, закрываются, как при удалении (всегда); переходы подъехавших — с прилипанием
        let left = base.clips.filter { m in moved.contains(m.id) && (cur[m.id]?.track ?? m.track) != m.track }
        let firsts = left.isEmpty ? [] : rippleClose(&p, gone: left, base: base, exclude: moved)
        project = p
        if snap, !firsts.isEmpty { snapJunctions(firsts) }
    }

    /// Группа при переносе на другую дорожку встаёт в стыки: если на какой-то её дорожке начало её части попало внутрь клипа
    /// и ближе конец этого клипа, вся группа сдвигается вправо к этому концу (клип остаётся слева); если ближе начало — клип
    /// уходит за группу (ближайший стык — перед ним). Сдвиг общий для всех дорожек, повторяется, пока где-то ещё есть такой клип
    func alignGroupToCuts(_ p: inout MProject, _ moving: Set<UUID>) {
        for _ in 0..<6 {
            var d = 0.0
            let tracks = Set(p.clips.filter { moving.contains($0.id) }.map { $0.track })
            for t in tracks {
                guard let f = p.clips.filter({ moving.contains($0.id) && $0.track == t }).map({ $0.start }).min() else { continue }
                for l in p.clips where !moving.contains(l.id) && l.track == t && l.start < f - 0.001 && l.end > f + 0.001 && l.end - f < f - l.start {
                    d = max(d, l.end - f)
                }
            }
            guard d > 0.0005 else { return }
            for k in p.clips.indices where moving.contains(p.clips[k].id) { p.clips[k].start += d }
        }
    }

    /// После переноса на другую дорожку (прилипание включено): переходы стыков вставки втягиваются
    private func settleForeignTransitions(_ moved: Set<UUID>) {
        var ids: [UUID] = []
        let tracks = Set(project.clips.filter { moved.contains($0.id) && $0.isVisual }.map { $0.track })
        for t in tracks {
            let g = project.clips.filter { moved.contains($0.id) && $0.track == t }
            guard let first = g.min(by: { $0.start < $1.start }), let gEnd = g.map({ $0.end }).max() else { continue }
            ids.append(first.id)
            // ближайший клип, вставший вплотную за группой
            if let nx = project.clips.filter({ !moved.contains($0.id) && $0.track == t && abs($0.start - gEnd) < Self.attachGap })
                .min(by: { $0.start < $1.start }) { ids.append(nx.id) }
        }
        snapJunctions(ids)
    }

    /// Сдвигает клип и всё правее него на его дорожке (и дорожках связанных клипов) на delta; влево — не глубже конца того, что остаётся слева
    private func shiftTail(_ c: MClip, by d0: Double) {
        var delta = d0
        var g = group(of: c.id)
        if !g.contains(where: { $0.id == c.id }) { g.append(c) }
        let tracks = Set(g.map { $0.track })
        let from = (g.map { $0.start }.min() ?? c.start) - 0.001
        if delta < 0 {
            // на других дорожках клипы не заезжают левее конца того, что остаётся слева от них
            for t in tracks where t != c.track {
                let tail = project.clips.filter { $0.track == t && $0.start >= from }
                guard let lo = tail.map({ $0.start }).min() else { continue }
                let prevEnd = project.clips.filter { $0.track == t && $0.start < from && $0.end <= lo + 0.001 }.map { $0.end }.max() ?? 0
                delta = max(delta, -(lo - prevEnd))
            }
        }
        guard abs(delta) > 0.001 else { return }
        for i in project.clips.indices where tracks.contains(project.clips[i].track) && project.clips[i].start >= from {
            project.clips[i].start = max(0, project.clips[i].start + delta)
        }
    }

    /// Делает переход на стыке: клип заходит на предыдущий на dur секунд.
    /// pullBack — второй клип и всё правее сдвигаются влево (проект становится короче); иначе предыдущий клип удлиняется за счёт запаса в файле
    func makeJunction(_ id: UUID, pullBack: Bool) {
        guard let c = clip(id), let p = abutPrevious(of: c), c.transition != .none else { return }
        let d = min(3.0, c.transitionDur ?? 0.6, p.duration - 0.1, c.duration / 2)
        guard d >= 0.1 else { message = T("Клипы слишком короткие для такого перехода"); return }
        if pullBack {
            checkpoint()
            var g = group(of: c.id)
            if !g.contains(where: { $0.id == c.id }) { g.append(c) }
            let tracks = Set(g.map { $0.track })
            let from = c.start
            for i in project.clips.indices where tracks.contains(project.clips[i].track) && project.clips[i].start >= from - 0.001 {
                project.clips[i].start = max(0, project.clips[i].start - d)
            }
        } else {
            // предыдущий клип (и его звук из того же файла) тянется вперёд на запасе файла
            let mates = group(of: p.id).filter { $0.id == p.id || ($0.path == p.path && abs($0.end - p.end) < 0.02 && $0.kind != .title) }
            for m in mates {
                guard let i = project.clips.firstIndex(where: { $0.id == m.id }) else { continue }
                let need = d * m.speed
                if m.kind == .image { continue }
                if m.isRev {
                    if project.clips[i].inPoint - need < -0.001 { message = T("У предыдущего клипа нет запаса в файле — выберите «Сдвинуть назад»"); return }
                } else if m.srcDuration > 0 && m.outPoint + need > m.srcDuration + 0.001 {
                    message = T("У предыдущего клипа нет запаса в файле — выберите «Сдвинуть назад»"); return
                }
            }
            checkpoint()
            for m in mates {
                guard let i = project.clips.firstIndex(where: { $0.id == m.id }) else { continue }
                if m.kind == .image { project.clips[i].outPoint += d }
                else if m.isRev { project.clips[i].inPoint -= d * m.speed }
                else { project.clips[i].outPoint += d * m.speed }
                project.clips[i].fadeOut = 0
            }
        }
    }

    /// Убирает стоп-кадр: то, что правее, сдвигается назад, а разрезанные им половинки клипа склеиваются обратно
    func removeFreeze(_ id: UUID) {
        if let c0 = clip(id), isLocked(c0) { warnLocked(); return }
        guard let f = clip(id), f.freeze == true else { return }
        let eps = 0.02
        let side = project.clips.filter { $0.id != f.id && $0.track == f.track && $0.path == f.path }
        let left = side.first { abs($0.end - f.start) < eps }
        let right = side.first { abs($0.start - f.end) < eps }
        checkpoint()
        var tracks: Set<Int> = [f.track]
        if let r = right { group(of: r.id).forEach { tracks.insert($0.track) } }
        let cut = f.duration, from = f.end
        project.clips.removeAll { $0.id == f.id }
        for i in project.clips.indices where tracks.contains(project.clips[i].track) && project.clips[i].start >= from - 0.001 {
            project.clips[i].start = max(0, project.clips[i].start - cut)
        }
        var ids = Set<UUID>()
        if let l = left { group(of: l.id).forEach { ids.insert($0.id) } }
        if let r = right { group(of: r.id).forEach { ids.insert($0.id) } }
        mergeHalves(ids)
        selection = left?.id ?? right?.id; extra = []
    }

    /// Плавное изменение скорости от текущей до to: клип режется на ступеньки с постепенно меняющейся скоростью (связанные части — так же)
    func rampSpeed(to s1: Double) {
        if selLocked() { return }
        guard let sid = selection, let c = clip(sid), c.kind == .video || c.kind == .audio, c.freeze != true else { return }
        let members = expandedSelection().filter { abs($0.start - c.start) < 0.001 && abs($0.inPoint - c.inPoint) < 0.001 && abs($0.outPoint - c.outPoint) < 0.001 && $0.speed == c.speed && !$0.isRev }
        guard !members.isEmpty, !c.isRev else { message = T("Для развёрнутых клипов плавная скорость не поддерживается"); return }
        let s0 = c.speed, L = c.outPoint - c.inPoint
        let D = 2 * L / (s0 + s1)
        let steps = max(2, min(14, Int(D / 0.3)))
        checkpoint()
        let link = UUID()
        let ids = Set(members.map { $0.id })
        let oldEnd = c.end, tracks = Set(members.map { $0.track })
        var added: [MClip] = []
        for m in members {
            var acc = m.inPoint
            for i in 0..<steps {
                let sp = s0 + (s1 - s0) * (Double(i) + 0.5) / Double(steps)
                let l = sp * D / Double(steps)
                var p = m
                p.id = UUID(); p.linkID = link; p.speed = sp
                p.start = m.start + Double(i) * D / Double(steps)
                p.inPoint = acc; p.outPoint = (i == steps - 1) ? m.outPoint : acc + l
                acc += l
                if i > 0 { p.fadeIn = 0; p.transition = .none }
                if i < steps - 1 { p.fadeOut = 0 }
                added.append(p)
            }
        }
        project.clips.removeAll { ids.contains($0.id) }
        let delta = (c.start + D) - oldEnd
        if abs(delta) > 0.001 {
            for i in project.clips.indices where tracks.contains(project.clips[i].track) && project.clips[i].start >= oldEnd - 0.001 { project.clips[i].start = max(0, project.clips[i].start + delta) }
        }
        project.clips += added
        selection = added.first?.id; extra = Set(added.dropFirst().map { $0.id })
    }

    /// Удалить выбранное. С прилипанием — со сдвигом всего, что правее, на тех же дорожках (как «Удалить и сдвинуть остальные»);
    /// без прилипания — на месте остаётся пустое место. ripple задаёт поведение явно (помощник ИИ)
    func deleteSelected(ripple: Bool? = nil) {
        guard selection != nil else { return }
        defer { if playhead > total { playhead = total } }     // маркер остался за концом монтажа — встаёт на конец
        if ripple ?? snap { deleteAndClose(); return }
        if selLocked() { return }
        let ids = expandedSelection().map { $0.id }
        checkpoint()
        project.clips.removeAll { ids.contains($0.id) }
        selection = nil
    }

    /// Удалить и сдвинуть: всё, что правее на тех же дорожках (и связанное с ним), едет влево на длину удалённого.
    /// Работает и без прилипания — пункт меню и ⇧Delete сдвигают всегда
    func deleteAndClose() {
        guard selection != nil else { return }
        if selLocked() { return }
        checkpoint()
        let gone = expandedSelection()
        let ids = Set(gone.map { $0.id })
        var pre: [UUID: MClip] = [:]
        for q in project.clips where !ids.contains(q.id) { pre[q.id] = q }
        _ = pre
        var p = project
        p.clips.removeAll { ids.contains($0.id) }
        // промежутки справа остаются; переходы подъехавших клипов втягиваются
        let firsts = rippleClose(&p, gone: gone, base: project, exclude: ids)
        project = p
        if !firsts.isEmpty { snapJunctions(firsts) }
        selection = nil
    }

    func duplicate() {
        guard let sel = selection, clip(sel) != nil else { return }
        let members = expandedSelection()
        if anyLocked(members) { warnLocked(); return }
        // копия всего выбранного (со связками) идёт сразу за ним; связи копируются как отдельные новые связки
        let shift = (members.map { $0.end }.max() ?? 0) - (members.map { $0.start }.min() ?? 0)
        let lo = members.map { $0.start }.min() ?? 0
        let own = Set(members.map { $0.track })
        let tracks = own.count > 1 ? Set((0..<MTracks.count).filter { !trackLocked($0) }) : own     // несколько дорожек — раздвигается весь монтаж
        // копия встаёт сразу за выделенным; всё, во что она упирается, раздвигается по общим законам (MontageRules)
        let at: Double = own.count == 1 ? (insertSpot(track: own.first!, near: lo + shift)?.at ?? lo + shift) : pasteSpot(near: lo + shift, tracks: tracks).place
        checkpoint()
        let before = project
        let pairs = placeCopies(members, at: at, base: lo)
        if !settleInserted(Set(pairs.map { $0.1 }), before: before) { dropCheckpoint(); warnPasteLocked(); return }
        selection = pairs.first(where: { $0.0 == sel })?.1
    }

    // MARK: число дорожек

    func addTrack(video: Bool) {
        guard (video ? MTracks.video < MTracks.maxVideo : MTracks.audio < MTracks.maxAudio) else {
            message = T("Больше дорожек не добавить") + " (\(video ? MTracks.maxVideo : MTracks.maxAudio))"
            return
        }
        checkpoint()
        if video { insertVideoTrack() } else {
            var p = project
            p.aTracks = MTracks.audio + 1
            clipboard = []
            activeTrack = nil
            project = p
        }
    }

    /// Ещё одна дорожка видео сверху (без точки отмены: её ставит вызывающий)
    func insertVideoTrack() {
        guard MTracks.video < MTracks.maxVideo else { return }
        var p = project
        let v = MTracks.video
        for i in p.clips.indices where p.clips[i].track >= v { p.clips[i].track += 1 }   // звук съезжает вниз
        p.vTracks = v + 1
        clipboard = []
        activeTrack = nil
        project = p
    }

    func trackIsEmpty(_ t: Int) -> Bool { !project.clips.contains { $0.track == t } }

    func canRemoveTrack(_ t: Int) -> Bool {
        trackIsEmpty(t) && (MTracks.isVideo(t) ? MTracks.video > 1 : MTracks.audio > 1)
    }

    var canRemoveEmptyTracks: Bool { MTracks.order.contains { canRemoveTrack($0) } }

    /// Убирает все пустые дорожки сразу (на каждом виде остаётся хотя бы одна); одна отмена вернёт всё
    func removeEmptyTracks() {
        guard canRemoveEmptyTracks else { return }
        checkpoint()
        var p = project
        var removed = 0
        for t in MTracks.order.sorted(by: >) {                 // с конца: номера оставшихся не сбиваются
            let isV = t < (p.vTracks ?? 3)
            let count = isV ? (p.vTracks ?? 3) : (p.aTracks ?? 3)
            guard count > 1, !p.clips.contains(where: { $0.track == t }) else { continue }
            for i in p.clips.indices where p.clips[i].track > t { p.clips[i].track -= 1 }
            if !isV { Self.dropDuckTrack(&p, ordinal: t - (p.vTracks ?? 3)) }
            Self.dropTrackSound(&p, video: isV, ordinal: isV ? t : t - (p.vTracks ?? 3))
            if isV { p.vTracks = count - 1 } else { p.aTracks = count - 1 }
            removed += 1
        }
        guard removed > 0 else { return }
        clipboard = []
        activeTrack = nil
        project = p
    }

    /// Убранная звуковая дорожка выпадает из дорожек диктора, остальные номера сдвигаются
    private static func dropDuckTrack(_ p: inout MProject, ordinal o: Int) {
        guard let d = p.duckTracks else { return }
        p.duckTracks = d.filter { $0 != o }.map { $0 > o ? $0 - 1 : $0 }
    }

    // MARK: замок дорожки: клипы закрытой дорожки (и всё, что с ними связано) не двигаются и не правятся, пока замок не снят
    func trackLocked(_ t: Int) -> Bool { (project.lockTracks ?? []).contains(MTracks.name(t)) }
    /// Закрыт ли клип: сам он или кто-то из связанных с ним лежит на закрытой дорожке
    func isLocked(_ c: MClip) -> Bool { trackLocked(c.track) || group(of: c.id).contains { trackLocked($0.track) } }
    func anyLocked(_ cs: [MClip]) -> Bool { cs.contains { isLocked($0) } }
    func warnLocked() { message = T("Дорожка закрыта замком: клипы на ней не меняются. Снимите замок (значок у названия дорожки).") }
    /// Выбранные клипы (со связанными) закрыты: правка отменяется с сообщением
    func selLocked() -> Bool {
        if anyLocked(expandedSelection()) { warnLocked(); return true }
        return false
    }
    func setTrackLock(_ t: Int, _ on: Bool) {
        let n = MTracks.name(t)
        checkpoint()
        var l = project.lockTracks ?? []
        l.removeAll { $0 == n }
        if on { l.append(n) }
        project.lockTracks = l.isEmpty ? nil : l
    }
    func toggleTrackLock(_ t: Int) { setTrackLock(t, !trackLocked(t)) }

    // MARK: звук дорожек: 0 — играет, 1 — без звука, 2 — играет только она
    func trackSoundState(_ t: Int) -> Int {
        let n = MTracks.name(t)
        if (project.soloTracks ?? []).contains(n) { return 2 }
        if (project.muteTracks ?? []).contains(n) { return 1 }
        return 0
    }
    /// Что рисуется на значке: пока у какой-то дорожки включён solo (красный), остальные серые, а своё состояние они помнят
    func trackSoundDisplay(_ t: Int) -> Int {
        if (project.soloTracks ?? []).isEmpty { return trackSoundState(t) }
        return trackSoundState(t) == 2 ? 2 : 1
    }
    /// 0 — играет, 1 — без звука, 2 — solo; у остальных дорожек их состояние сохраняется и возвращается, когда solo снимают
    private var resumeToken = 0
    /// Правка звука дорожек не должна останавливать проигрывание: просмотр пересобирается и продолжается с того же места
    private func resumeAfterEdit(_ was: Bool) {
        guard was else { return }
        resumeToken += 1
        let tok = resumeToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self = self, self.resumeToken == tok, self.playerURL == nil else { return }
            self.playFromMarker()
        }
    }
    private var isPlayingNow: Bool { playerURL != nil && isPlaying }

    func setTrackSound(_ t: Int, _ st: Int) {
        let was = isPlayingNow
        defer { resumeAfterEdit(was) }
        let n = MTracks.name(t)
        checkpoint()
        var mu = project.muteTracks ?? [], so = project.soloTracks ?? []
        switch st {
        case 0: mu.removeAll { $0 == n }; so.removeAll { $0 == n }
        case 1: so.removeAll { $0 == n }; if !mu.contains(n) { mu.append(n) }
        default: mu.removeAll { $0 == n }; if !so.contains(n) { so.append(n) }
        }
        project.muteTracks = mu.isEmpty ? nil : mu
        project.soloTracks = so.isEmpty ? nil : so
    }
    func trackHidden(_ t: Int) -> Bool { (project.hideTracks ?? []).contains(MTracks.name(t)) }
    /// Показывается ли картинка дорожки с учётом камер «выкл.» и solo
    func trackPictureShown(_ t: Int) -> Bool {
        let n = MTracks.name(t), solo = project.soloVideoTracks ?? []
        return solo.isEmpty ? !(project.hideTracks ?? []).contains(n) : solo.contains(n)
    }
    /// Камера у дорожки видео: картинка всей дорожки выключается и включается (звук не трогаем)
    func toggleTrackHidden(_ t: Int) {
        let was = isPlayingNow
        defer { resumeAfterEdit(was) }
        let n = MTracks.name(t)
        checkpoint()
        var h = project.hideTracks ?? []
        if let i = h.firstIndex(of: n) { h.remove(at: i) } else { h.append(n) }
        project.hideTracks = h.isEmpty ? nil : h
    }
    /// Камера у дорожки видео: 0 — видна, 1 — выключена, 2 — solo (видна только она)
    func trackVideoState(_ t: Int) -> Int {
        let n = MTracks.name(t)
        if (project.soloVideoTracks ?? []).contains(n) { return 2 }
        if (project.hideTracks ?? []).contains(n) { return 1 }
        return 0
    }
    /// Что рисуется на значке камеры: пока у какой-то дорожки solo (красная), остальные серые, а своё состояние они помнят
    func trackVideoDisplay(_ t: Int) -> Int {
        if (project.soloVideoTracks ?? []).isEmpty { return trackVideoState(t) }
        return trackVideoState(t) == 2 ? 2 : 1
    }
    func setTrackVideo(_ t: Int, _ st: Int) {
        let was = isPlayingNow
        defer { resumeAfterEdit(was) }
        let n = MTracks.name(t)
        checkpoint()
        var h = project.hideTracks ?? [], so = project.soloVideoTracks ?? []
        switch st {
        case 0: h.removeAll { $0 == n }; so.removeAll { $0 == n }
        case 1: so.removeAll { $0 == n }; if !h.contains(n) { h.append(n) }
        default: h.removeAll { $0 == n }; if !so.contains(n) { so.append(n) }
        }
        project.hideTracks = h.isEmpty ? nil : h
        project.soloVideoTracks = so.isEmpty ? nil : so
    }
    /// Щелчок по камере: видна → выключена → solo → видна
    func cycleTrackVideo(_ t: Int) { setTrackVideo(t, (trackVideoState(t) + 1) % 3) }
    /// Щелчок по кругу: играет → без звука → solo → играет
    func cycleTrackSound(_ t: Int) { setTrackSound(t, (trackSoundState(t) + 1) % 3) }

    /// Убранная дорожка выпадает из списков «без звука» и «solo», остальные номера сдвигаются
    private static func dropTrackSound(_ p: inout MProject, video: Bool, ordinal o: Int) {
        let pre = video ? "V" : "A"
        func fix(_ a: [String]?) -> [String]? {
            guard let a = a else { return nil }
            let r: [String] = a.compactMap { s in
                guard s.hasPrefix(pre), let k = Int(s.dropFirst()) else { return s }
                if k - 1 == o { return nil }
                return k - 1 > o ? pre + String(k - 1) : s
            }
            return r.isEmpty ? nil : r
        }
        p.muteTracks = fix(p.muteTracks); p.soloTracks = fix(p.soloTracks); p.lockTracks = fix(p.lockTracks); p.hideTracks = fix(p.hideTracks); p.soloVideoTracks = fix(p.soloVideoTracks)
    }
    /// Звучит ли дорожка при текущих «без звука» и «solo»
    func trackAudible(_ t: Int) -> Bool {
        let n = MTracks.name(t)
        let solo = project.soloTracks ?? []
        return solo.isEmpty ? !(project.muteTracks ?? []).contains(n) : solo.contains(n)
    }
    /// Примерный уровень звука дорожки (0…1, амплитуда) в момент time: по форме звука файлов, с учётом громкости клипа
    func trackLevel(_ t: Int, at time: Double) -> Float {
        guard trackAudible(t) else { return 0 }
        var best: Float = 0
        for c in project.clips where c.track == t && c.hasOwnSound && time >= c.start && time < c.end {
            guard let p = MontageThumbs.shared.waves[c.path], !p.isEmpty else { continue }
            let a = max(0, min(p.count - 1, Int(c.srcTime(at: time - c.start) * MontageThumbs.waveRate)))
            var mx: Float = 0
            for j in a...min(p.count - 1, a + 2) { mx = max(mx, p[j]) }
            best = max(best, mx * mx * Float(c.animVol ? 1 : c.volume))      // в файле форма хранится корнем из амплитуды
        }
        return best
    }
    func masterLevel(at time: Double) -> Float {
        var sum: Float = 0
        for t in 0..<MTracks.count { let l = trackLevel(t, at: time); sum += l * l }
        return min(1, sum.squareRoot() * Float(master))
    }
    func setMaster(_ v: Double) { project.masterVolume = abs(v - 1) < 0.02 ? nil : v }
    var master: Double { project.masterVolume ?? 1 }

    // MARK: отметки «вход» и «выход»
    func setMarkIn() {
        libraryFocus = false
        let had = hasZone
        project.markIn = playhead
        if let o = project.markOut, o <= playhead + 0.05 { project.markOut = nil }
        if !had && hasZone { loopMarks = true }       // зона появилась — повтор отрезка включается сам (выключить можно кнопкой)
    }
    func setMarkOut() {
        libraryFocus = false
        let had = hasZone
        project.markOut = playhead
        if let i = project.markIn, i >= playhead - 0.05 { project.markIn = nil }
        if !had && hasZone { loopMarks = true }
    }
    /// Разрезает клипы, через которые проходит время t (незаблокированные; onlyIDs — только эти клипы). Левая половинка сохраняет номер,
    /// правая получает новый. Связанные клипы режутся вместе, правые половинки связываются между собой. Возвращает пары «левая → правая».
    @discardableResult
    func cutAt(_ t: Double, onlyIDs: Set<UUID>?, links: inout [UUID: UUID]) -> [UUID: UUID] {
        var rightOf: [UUID: UUID] = [:]
        let ids = project.clips.filter { $0.start + 0.05 < t && $0.end - 0.05 > t && !isLocked($0) && (onlyIDs?.contains($0.id) ?? true) }.map { $0.id }
        for id in ids {
            guard let i = project.clips.firstIndex(where: { $0.id == id }) else { continue }
            var x = project.clips[i]
            var y = x
            y.id = UUID()
            if let l = x.linkID {
                if links[l] == nil { links[l] = UUID() }
                y.linkID = links[l]
            }
            let cut = (t - x.start) * x.speed
            if x.kind == .image || x.kind == .title {
                y.outPoint = x.outPoint - cut
                x.outPoint = cut
            } else if x.isRev {
                let src = x.outPoint - cut
                y.outPoint = src
                x.inPoint = src
            } else {
                let src = x.inPoint + cut
                y.inPoint = src
                x.outPoint = src
            }
            y.start = t
            y.fadeIn = 0; y.transition = .none
            x.fadeOut = 0
            if let k = splitKeys(project.clips[i], at: t - x.start) { x.keys = k.left; y.keys = k.right }
            project.clips[i] = x
            project.clips.append(y)
            rightOf[id] = y.id
        }
        return rightOf
    }

    /// Вырезает отрезок a…b со всех незаблокированных дорожек; с прилипанием всё правее сдвигается влево на его длину
    private func cutOut(_ a: Double, _ b: Double) {
        let affected = project.clips.filter { $0.start < b - 0.001 && $0.end > a + 0.001 }
        if affected.contains(where: { isLocked($0) }) { warnLocked() }
        checkpoint()
        for t in [b, a] { var newLinks: [UUID: UUID] = [:]; cutAt(t, onlyIDs: nil, links: &newLinks) }
        project.clips.removeAll { c in
            let mid = (c.start + c.end) / 2
            return mid > a && mid < b && !isLocked(c)
        }
        if snap {
            let d = b - a
            for i in project.clips.indices where project.clips[i].start >= b - 0.05 && !isLocked(project.clips[i]) {
                project.clips[i].start = max(0, project.clips[i].start - d)
            }
        }
        selection = nil; extra = []
    }
    func deleteZone() {
        guard let a = project.markIn, let b = project.markOut, b - a > 0.05 else { return }
        cutOut(a, b)
        project.markIn = nil; project.markOut = nil
        playhead = min(playhead, a)
    }
    /// Всё, что левее «входа»: удаляется; с прилипанием остальное сдвигается к началу стола, «вход» встаёт в 0
    func deleteBeforeZone() {
        guard let a = project.markIn, a > 0.05 else { return }
        cutOut(0, a)
        if snap {
            project.markIn = 0
            if let o = project.markOut { project.markOut = max(0, o - a) }
            playhead = max(0, playhead - a)
        }
    }
    /// Всё, что правее «выхода»: удаляется
    func deleteAfterZone() {
        guard let b = project.markOut, total - b > 0.05 else { return }
        cutOut(b, total)
        playhead = min(playhead, b)
    }
    func clearMarks() { project.markIn = nil; project.markOut = nil }
    var hasMarks: Bool { project.markIn != nil || project.markOut != nil }
    /// Есть зона между «входом» и «выходом» (длиннее 0,05 с)
    var hasZone: Bool { if let a = project.markIn, let b = project.markOut { return b - a > 0.05 }; return false }
    /// Отрезок для вывода: от «входа» (или начала) до «выхода» (или конца)
    var exportRange: (from: Double, to: Double) { (max(0, project.markIn ?? 0), min(total, project.markOut ?? total)) }

    // MARK: копирование свойств клипа
    @Published private(set) var propsClip: MClip?
    func copyProps() { if let c = selected { propsClip = c } }
    var canPasteProps: Bool { propsClip != nil && selection != nil }

    /// Переносит на клип только то, что ему подходит: картинку — на видео и картинки, звук — на клипы со звуком, текст — на титры
    private func applyProps(_ s: MClip, to t: inout MClip) {
        let sVisual = s.kind == .video || s.kind == .image
        let sAudio = (s.kind == .video && s.hasAudio) || s.kind == .audio
        if sVisual, t.kind == .video || t.kind == .image {
            t.scale = s.scale; t.pos = s.pos; t.posX = s.posX; t.posY = s.posY; t.box = s.box; t.crop = s.crop; t.color = s.color
            t.keying = s.keying; t.opacity = s.opacity; t.angle = s.angle; t.quad = s.quad; t.rot = s.rot; t.flipH = s.flipH; t.flipV = s.flipV
            t.transition = s.transition; t.transitionDur = s.transitionDur; t.fadeIn = s.fadeIn; t.fadeOut = s.fadeOut
            if t.kind == .video && s.kind == .video { t.stab = s.stab }
        }
        if sAudio, (t.kind == .video && t.hasAudio) || t.kind == .audio {
            t.volume = s.volume; t.eqLow = s.eqLow; t.eqMid = s.eqMid; t.eqHigh = s.eqHigh; t.pan = s.pan; t.voice = s.voice
            if !(sVisual && t.kind == .video) { t.fadeIn = s.fadeIn; t.fadeOut = s.fadeOut }
        }
        if (s.kind == .video || s.kind == .audio), (t.kind == .video || t.kind == .audio), s.freeze != true, t.freeze != true, !t.isRev, !s.isRev {
            t.speed = s.speed
        }
        if s.kind == .title, t.kind == .title {
            t.textSize = s.textSize; t.textColor = s.textColor; t.textPos = s.textPos; t.tx = s.tx; t.ty = s.ty; t.fontName = s.fontName
            t.bold = s.bold; t.italic = s.italic; t.shadow = s.shadow; t.textAlign = s.textAlign; t.angle = s.angle
            t.outline = s.outline; t.outlineColor = s.outlineColor; t.boxColor = s.boxColor; t.crawl = s.crawl
            t.fadeIn = s.fadeIn; t.fadeOut = s.fadeOut
        }
    }

    func pasteProps() {
        if selLocked() { return }
        guard let s = propsClip else { return }
        let ids = Set(selectedIDs.filter { $0 != s.id })
        guard !ids.isEmpty else { return }
        checkpoint()
        for i in project.clips.indices where ids.contains(project.clips[i].id) {
            var t = project.clips[i]
            applyProps(s, to: &t)
            project.clips[i] = t
        }
    }

    // MARK: дакинг
    var duckTrackSet: Set<Int> { Set(project.duckTracks ?? []) }
    func setDuck(on: Bool) { checkpoint(); project.duckOn = on ? true : nil }
    func toggleDuckTrack(_ t: Int) {
        checkpoint()
        var s = duckTrackSet
        let o = t - MTracks.video
        if s.contains(o) { s.remove(o) } else { s.insert(o) }
        project.duckTracks = s.isEmpty ? nil : s.sorted()
        if !s.isEmpty && project.duckOn == nil { project.duckOn = true }
    }
    func setDuck(depth: Double?, attack: Double?, release: Double?) {
        checkpoint()
        if let d = depth { project.duckDepth = d == 12 ? nil : d }
        if let a = attack { project.duckAttack = a == 120 ? nil : a }
        if let r = release { project.duckRelease = r == 700 ? nil : r }
    }

    /// Убирает пустую дорожку; остальные сдвигаются
    func removeTrack(_ t: Int) {
        guard canRemoveTrack(t) else { return }
        checkpoint()
        var p = project
        let wasVideo = MTracks.isVideo(t)
        for i in p.clips.indices where p.clips[i].track > t { p.clips[i].track -= 1 }
        if !wasVideo { Self.dropDuckTrack(&p, ordinal: t - MTracks.video) }
        Self.dropTrackSound(&p, video: wasVideo, ordinal: wasVideo ? t : t - MTracks.video)
        if wasVideo { p.vTracks = MTracks.video - 1 } else { p.aTracks = MTracks.audio - 1 }
        clipboard = []
        activeTrack = nil
        project = p
    }

    // MARK: копировать / вырезать / вставить

    /// Буфер монтажа: клипы вместе со связками, положение — как было
    @Published private(set) var clipboard: [MClip] = [] { didSet { menuRev &+= 1; clipboardVideoCount = MTracks.video } }
    /// Сколько было видеодорожек, когда клипы попали в буфер (номера звуковых дорожек считаются от этого)
    private var clipboardVideoCount = 3
    /// Выделение, сделанное «Выделить всё», «… правее» или копированием правее: вставка после него идёт на указатель
    var bulkSel: Set<UUID> = []
    func dropCheckpoint() { if let p = undoStack.popLast() { project = p } }
    var canPaste: Bool { !clipboard.isEmpty }
    var canCopy: Bool { selection != nil }

    func copySelection() {
        guard selection != nil else { return }
        clipboardWhole = false
        clipboard = expandedSelection()
    }

    /// Всё с указателя и правее: клипы целиком — и те, что начинаются правее указателя, и те, через которые он проходит. Всё это выделяется
    /// (видно, что скопировано) и кладётся в буфер; вставка как у обычной копии. allTracks — весь монтаж на всех дорожках, иначе одна дорожка:
    /// выбранного клипа или выбранная щелчком по названию
    /// Клипы с указателя и правее: целиком, и те, что правее, и те, через которые указатель проходит (nil — нечего брать, сообщение уже показано)
    private func rightClips(allTracks: Bool) -> [MClip]? {
        let t = playhead
        var right = project.clips.filter { $0.end > t + 0.001 && !trackLocked($0.track) }      // закрытые дорожки не участвуют
        if !allTracks {
            // дорожка: выбранного клипа, выбранная щелчком по названию, а если ничего не выбрано — дорожка клипа на указателе
            // (или ближайшего правее); из нескольких — нижняя
            let tr = selected?.track ?? activeTrack
                ?? right.min(by: { ($0.start > t ? $0.start : t, $0.track) < ($1.start > t ? $1.start : t, $1.track) })?.track
            right = right.filter { $0.track == tr }
        }
        if right.isEmpty { message = T("Правее указателя ничего нет"); return nil }
        return right
    }

    /// Клипы с указателя и правее вместе со всеми, с кем они связаны (связанные берутся, даже если лежат левее указателя); закрытые дорожки не участвуют
    private func rightWithLinked(allTracks: Bool) -> [MClip]? {
        guard let right = rightClips(allTracks: allTracks) else { return nil }
        var seen = Set<UUID>()
        return right.flatMap { group(of: $0.id) }.filter { !trackLocked($0.track) && seen.insert($0.id).inserted }
    }

    /// Выделить весь монтаж целиком, все дорожки (закрытые замком не участвуют)
    func selectAllClips() {
        let all = project.clips.filter { !trackLocked($0.track) }
        guard let first = all.first else { return }
        selection = first.id
        extra = Set(all.dropFirst().map { $0.id })
        bulkSel = Set(all.map { $0.id })
    }

    /// Выделить все клипы одной дорожки (вместе со связанными); без номера — дорожка выбранного клипа или выбранная щелчком
    func selectTrack(_ track: Int? = nil) {
        guard let tr = track ?? selected?.track ?? activeTrack else { message = T("Выберите клип или дорожку"); return }
        if trackLocked(tr) { warnLocked(); return }
        var seen = Set<UUID>()
        let all = project.clips.filter { $0.track == tr }.sorted { $0.start < $1.start }
            .flatMap { group(of: $0.id) }.filter { !trackLocked($0.track) && seen.insert($0.id).inserted }
        guard let first = all.first else { message = T("На этой дорожке нет клипов"); return }
        activeTrack = tr
        selection = first.id
        extra = Set(all.dropFirst().map { $0.id })
        bulkSel = Set(all.map { $0.id })
    }

    /// Только выделить клипы с указателя и правее (вместе со связанными)
    func selectRight(allTracks: Bool) {
        guard let all = rightWithLinked(allTracks: allTracks), let first = all.first else { return }
        selection = first.id
        extra = Set(all.dropFirst().map { $0.id })
        bulkSel = Set(all.map { $0.id })
    }

    func copyRight(allTracks: Bool) {
        guard let all = rightWithLinked(allTracks: allTracks), let first = all.first else { return }
        selection = first.id
        extra = Set(all.dropFirst().map { $0.id })
        clipboardWhole = allTracks
        clipboard = all
        bulkSel = Set(all.map { $0.id })
    }

    /// То же, но скопированное сразу убирается со стола (без сдвига остального)
    func cutRight(allTracks: Bool) {
        guard let doomed = rightWithLinked(allTracks: allTracks) else { return }
        clipboardWhole = allTracks
        clipboard = doomed
        checkpoint()
        let ids = Set(doomed.map { $0.id })
        project.clips.removeAll { ids.contains($0.id) }
        selection = nil
    }

    func cutSelection() {
        guard selection != nil else { return }
        if selLocked() { return }
        copySelection()
        deleteSelected()
    }

    /// Вставляет скопированное так, что самый левый клип встаёт на указатель; дорожки сохраняются
    /// Дорожка, выбранная щелчком по её названию или по пустому месту: туда пойдёт вставка
    @Published var activeTrack: Int?
    /// Горячие клавиши окна: ⌘N и ⌘F просят панель проекта показать вопрос о новом проекте и окно вывода
    @Published var newRequest = 0
    @Published var exportRequest = 0
    /// Дорожки, добавленные к выбору ⇧-щелчком (вместе с activeTrack): их выводит «Вывод выбранных дорожек»
    @Published var extraTracks: Set<Int> = []
    /// Щелчок по дорожке: обычный выбирает одну, с ⇧ — добавляет или убирает из выбора
    func pickTrack(_ t: Int, add: Bool) {
        if add, selection == nil, let a = activeTrack {
            if t == a { if let n = extraTracks.min() { activeTrack = n; extraTracks.remove(n) } }
            else if extraTracks.contains(t) { extraTracks.remove(t) } else { extraTracks.insert(t) }
            return
        }
        if add, selection != nil {
            // выбран клип: его дорожки уже подсвечены — ⇧-щелчок добавляет к ним эту, выбор клипов снимается
            let tr = Set(expandedSelection().map { $0.track }).union([t])
            selection = nil
            let first = tr.contains(t) && tr.count > 1 ? (tr.subtracting([t]).min() ?? t) : t
            activeTrack = first
            extraTracks = tr.subtracting([first])
            return
        }
        selection = nil; extraTracks = []; activeTrack = t
    }
    /// Время под мышью над дорожками (nil — мышь не над дорожками): двойной щелчок по клипу или дорожке ставит сюда маркер
    var hoverTime: Double?
    func markerToHover() {
        guard let t = hoverTime else { return }
        endSkim()
        playhead = min(max(0, t), max(0, total))
    }
    /// Дорожка, подсвеченная как выбранная: выбранная щелчком, а если выбран клип — его дорожка
    var litTrack: Int? { activeTrack ?? selected?.track }
    func isLit(_ t: Int) -> Bool { litTrack == t || (selection == nil && extraTracks.contains(t)) }

    /// Скопированное с дорожками, перенесёнными на выбранную дорожку (если она того же вида — видео/звук)
    /// Раскладка буфера по дорожкам: видео — от выбранной видеодорожки вверх, звук — от выбранной звуковой дальше (A1 → A2 …);
    /// если выбрана дорожка только одного вида, другая часть встаёт на свои дорожки; ничего не выбрано — всё на свои.
    /// Возвращает клипы с номерами дорожек для числа дорожек (v, a) после добавления недостающих; nil — больше восьми не добавить
    private func pastePlan(selTrack: Int?) -> (items: [MClip], v: Int, a: Int)? {
        let cv = clipboardVideoCount
        func vOrd(_ c: MClip) -> Int? { c.track < cv ? c.track : nil }
        func aOrd(_ c: MClip) -> Int? { c.track >= cv ? c.track - cv : nil }
        let selV = selTrack.flatMap { MTracks.isVideo($0) ? $0 : nil }
        let selA = selTrack.flatMap { MTracks.isVideo($0) ? nil : $0 - MTracks.video }
        let vs = clipboard.compactMap(vOrd), aus = clipboard.compactMap(aOrd)
        let vLo = vs.min() ?? 0, aLo = aus.min() ?? 0
        func newV(_ o: Int) -> Int { selV.map { $0 + (o - vLo) } ?? o }
        func newA(_ o: Int) -> Int { selA.map { $0 + (o - aLo) } ?? o }
        let needV = max(MTracks.video, (vs.map(newV).max() ?? -1) + 1)
        let needA = max(MTracks.audio, (aus.map(newA).max() ?? -1) + 1)
        if needV > MTracks.maxVideo || needA > MTracks.maxAudio {
            message = T("Вставка не выполнена: не хватает дорожек (видео — до 10, звук — до 8).")
            return nil
        }
        let items = clipboard.map { c -> MClip in
            var d = c
            if let o = vOrd(c) { d.track = newV(o) } else if let o = aOrd(c) { d.track = needV + newA(o) }
            return d
        }
        return (items, needV, needA)
    }

    /// Освобождает место длиной len с момента at на дорожках tracks: всё, что правее (вместе со связанными), сдвигается вправо.
    /// Клипы никогда не режутся: вызывающий ставит at в готовый промежуток или в стык. inserted — вставляемый клип: у первого клипа справа
    /// с переходом остаётся нахлёст на длину перехода (с прилипанием и без)
    /// Всё, что едет при раздвижке: клипы этих дорожек от места раздвижки, связанные с ними (даже начинающиеся левее) и всё, что правее связанных
    /// на их дорожках; связи тех, кто так попал, тоже берутся — до устойчивого набора
    func rippleSet(tracks: Set<Int>, from: Double, skip: Set<UUID> = []) -> Set<UUID> {
        var moved = Set(project.clips.filter { !skip.contains($0.id) && tracks.contains($0.track) && $0.start >= from - 0.001 }.map { $0.id })
        for _ in 0..<12 {
            let links = Set(project.clips.filter { moved.contains($0.id) }.compactMap { $0.linkID })
            var add = Set<UUID>()
            for c in project.clips where !skip.contains(c.id) && !moved.contains(c.id) && c.linkID != nil && links.contains(c.linkID!) {
                add.insert(c.id)
                for q in project.clips where !skip.contains(q.id) && q.track == c.track && q.start >= c.start - 0.001 { add.insert(q.id) }
            }
            if add.isEmpty { break }
            moved.formUnion(add)
        }
        return moved
    }

    func makeRoom(tracks: Set<Int>, at: Double, len: Double, excluding skip: Set<UUID> = [], minimal: Bool = false, inserted: MClip? = nil, pushFrom: Double? = nil) {
        // вставка в начале клипа или между клипами: всё, что правее, раздвигается, чтобы освободить место
        let busy = project.clips.contains { !skip.contains($0.id) && tracks.contains($0.track) && $0.start < at + len - 0.001 && $0.end > at + 0.001 }
        if busy {
            let from = pushFrom ?? at
            let moved = rippleSet(tracks: tracks, from: from, skip: skip)
            // minimal: правое едет ровно до конца вставляемого (если между ними был промежуток, он «съедается»), а не на всю длину
            var d = len
            if minimal, let first = project.clips.filter({ moved.contains($0.id) && tracks.contains($0.track) }).min(by: { $0.start < $1.start }) {
                var keep = 0.0
                if let x = inserted, x.isVisual, x.kind != .title, first.isVisual, first.kind != .title, first.transition != .none {
                    let k = min(3.0, first.transitionDur ?? 0.6, x.duration - 0.1, first.duration / 2)
                    if k >= 0.1 { keep = k }
                }
                d = max(0, at + len - first.start - keep)
            }
            if d > 0.0005 { for k in project.clips.indices where moved.contains(project.clips[k].id) { project.clips[k].start += d } }
        }
    }

    func paste() {
        guard !clipboard.isEmpty else { return }
        // после «Выделить всё», «… правее» и копирования правее вставка идёт на указатель, а не за выделенным клипом
        let atPlayhead = !bulkSel.isEmpty && Set(selectedIDs) == bulkSel
        let selTrack = activeTrack ?? (atPlayhead ? nil : selected?.track)
        guard let plan = pastePlan(selTrack: selTrack) else { return }
        func lockedName(_ t: Int) -> Bool {
            (project.lockTracks ?? []).contains(t < plan.v ? "V\(t + 1)" : "A\(t - plan.v + 1)")
        }
        if plan.items.contains(where: { lockedName($0.track) }) { warnPasteLocked(); return }
        checkpoint()
        // недостающие дорожки добавляются пустыми (видео — сверху, звук — снизу)
        if plan.v > MTracks.video || plan.a > MTracks.audio {
            var p = project
            let addV = plan.v - MTracks.video
            if addV > 0 { for i in p.clips.indices where p.clips[i].track >= MTracks.video { p.clips[i].track += addV } }
            if let t = activeTrack, addV > 0, t >= MTracks.video { activeTrack = t + addV }
            p.vTracks = plan.v; p.aTracks = plan.a
            project = p
        }
        let items = plan.items
        let base = items.map { $0.start }.min() ?? 0
        // группа раздвигает свою дорожку (или дорожки) на свою ширину, а скопированный «весь монтаж» — все дорожки
        // вставка на несколько дорожек раздвигает весь монтаж (все дорожки без замка), на одну — только эту дорожку
        let own = Set(items.map { $0.track })
        let tracks = (clipboardWhole || own.count > 1) ? Set((0..<MTracks.count).filter { !trackLocked($0) }) : own
        let len = items.map { $0.end - base }.max() ?? 0
        // выбран клип — вставляем сразу за ним; выбрана дорожка или ничего — на место указателя
        // вставка только между клипами: если место внутри клипа, берётся ближайший стык (клипы не режутся)
        if !clipboardWhole {
            // выбран клип — сразу за ним; иначе на маркер: к ближайшему концу клипа под маркером (одна дорожка), всё правее — по общим законам
            let at: Double
            if activeTrack == nil && !atPlayhead, let sc = selected { at = sc.end }
            else if own.count == 1, let t = own.first { at = insertSpot(track: t, near: max(0, playhead))?.at ?? max(0, playhead) }
            else { at = pasteSpot(near: max(0, playhead), tracks: tracks).place }
            let before = project
            let made = placeCopies(items, at: at, base: base).map { $0.1 }
            if !settleInserted(Set(made), before: before) { dropCheckpoint(); warnPasteLocked(); return }
            selection = made.first
            extra = Set(made.dropFirst())
            bulkSel = []
            return
        }
        let spot = pasteSpot(near: (activeTrack == nil && !atPlayhead ? selected?.end : nil) ?? max(0, playhead), tracks: tracks)
        if roomTouchesLocked(tracks: tracks, at: spot.at) { dropCheckpoint(); warnPasteLocked(); return }
        makeRoom(tracks: tracks, at: spot.at, len: len + (spot.place - spot.at), excluding: spot.hosts, minimal: !clipboardWhole && tracks.count == 1,
                 inserted: items.filter { $0.isVisual }.max(by: { $0.end < $1.end }))
        let made = placeCopies(items, at: spot.place, base: base).map { $0.1 }
        let followers = snap ? pasteFollowers(made: Set(made)) : []
        if snap { pullIntoLeft(made: Set(made), tracks: tracks, followers: followers, rigid: clipboardWhole || tracks.count > 1) }
        selection = made.first
        extra = Set(made.dropFirst())
        bulkSel = []
    }

    /// Прилипание: вставленный клип с переходом, оказавшийся в стыке вплотную к левому клипу, втягивается в него на длину перехода;
    /// вместе с ним на столько же влево едет всё, что от него правее (вставка целиком и сдвинутое за ней), на тех же дорожках и у связанных
    /// Клипы с переходом, которые вставка отодвинула и которые стоят ровно в конце вставленного на своей дорожке (в том же времени):
    /// пары «клип — вставленный клип слева от него»
    private func pasteFollowers(made: Set<UUID>) -> [(UUID, UUID)] {
        var out: [(UUID, UUID)] = []
        for t in Set(project.clips.filter { made.contains($0.id) }.map { $0.track }) {
            guard let last = project.clips.filter({ made.contains($0.id) && $0.track == t && $0.isVisual }).max(by: { $0.end < $1.end }) else { continue }
            for c in project.clips where !made.contains(c.id) && c.track == t && c.isVisual && c.kind != .title && c.transition != .none && abs(c.start - last.end) < 0.001 {
                out.append((c.id, last.id))
            }
        }
        return out
    }

    private func pullIntoLeft(made: Set<UUID>, tracks: Set<Int>, followers: [(UUID, UUID)] = [], rigid: Bool = false) {
        defer { pullFollowers(followers, tracks: tracks, rigid: rigid) }
        guard let c = project.clips.filter({ made.contains($0.id) && $0.isVisual && $0.kind != .title && $0.transition != .none }).min(by: { $0.start < $1.start }),
              !project.clips.contains(where: { made.contains($0.id) && $0.track == c.track && $0.start < c.start - 0.001 }),
              let a = project.clips.filter({ !made.contains($0.id) && $0.track == c.track && $0.isVisual && $0.start < c.start - 0.001 && abs($0.end - c.start) < 0.05 })
                .max(by: { $0.start < $1.start }) else { return }
        var d = min(3.0, c.transitionDur ?? 0.6, a.duration - 0.1, c.duration / 2)
        guard d >= 0.1 else { return }
        var move = Set(project.clips.filter { tracks.contains($0.track) && $0.start >= c.start - 0.001 }.map { $0.id })
        let links = Set(project.clips.filter { move.contains($0.id) }.compactMap { $0.linkID })
        for x in project.clips where x.linkID != nil && links.contains(x.linkID!) && x.start >= c.start - 0.001 { move.insert(x.id) }
        // на других дорожках клипы не заезжают левее конца того, что остаётся слева от них
        for t in Set(project.clips.filter { move.contains($0.id) }.map { $0.track }) where t != c.track {
            guard let lo = project.clips.filter({ move.contains($0.id) && $0.track == t }).map({ $0.start }).min() else { continue }
            let leftEnd = project.clips.filter { !move.contains($0.id) && $0.track == t && $0.end <= lo + 0.001 }.map { $0.end }.max() ?? 0
            d = min(d, max(0, lo - leftEnd))
        }
        guard d >= 0.1 else { return }
        for i in project.clips.indices where move.contains(project.clips[i].id) { project.clips[i].start = max(0, project.clips[i].start - d) }
    }

    /// Отъехавшие вставкой клипы с переходом втягиваются в левый (вставленный) клип. При вставке нескольких дорожек (в том числе всего монтажа) он остаётся жёстким: всё правее стыка на всех затронутых
    /// дорожках (и связанное) едет на одно и то же расстояние — наименьшее из переходов втягиваемых клипов, не глубже места на других дорожках
    private func pullFollowers(_ pairs: [(UUID, UUID)], tracks: Set<Int>, rigid: Bool) {
        if !rigid {
            // вставка одной дорожки: каждый втягивается на свою длину перехода и тянет за собой правое на своей дорожке (и у связанных)
            for (id, lid) in pairs {
                guard let c = clip(id), let l = clip(lid), abs(c.start - l.end) < 0.05 else { continue }
                let d = min(3.0, c.transitionDur ?? 0.6, l.duration - 0.1, c.duration / 2)
                if d >= 0.1 { shiftTail(c, by: -d) }
            }
            return
        }
        let cs: [(MClip, MClip)] = pairs.compactMap { id, lid in
            guard let c = clip(id), let l = clip(lid), abs(c.start - l.end) < 0.05 else { return nil }
            return (c, l)
        }
        guard !cs.isEmpty else { return }
        var d = cs.map { min(3.0, $0.0.transitionDur ?? 0.6, $0.1.duration - 0.1, $0.0.duration / 2) }.min() ?? 0
        let from = (cs.map { $0.0.start }.min() ?? 0) - 0.001
        var move = Set(project.clips.filter { tracks.contains($0.track) && $0.start >= from }.map { $0.id })
        let links = Set(project.clips.filter { move.contains($0.id) }.compactMap { $0.linkID })
        for x in project.clips where x.linkID != nil && links.contains(x.linkID!) && x.start >= from { move.insert(x.id) }
        let own = Set(cs.map { $0.0.track })
        // на других дорожках клипы не заезжают левее конца того, что остаётся слева от них
        for t in Set(project.clips.filter { move.contains($0.id) }.map { $0.track }) where !own.contains(t) {
            guard let lo = project.clips.filter({ move.contains($0.id) && $0.track == t }).map({ $0.start }).min() else { continue }
            let leftEnd = project.clips.filter { !move.contains($0.id) && $0.track == t && $0.end <= lo + 0.001 }.map { $0.end }.max() ?? 0
            d = min(d, max(0, lo - leftEnd))
        }
        guard d >= 0.1 else { return }
        for i in project.clips.indices where move.contains(project.clips[i].id) { project.clips[i].start = max(0, project.clips[i].start - d) }
    }

    /// Раздвижка заденет закрытую дорожку: клип, который поедет вправо, связан с клипом на дорожке с замком
    private func roomTouchesLocked(tracks: Set<Int>, at: Double) -> Bool {
        let set = rippleSet(tracks: tracks, from: at)
        return project.clips.contains { set.contains($0.id) && trackLocked($0.track) }
    }

    func warnPasteLocked() { message = T("Вставка не выполнена: часть клипов попадает на дорожку, закрытую замком. Снимите замок (значок у названия дорожки).") }

    /// Куда вставлять: ближайший к t обычный стык между клипами на этих дорожках (клипы не режутся). at — стык; place — где встанет начало вставки:
    /// если стык — это начало клипа с переходом, заезжающего на левый, вставка идёт после левого (place — его конец), а hosts — левые клипы,
    /// которые при раздвижке остаются на месте
    func pasteSpot(near t: Double, tracks: Set<Int>) -> (at: Double, place: Double, hosts: Set<UUID>) {
        let cl = project.clips.filter { tracks.contains($0.track) }
        func containing(_ x: Double) -> [MClip] { cl.filter { $0.start < x - 0.001 && $0.end > x + 0.001 } }
        // клип, внутри которого точка лишь потому, что следующий клип этой дорожки начинается ровно в ней (переход)
        func hosted(_ x: Double) -> [MClip]? {
            let inn = containing(x)
            return inn.allSatisfy({ h in cl.contains { $0.id != h.id && $0.track == h.track && abs($0.start - x) < 0.001 } }) ? inn : nil
        }
        var x = t
        if hosted(t) == nil {
            let cands = ([0.0] + cl.flatMap { [$0.start, $0.end] }).filter { hosted($0) != nil }
            x = cands.min(by: { abs($0 - t) < abs($1 - t) }) ?? t
        }
        let hosts = hosted(x) ?? []
        let place = max(x, hosts.map { $0.end }.max() ?? x)
        return (x, place, Set(hosts.map { $0.id }))
    }

    /// Кладёт копии клипов (новые id, связки — новые) в то же взаимное положение, в том числе с нахлёстами переходов; все свойства, включая
    /// переходы, сохраняются — меняется только место. Место под группу вызывающий освобождает заранее (makeRoom).
    /// Возвращает пары «старый id — новый id» в порядке по началу
    @discardableResult
    private func placeCopies(_ items: [MClip], at: Double, base: Double) -> [(UUID, UUID)] {
        var newLinks: [UUID: UUID] = [:]
        var out: [(UUID, UUID)] = []
        for c in items.sorted(by: { $0.start < $1.start }) {
            var d = c
            d.id = UUID()
            if let l = c.linkID {
                if newLinks[l] == nil { newLinks[l] = UUID() }
                d.linkID = newLinks[l]
            }
            d.start = max(0, at + (c.start - base))
            project.clips.append(d)
            out.append((c.id, d.id))
        }
        return out
    }

    func clearAll() {
        checkpoint()
        project.clips = []
        selection = nil
    }

    // MARK: привязка

    func snapped(_ t: Double, excluding: UUID?) -> Double {
        guard snap else { return t }
        var best = t
        var bestD = 9.0 / max(pps, 1)
        var cands: [Double] = [0, playhead]
        // не прилипаем к тому, что едет вместе с клипом (связанные и выделенные)
        var ex = Set<UUID>()
        if let e = excluding { ex.insert(e); for c in companions(of: e) { ex.insert(c.id) } }
        // во время перетаскивания — по положению клипов до его начала: сдвинутые вслед клипы не должны цепляться сами за себя
        for c in (dragBase?.clips ?? project.clips) where !ex.contains(c.id) { cands += [c.start, c.end] }
        for x in cands where abs(x - t) < bestD { best = x; bestD = abs(x - t) }
        return best
    }

    /// Клипы дорожки, которые попадают в отрезок [s, e)
    private func overlapping(_ track: Int, _ s: Double, _ e: Double, excluding id: UUID, also: Set<UUID> = []) -> [MClip] {
        project.clips.filter { $0.id != id && !also.contains($0.id) && $0.track == track && $0.start < e - 0.001 && $0.end > s + 0.001 }
    }

    /// Ближайшее к желаемому место на дорожке, где клип не наезжает на другие (nil — места нет)
    private func settle(_ start: Double, dur: Double, track: Int, id: UUID, also: Set<UUID> = []) -> Double? {
        var s = max(0, start)
        for _ in 0..<8 {
            let o = overlapping(track, s, s + dur, excluding: id, also: also)
            if o.isEmpty { return s }
            let after = o.map { $0.end }.max() ?? s
            let before = (o.map { $0.start }.min() ?? s) - dur
            s = (before >= 0 && abs(before - start) < abs(after - start)) ? before : after
        }
        return nil
    }

    /// Перенос клипа; дорожка меняется только на подходящую по типу. Клипы на одной дорожке не наезжают друг на друга
    /// Состояние проекта в начале перетаскивания: каждый шаг считается от него, поэтому раздвижку можно «отмотать» назад
    var dragBase: MProject?
    /// Одиночный щелчок по столу выполняется с задержкой на время двойного щелчка: если пришёл второй щелчок (пуск или пауза),
    /// первый ничего не выбирает. Второй щелчок двойного сам ничего не делает
    private var tapWork: DispatchWorkItem?
    func deferTap(_ f: @escaping () -> Void) {
        tapWork?.cancel(); tapWork = nil
        if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { return }
        let w = DispatchWorkItem { [weak self] in self?.tapWork = nil; f() }
        tapWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.3), execute: w)
    }
    func cancelTap() { tapWork?.cancel(); tapWork = nil }
    /// Проигрывание запущено двойным щелчком по столу: при слежении за маркером стол не прыгает (маркер остаётся там, где был на экране)
    var followKeepOffset = false
    /// Пауза двойным щелчком по столу: куда встать маркеру (плеер встаёт туда же, а не там, где его застала пауза)
    var stopAt: Double?
    /// Маркер на заданное время (снятое в момент щелчка)
    func markerTo(_ t: Double?) {
        guard let t = t else { return }
        endSkim()
        playhead = min(max(0, t), max(0, total))
    }

    func beginDrag() { cancelTap(); dragBase = project; dragGrab = 0; dragLastDT = 0; dragVisited = false; dragTouched = [:]; dragSticky = [:]; dragCancelled = false }
    /// Клип в этом перетаскивании уже побывал на другой дорожке: вернувшись на родную, он больше не упирается в соседей, а встаёт перед/после них (они раздвигаются)
    var dragVisited = false
    /// Где клип схвачен мышью: время от его начала до точки захвата (на другой дорожке место определяет указатель, а не край клипа)
    var dragGrab = 0.0
    /// С прилипанием: клипы, которые коснулись двигаемого по ходу перетаскивания (к кому и с каким нахлёстом): они едут за ним влево до конца перетаскивания
    var dragTouched: [UUID: (UUID, Double)] = [:]
    /// Что двигалось на последнем шаге перетаскивания (для втягивания переходов после отпускания)
    var dragMoving: Set<UUID> = []
    var dragGrabbedID: UUID?
    /// Мышь остановилась при переносе на другую дорожку (кнопка ещё зажата): через долю секунды стол показывает, как всё встанет
    /// после отпускания (окончательная раскладка и переходы), но ничего не фиксирует — следующий шаг считается от исходного положения
    private var finalPreviewWork: DispatchWorkItem?
    private var finalPreviewShown = false
    private var finalPreviewAnchor: (start: Double, track: Int)?
    private func scheduleFinalPreview() {
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, let b = self.dragBase, self.dragLastDT != 0, !self.dragMoving.isEmpty else { return }
            let moved = self.dragMoving
            self.finishForeignMove(moved, base: b, grabbed: self.dragGrabbedID)
            if self.snap { self.settleForeignTransitions(moved) }
            self.finalPreviewShown = true
        }
        finalPreviewWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
    /// Без прилипания: отодвинутые клипы (самое правое место) и дорожка двигаемого, на которой их отодвинули
    var dragSticky: [UUID: (start: Double, tag: Int)] = [:]
    /// Esc во время перетаскивания: в окне просмотра рамка возвращается, на столе — всё как было в начале перетаскивания
    var frameDragging = false
    var frameDragCancelled = false
    var dragCancelled = false
    @Published var escTick = 0
    func cancelCurrentDrag() -> Bool {
        if frameDragging { frameDragCancelled = true; frameDragging = false; escTick += 1; return true }
        if let b = dragBase {
            finalPreviewWork?.cancel(); finalPreviewWork = nil; finalPreviewShown = false; finalPreviewAnchor = nil
            project = b
            dragCancelled = true
            dragBase = nil; dragLast = nil; dragRefresh = nil
            scrubTime = nil
            requestFrame(delay: 0)
            return true
        }
        return false
    }
    func endDrag() {
        finalPreviewWork?.cancel(); finalPreviewWork = nil; finalPreviewShown = false; finalPreviewAnchor = nil
        let wasForeign = dragBase != nil && dragLastDT != 0
        let moved = dragMoving, base0 = dragBase, grabbed = dragGrabbedID
        dragBase = nil; dragLast = nil; dragRefresh = nil; dragLastDT = 0; dragMoving = []; dragGrabbedID = nil
        // перенос на другую дорожку закончен: всё пересчитывается заново от положения до перетаскивания по правилам, затем
        // с прилипанием переходы входят во вставку — первый клип группы с переходом заезжает на левого соседа, а раздвинутый клип
        // с переходом, вставший вплотную за группой, — на её последний клип (с тем, что за ним)
        if wasForeign, let b = base0 {
            finishForeignMove(moved, base: b, grabbed: grabbed)
            if snap { settleForeignTransitions(moved) }
        }
        if total > 0.05, playheadStore > total + 0.001 { playhead = total }
        if dragEngineDirty { dragEngineDirty = false; updateEngine() }      // последний шаг перетаскивания — сразу
    }
    /// Ползунок, который двигает клипы (длительность перехода): пока его тянут, сборка — как при перетаскивании, не чаще 4 раз в секунду
    var gestureHold = false
    func beginGesture() {
        guard !gestureHold else { return }
        gestureHold = true
        checkpoint()                          // одна точка отмены на всё движение ползунка
    }
    func endGesture() {
        gestureHold = false
        if dragEngineDirty { dragEngineDirty = false; updateEngine() }
    }
    /// Сборка плеера во время перетаскивания — не чаще 4 раз в секунду
    private var dragEngineDirty = false       // есть правка, ещё не попавшая в сборку
    private var dragEngineTimer = false       // ждёт таймер
    private var dragEngineAt = Date.distantPast
    private func dragEngineUpdate() {
        dragEngineDirty = true
        guard !dragEngineTimer else { return }
        dragEngineTimer = true
        let wait = max(0, 0.25 - Date().timeIntervalSince(dragEngineAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self = self else { return }
            self.dragEngineTimer = false
            guard self.dragEngineDirty else { return }
            self.dragEngineDirty = false
            self.dragEngineAt = Date()
            self.updateEngine()
        }
    }
    /// На сколько дорожек клип был сдвинут по вертикали на прошлом шаге перетаскивания
    var dragLastDT = 0
    /// Файл, по которому надо поставить кадр проекта, как только станет известен его размер
    var _pendingSize: String?

    // Перетаскивание у края стола: стол сам прокручивается, а клип продолжает ехать, даже когда мышь стоит на месте
    var dragLast: (w: CGFloat, h: CGFloat, scroll: CGFloat)?      // последний сдвиг мыши с начала перетаскивания и положение прокрутки в тот момент
    var dragRefresh: ((CGFloat, CGFloat) -> Void)?                // пересчёт шага перетаскивания по новому сдвигу
    var scrollXNow: (() -> CGFloat)?
    func noteDrag(_ w: CGFloat, _ h: CGFloat, _ step: @escaping (CGFloat, CGFloat) -> Void) {
        dragLast = (w, h, scrollXNow?() ?? 0)
        dragRefresh = step
    }

    /// Двигает клип (со связанными и со всеми выбранными вместе с ним). Клипы, которым он мешает, едут вперёд
    /// вместе со всем, что дальше на дорожке; начало клипа в левой половине другого клипа ставит его перед ним, в правой — после
    func move(_ id: UUID, start: Double, track: Int) {
        // мелкое движение мыши (дрожание руки, несколько точек) показ «как встанет» не сбивает и его ожидание не начинает заново
        let small = finalPreviewAnchor.map { $0.track == track && abs($0.start - start) * max(pps, 0.0001) < 6 } ?? false
        if small && finalPreviewShown { return }
        if !small { finalPreviewWork?.cancel(); finalPreviewWork = nil; finalPreviewShown = false; finalPreviewAnchor = nil }
        var p = dragBase ?? project
        let base = p       // состояние в начале перетаскивания: каждый шаг считается от него, нахлёсты переходов «помнятся» по нему
        guard let c = p.clips.first(where: { $0.id == id }) else { return }
        let okTrack = c.isVisual ? MTracks.isVideo(track) : !MTracks.isVideo(track)
        let others = companions(of: id).map { $0.id }
        let moving = Set(others + [id])
        // по вертикали вместе с ним сдвигаются все двигаемые клипы того же вида (видео или звук) на столько же дорожек;
        // мышь ушла на дорожки другого вида (видео ниже V1, звук выше A1) — клип остаётся на крайней дорожке своего вида, а не выскакивает назад
        let edgeTrack = c.isVisual ? 0 : MTracks.video
        var dT = (okTrack ? track : edgeTrack) - c.track
        let sameKind = p.clips.filter { moving.contains($0.id) && $0.isVisual == c.isVisual }
        let kindRange = c.isVisual ? MTracks.videoTracks : MTracks.audioTracks
        while dT != 0 && !sameKind.allSatisfy({ kindRange.contains($0.track + dT) }) { dT += dT > 0 ? -1 : 1 }
        if isLocked(c) || companions(of: id).contains(where: { isLocked($0) }) || (dT != 0 && sameKind.contains { trackLocked($0.track + dT) }) { return }
        var want = max(0, start)
        if !others.isEmpty {
            let lowest = p.clips.filter { moving.contains($0.id) }.map { $0.start }.min() ?? 0
            want = max(start, c.start - lowest)
        }
        var delta = want - c.start

        // Перенос на другую дорожку — только на свободное место: если там что-то лежит, клип остаётся на своей дорожке (двигается только по времени)
        func busy(_ dt: Int) -> Bool {
            sameKind.contains { m in
                let s = m.start + delta, e = s + m.duration
                return p.clips.contains { q in !moving.contains(q.id) && q.track == m.track + dt && q.start < e - 0.001 && q.end > s + 0.001 }
            }
        }
        // занято — клип остаётся там, где был на прошлом шаге (если там свободно), иначе на своей дорожке
        // клип опущен на разрез между двумя клипами другой дорожки (в пределах нескольких точек экрана; переход тоже разрез) —
        // встаёт в разрез, а всё правее на той дорожке раздвигается (resolvePush)
        var cutInsert = false
        if dT != 0 && busy(dT) {
            let tr2 = c.track + dT
            let s0 = c.start + delta
            let ptr = s0 + min(max(0, dragGrab), c.duration)       // время под указателем
            let onT = p.clips.filter { !moving.contains($0.id) && $0.track == tr2 }
            // группа (выделенные и связанные) встаёт одним куском: место вставки — для её левого края на этой дорожке, а не для начала схваченного клипа
            let gOn = sameKind.filter { $0.track == c.track }
            let gFirst = gOn.min(by: { $0.start < $1.start }) ?? c
            let gLo = gFirst.start + delta
            // место вставки — промежуток (или стык) этой дорожки, ближайший к указателю. Промежутки: до первого клипа, между соседями
            // (у стыка с переходом — точка на конце левого клипа: правый клип с переходом уходит за вставку, левый остаётся), после последнего.
            // Левый край группы встаёт в этот промежуток: если он уже там — где есть, иначе к ближайшему краю промежутка
            var hit: Double? = nil
            var bestD = Double.infinity
            let srt = onT.sorted { $0.start < $1.start }
            var runEnd = 0.0                       // правый край всего, что левее очередного клипа
            func consider(_ lo: Double, _ hi: Double) {
                let d = ptr < lo ? lo - ptr : (ptr > hi ? ptr - hi : 0)
                if d < bestD - 0.0001 { bestD = d; hit = min(max(gLo, lo), hi) }
            }
            for r in srt {
                if r.start >= runEnd - 0.001 { consider(runEnd, r.start) } else { consider(runEnd, runEnd) }
                runEnd = max(runEnd, r.end)
            }
            consider(runEnd, .infinity)
            if let pt = hit {
                // связанные едут синхронно; вставка — только если им не мешает ничего на закрытых (нераздвигаемых) дорожках
                let nd = delta + pt - gLo
                let sk = Set(sameKind.map { $0.id })
                let blocked = p.clips.contains { m in
                    guard moving.contains(m.id) else { return false }
                    let t = sk.contains(m.id) ? m.track + dT : m.track
                    guard trackLocked(t) else { return false }
                    let st = m.start + nd, en = st + m.duration
                    return p.clips.contains { q in !moving.contains(q.id) && q.track == t && q.start < en - 0.001 && q.end > st + 0.001 }
                }
                if !blocked { delta = nd; cutInsert = true }
            }
        }
        if dT != 0 && !cutInsert && busy(dT) {
            let last = dragLastDT
            dT = (last != 0 && sameKind.allSatisfy({ kindRange.contains($0.track + last) && !trackLocked($0.track + last) }) && !busy(last)) ? last : 0
        }
        dragLastDT = dT
        // «обошёл соседа»: пока клип на другой дорожке, его начало ушло за начало клипа родной дорожки (простое задевание соседней дорожки не в счёт)
        if dT != 0, !dragVisited {
            let ns0 = c.start + delta
            if p.clips.contains(where: { !moving.contains($0.id) && $0.track == c.track && ($0.start < c.start - 0.001) != ($0.start < ns0 - 0.001) }) { dragVisited = true }
        }
        let hop = dragVisited && dT == 0

        /// На сколько клип с переходом может заехать на левого соседа: нахлёст, который уже был, — всегда; новый — на длину перехода
        func allowedOverlap(_ m: MClip, _ l: MClip) -> Double {
            guard transitionLength(of: m, in: p) != nil else { return 0 }
            return transitionRoom(m, over: l, ov0: max(0, l.end - m.start), in: p)
        }
        func leftNeighbor(_ m: MClip, _ ex: Set<UUID>) -> MClip? {
            p.clips.filter { !ex.contains($0.id) && $0.track == m.track && $0.start < m.start - 0.001 }.max(by: { $0.start < $1.start })
        }

        // прилипание: клип с переходом (любой из двигаемых), поставленный у конца левого соседа, сам заезжает на него на длину перехода
        // (уже бывший нахлёст — тот же); преграды важнее — они проверяются ниже
        if snap, c.kind != .title {
            let thr = 9.0 / max(pps, 1)
            var best: (adj: Double, main: Bool)? = nil
            for m in p.clips where moving.contains(m.id) && m.isVisual && m.kind != .title && m.transition != .none {
                // на чужой дорожке левый сосед — тот, что лежит на дорожке назначения; прежнего нахлёста там нет
                let tm = m.isVisual == c.isVisual ? m.track + dT : m.track
                guard let l = p.clips.filter({ !moving.contains($0.id) && $0.track == tm && $0.start < m.start + (dT == 0 ? 0 : delta) - 0.001 }).max(by: { $0.start < $1.start }) else { continue }
                let ov0 = dT == 0 ? max(0, l.end - m.start) : 0
                // на чужой дорожке нахлёст «бывшим» быть не может (он считался бы по положению на родной дорожке) — только длина перехода
                let d = dT != 0 ? transitionRoom(m, over: l, in: p) : (ov0 > 0.001 ? ov0 : allowedOverlap(m, l))
                let s = m.start + delta
                guard d > 0.001, s >= l.end - d - thr, s <= l.end + thr else { continue }
                let adj = (l.end - d) - s
                let main = m.id == id
                if let b = best, b.main || (!main && abs(b.adj) <= abs(adj)) { continue }
                best = (adj, main)
            }
            if let b = best { delta += b.adj }
        }

        // влево: двигаемое (со связанными) едет до первой преграды любого из них. Перенос на другую дорожку — это вставка:
        // группа встаёт куда принесли целиком, а мешающее на всех её дорожках раздвигается (ниже), упоров нет
        if delta < 0 && !hop && dT == 0 {
            for m in p.clips where moving.contains(m.id) {
                let lim = leftNeighbor(m, moving).map { $0.end - allowedOverlap(m, $0) } ?? 0
                delta = max(delta, min(0, lim - m.start))
            }
        }
        if let lo = p.clips.filter({ moving.contains($0.id) }).map({ $0.start }).min() { delta = max(delta, -lo) }
        // вернулся на родную дорожку после другой: начало внутри чужого клипа — к ближайшему его краю (левая половина — перед ним, правая — после)
        if hop {
            // у группы — по её левому краю на этой дорожке
            let loG = p.clips.filter { moving.contains($0.id) && $0.track == c.track }.map { $0.start }.min() ?? c.start
            let s0 = max(0, loG + delta)
            if let q = p.clips.first(where: { !moving.contains($0.id) && $0.track == c.track && $0.start - 0.002 <= s0 && $0.end > s0 + 0.001 }) {      // начало внутри соседа, в том числе точно на его краю (магнит прилипания)
                // с какой стороны пришёл, на ту и встаёт: шёл справа налево — перед ним (сосед отодвигается), слева направо — после него (сосед не сдвигается)
                delta = (loG < q.start ? q.end : q.start) - loG
            }
        }

        for k in p.clips.indices where moving.contains(p.clips[k].id) {
            p.clips[k].start = max(0, p.clips[k].start + delta)
            if p.clips[k].isVisual == c.isVisual { p.clips[k].track += dT }
        }
        if dT != 0 { alignGroupToCuts(&p, moving) }
        var pre: [UUID: MClip] = [:]
        for q in base.clips { pre[q.id] = q }
        let tagNow = c.track + dT
        // с прилипанием за двигаемым влево едет прилипшее к нему справа (и то, что коснулось его по ходу перетаскивания),
        // каждая цепочка — до своей преграды; связанные с ними — вместе с ними
        if snap, dT == 0, !hop, c.kind != .title {
            pullLeft(&p, pre: pre, pullers: moving, extra: dragTouched.filter { moving.contains($0.value.0) }, fixed: moving)
        }
        // с прилипанием уход на другую дорожку для родной дорожки — как удаление: прилипшее к ушедшим клипам (вплотную или переходом)
        // едет влево до своей преграды, со связанными; после зазора — не трогается. Считается каждый шаг заново от исходного положения:
        // вернул клип на свою дорожку — всё стоит как было
        // (уход на другую дорожку для каждой дорожки, откуда ушли клипы, — как удаление; с прилипанием не связано)
        if dT != 0 {
            let gone = base.clips.filter { m in moving.contains(m.id) && m.isVisual == c.isVisual }
            rippleClose(&p, gone: gone, base: base, exclude: moving)
        }
        // без прилипания отодвинутое на родной дорожке остаётся отодвинутым, когда двигаемый пошёл обратно (и связанное с ним тоже);
        // на чужой дорожке раздвижка «примерочная»: пока кнопка не отпущена, она каждый шаг считается заново от исходного положения
        if !snap, dragBase != nil {
            let movedStart = p.clips.filter { moving.contains($0.id) }.map { $0.start }.min() ?? 0
            for k in p.clips.indices where !moving.contains(p.clips[k].id) {
                guard let st = dragSticky[p.clips[k].id], st.tag == c.track else { continue }
                // клип родной дорожки, который двигаемый уже обошёл (перенесён правее его начала), остаётся на своём месте
                if dragVisited, p.clips[k].track == c.track, movedStart > (pre[p.clips[k].id]?.start ?? 0) + 0.001 { continue }
                if st.start > p.clips[k].start + 0.0005 { p.clips[k].start = st.start }
            }
        }
        // вправо: толкает то, во что упирается, со связанными; порядок на дорожках не меняется
        // вставка (перенос на другую дорожку, возврат на родную после обхода): выделенные и связанные встают одним куском —
        // всё, что на их дорожках стоит от левого края группы и правее, встаёт за всей группой и раздвигается на её ширину
        var behind: [UUID: Double] = [:]
        if dT != 0 || hop {
            var lo: [Int: MClip] = [:], hiKey: [Int: Double] = [:]
            for m in p.clips where moving.contains(m.id) {
                if lo[m.track].map({ m.start < $0.start }) ?? true { lo[m.track] = m }
                hiKey[m.track] = max(hiKey[m.track] ?? -Double.infinity, m.start)
            }
            for q in p.clips where !moving.contains(q.id) {
                guard let f = lo[q.track], let k = hiKey[q.track] else { continue }
                if dT != 0 {
                    // перенос на другую дорожку: каждая часть группы на своей дорожке раздвигает её с ближайшего стыка у своего начала —
                    // всё, что кончается правее её начала, встаёт за ней (клипы левее стыка не двигаются)
                    if q.end > f.start + 0.001 { behind[q.id] = max(behind[q.id] ?? -Double.infinity, k) }
                } else if q.start >= f.start - 0.001 {
                    // возврат на родную дорожку после обхода: за группой встаёт то, что начинается от её левого края и правее
                    behind[q.id] = max(behind[q.id] ?? -Double.infinity, k)
                }
            }
        }
        // на другой дорожке переходы раздвинутых клипов на вставку не заезжают, пока кнопка зажата: это — после отпускания (endDrag)
        guard resolvePush(&p, anchors: moving, base: base, anchorOrderFromBase: dT == 0 && !hop, behind: behind, keepTransitions: dT == 0) else { return }
        dragMoving = moving
        dragGrabbedID = id
        if dT != 0 {
            if finalPreviewWork == nil { finalPreviewAnchor = (start, track); scheduleFinalPreview() }
        } else {
            finalPreviewWork?.cancel(); finalPreviewWork = nil; finalPreviewAnchor = nil
        }
        if dragBase != nil {
            if !snap, dT == 0 {
                for q in p.clips where !moving.contains(q.id) {
                    guard let b = pre[q.id], q.start > b.start + 0.0005 else { continue }
                    if (dragSticky[q.id]?.start ?? -1) < q.start - 0.0005 { dragSticky[q.id] = (q.start, tagNow) }
                }
            } else if dT == 0 {
                // кто коснулся двигаемого (стоит вплотную или заехал переходом), тот прилип до конца перетаскивания
                for m in p.clips where moving.contains(m.id) {
                    for q in p.clips where !moving.contains(q.id) && q.track == m.track && q.start > m.start + 0.001 && q.start <= m.end + 0.002 {
                        dragTouched[q.id] = (m.id, m.end - q.start)
                    }
                }
            }
        }
        project = p
    }

    /// Убирает наезды: на каждой дорожке слева направо клип, на который наехали, сдвигается вправо — каскадом до конца цепочки;
    /// связанные с ним едут на столько же. anchors не двигаются. Нахлёст перехода остаётся: тот же, что был (base), а у нового соседа —
    /// при прилипании на длину перехода. false — пришлось бы сдвинуть клип на закрытой дорожке
    func resolvePush(_ p: inout MProject, anchors: Set<UUID>, base: MProject, anchorOrderFromBase: Bool = false, behind: [UUID: Double] = [:], keepTransitions: Bool = true) -> Bool {
        var baseByID: [UUID: MClip] = [:]
        for b in base.clips { baseByID[b.id] = b }
        // порядок на дорожке — как до толкания: никто ни через кого не перепрыгивает. Двигаемые (anchors) стоят там, куда их поставили
        // (при перетаскивании по своей дорожке — по своему прежнему месту); behind — клипы, которые встают за вставкой (стык с переходом)
        var key: [UUID: Double] = [:]
        for q in p.clips {
            if let b = behind[q.id] { key[q.id] = b }
            else if anchors.contains(q.id) && !anchorOrderFromBase { key[q.id] = q.start }
            else { key[q.id] = baseByID[q.id]?.start ?? q.start }
        }
        var moved: [UUID: Double] = [:]          // сколько каждый клип уже сдвинут этим вызовом
        for _ in 0..<80 {
            var changed = false
            for t in 0..<MTracks.count {
                let idx = p.clips.indices.filter { p.clips[$0].track == t }.sorted {
                    let a = p.clips[$0], b = p.clips[$1]
                    let ka = key[a.id] ?? a.start, kb = key[b.id] ?? b.start
                    if abs(ka - kb) > 0.0005 { return ka < kb }
                    if anchors.contains(a.id) != anchors.contains(b.id) { return anchors.contains(a.id) }
                    return a.start < b.start
                }
                var cursor = -Double.infinity
                var left: MClip?
                for k in idx {
                    let q = p.clips[k]
                    if let l = left, !anchors.contains(q.id), q.start < cursor - 0.001 {
                        var keep = 0.0
                        // клип с переходом (и связанный с ним звук) остаётся заехавшим на соседа
                        if keepTransitions, let td = transitionLength(of: q, in: p), l.kind != .title {
                            if let bq = baseByID[q.id], let bl = baseByID[l.id], bl.track == bq.track, bl.start < bq.start - 0.001, bl.end > bq.start + 0.001 {
                                keep = bl.end - bq.start
                            } else {
                                let d = min(3.0, td, l.duration - 0.1, q.duration / 2)
                                if d >= 0.1 { keep = d }
                            }
                        }
                        let ns = cursor - keep
                        if ns > q.start + 0.0005 {
                            if trackLocked(t) { return false }
                            moved[q.id, default: 0] += ns - q.start
                            p.clips[k].start = ns
                            changed = true
                        }
                    }
                    let qq = p.clips[k]
                    if qq.end > cursor { cursor = qq.end; left = qq }
                }
            }
            // связанные едут на столько же, сколько их сдвинутый партнёр (дальше они сами толкают то, во что упираются)
            var linkShift: [UUID: Double] = [:]
            for q in p.clips { if let l = q.linkID, let d = moved[q.id] { linkShift[l] = max(linkShift[l] ?? 0, d) } }
            for k in p.clips.indices where !anchors.contains(p.clips[k].id) {
                guard let l = p.clips[k].linkID, let target = linkShift[l] else { continue }
                let extra = target - (moved[p.clips[k].id] ?? 0)
                if extra > 0.0005 {
                    if trackLocked(p.clips[k].track) { return false }
                    p.clips[k].start += extra
                    moved[p.clips[k].id, default: 0] += extra
                    changed = true
                }
            }
            if !changed { return true }
        }
        return true
    }

    /// Обрезка с левого края; у связанных клипов с тем же файлом (видео и его звук) обрезается так же
    func trimLeft(_ id: UUID, to newStart: Double) {
        if let c0 = clip(id), isLocked(c0) { return }
        trimLeftOne(id, to: newStart)
        guard let c = clip(id), c.kind != .title else { return }
        for o in group(of: id) where o.id != id && o.path == c.path && o.kind != .title { trimLeftOne(o.id, to: c.start) }
    }

    /// Изменение длины нескольких клипов разом (выбранные и связанные, в том числе слои художественного титра): каждый край
    /// сдвигается на то же время, что у главного клипа; у кого длина кончилась (файл, соседний клип) — тот просто перестаёт
    func trimMates(_ id: UUID, left: Bool, delta: Double, origs: [MClip]) {
        guard let c = clip(id), !isLocked(c) else { return }
        let linked = Set(group(of: id).map { $0.id })
        for o in origs {
            if o.id == id { continue }
            if trackLocked(o.track) { continue }
            // видео и его звук из того же файла уже обрезаны вместе с главным клипом
            if c.kind != .title, o.kind != .title, o.path == c.path, linked.contains(o.id) { continue }
            if left { trimLeftOne(o.id, to: o.start + delta) } else { trimRightOne(o.id, to: o.end + delta) }
        }
    }

    func trimRight(_ id: UUID, to newEnd: Double) {
        if let c0 = clip(id), isLocked(c0) { return }
        trimRightOne(id, to: newEnd)
        guard let c = clip(id), c.kind != .title else { return }
        for o in group(of: id) where o.id != id && o.path == c.path && o.kind != .title { trimRightOne(o.id, to: c.end) }
    }

    private var ripplePush = false
    /// Клипы, которые не считаются преградой при обрезке (стык с нахлёстом перехода двигают вместе)
    var trimIgnore = Set<UUID>()
    /// Скопировано «весь монтаж правее»: при вставке раздвигаются все дорожки
    var clipboardWhole = false

    /// Обрезка правого края. Удлинение толкает то, во что упирается, каскадом до конца цепочки (с прилипанием и без); выделенные вместе
    /// клипы тянутся блоком на тот же сдвиг. Укорачивание при прилипании тянет за собой цепочку, стоявшую встык (или с нахлёстом перехода).
    /// Работает от снимка на начало перетаскивания (beginDrag), поэтому при движении назад всё возвращается на место
    func trimRightRipple(_ id: UUID, to newEnd: Double, mates: [MClip] = []) {
        guard let baseP = dragBase, let c0 = baseP.clips.first(where: { $0.id == id }), !isLocked(c0), c0.kind != .title else { trimRight(id, to: newEnd); return }   // титры и слои лежат поверх: ничего за собой не двигают
        let base = baseP.clips
        project.clips = base
        ripplePush = true
        trimRight(id, to: newEnd)
        let d = (clip(id)?.end ?? c0.end) - c0.end
        var block = Set(group(of: id).filter { $0.id == id || $0.path == c0.path }.map { $0.id })
        for o in mates where !block.contains(o.id) && !trackLocked(o.track) {
            guard let bo = base.first(where: { $0.id == o.id }) else { continue }
            trimRightOne(o.id, to: bo.end + d)
            block.insert(o.id)
        }
        ripplePush = false
        if d > 0.0005 {
            var p = project
            if resolvePush(&p, anchors: [], base: baseP) { project = p } else { project.clips = base; warnLocked() }
            return
        }
        guard d < -0.0005, snap else { return }
        // цепочка справа от укорачиваемых клипов (по снимку): встык или с нахлёстом, каскадом
        var chain = Set<UUID>()
        for t in Set(base.filter { block.contains($0.id) }.map { $0.track }) {
            let mem = base.filter { block.contains($0.id) && $0.track == t }
            guard let lo = mem.map({ $0.start }).min(), var tail = mem.map({ $0.end }).max() else { continue }
            for q in base.filter({ !block.contains($0.id) && $0.track == t && $0.start > lo + 0.001 }).sorted(by: { $0.start < $1.start }) {
                guard q.start <= tail + 0.05, !isLocked(q) else { break }
                chain.insert(q.id); tail = max(tail, q.end)
            }
        }
        for q in base where chain.contains(q.id) { for g in group(of: q.id) where !isLocked(g) && !block.contains(g.id) { chain.insert(g.id) } }
        guard !chain.isEmpty else { return }
        // связанные на других дорожках не заезжают на своих левых соседей
        let blockTracks = Set(base.filter { block.contains($0.id) }.map { $0.track })
        var s = d
        for q in base where chain.contains(q.id) && !blockTracks.contains(q.track) {
            if let l = base.filter({ !chain.contains($0.id) && !block.contains($0.id) && $0.track == q.track && $0.start < q.start - 0.001 }).max(by: { $0.start < $1.start }) {
                s = max(s, min(0, l.end - max(0, l.end - q.start) - q.start))
            }
        }
        if s < -0.0005 { for i in project.clips.indices where chain.contains(project.clips[i].id) { project.clips[i].start = max(0, project.clips[i].start + s) } }
    }

    private func trimLeftOne(_ id: UUID, to newStart: Double) {
        guard let i = project.clips.firstIndex(where: { $0.id == id }), !trackLocked(project.clips[i].track) else { return }
        var c = project.clips[i]
        let lb = project.clips.filter { $0.id != id && !trimIgnore.contains($0.id) && $0.track == c.track && $0.end <= c.start + 0.001 }.map { $0.end }.max() ?? 0
        var ns = max(lb, min(newStart, c.end - 0.1))
        let delta = ns - c.start
        if c.kind == .image || c.kind == .title {
            c.outPoint = c.outPoint - delta
        } else if c.isRev {
            // левый край на столе — это конец отрезка в исходнике: тянем outPoint
            var no = c.outPoint - delta * c.speed
            if c.srcDuration > 0, no > c.srcDuration { no = c.srcDuration; ns = c.start - (c.srcDuration - c.outPoint) / c.speed }
            if ns < lb { ns = lb; no = c.outPoint - (ns - c.start) * c.speed }
            c.outPoint = max(c.inPoint + 0.1, no)
        } else {
            var ni = c.inPoint + delta * c.speed
            if ni < 0 { ni = 0; ns = c.start - c.inPoint / c.speed }
            if ns < lb { ns = lb; ni = c.inPoint + (ns - c.start) * c.speed }
            c.inPoint = ni
        }
        c.start = ns
        project.clips[i] = c
    }

    private func trimRightOne(_ id: UUID, to newEnd: Double) {
        guard let i = project.clips.firstIndex(where: { $0.id == id }), !trackLocked(project.clips[i].track) else { return }
        var c = project.clips[i]
        let ub = ripplePush ? Double.greatestFiniteMagnitude : (project.clips.filter { $0.id != id && !trimIgnore.contains($0.id) && $0.track == c.track && $0.start >= c.end - 0.001 }.map { $0.start }.min() ?? Double.greatestFiniteMagnitude)
        let e = min(max(newEnd, c.start + 0.1), ub)
        if c.isRev {
            // правый край на столе — начало отрезка в исходнике: тянем inPoint
            c.inPoint = max(0, min(c.outPoint - 0.1, c.outPoint - (e - c.start) * c.speed))
            project.clips[i] = c
            return
        }
        var out = c.inPoint + (e - c.start) * c.speed
        if c.kind == .video || c.kind == .audio, c.srcDuration > 0 { out = min(out, c.srcDuration) }
        c.outPoint = max(c.inPoint + 0.1, out)
        project.clips[i] = c
    }

    // MARK: кадр предпросмотра

    /// Кадр обновляется и в процессе правки (пока тянешь ползунок), а не только после паузы: уже запланированный расчёт не сбрасывается
    /// новой правкой, а берёт самое свежее состояние в момент запуска
    private var framePending = false
    func requestFrame(delay: Double = 0.18) {
        MViewTime.shared.set(frameTime)
        if engineActive {
            // кадр показывает плеер нового движка: на паузе он сразу встаёт на нужное место (маркер, край обрезки, кадр под мышью)
            if !(playerURL == MEngine.liveURL && isPlaying) { userSeek?(frameTime) }
            return
        }
        if playerURL == nil, let img = frameCache.object(forKey: frameKey(frameTime)) {
            frameWork?.cancel(); framePending = false
            previewImage = img          // этот кадр уже считали — показываем сразу
            return
        }
        if framePending && delay > 0.001 { return }
        frameWork?.cancel()
        framePending = true
        let w = DispatchWorkItem { [weak self] in self?.framePending = false; self?.renderFrame() }
        frameWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func renderFrame() {
        guard playerURL == nil, let t = ToolsManager.shared.tools else { return }
        if frameBusy { frameQueued = true; return }
        frameBusy = true
        let proj = viewProject, time = frameTime
        let key = frameKey(time)
        let dir = Self.projectDir
        DispatchQueue.global(qos: .userInitiated).async {
            var img: NSImage?
            if let plan = try? MontageRender.plan(proj, tools: t, from: time, to: time + 0.3, mode: .still(width: 960), tempDir: dir) {
                img = MontageRender.runStill(t, plan)
                plan.cleanup()
            }
            DispatchQueue.main.async {
                if let i = img {
                    self.frameCache.setObject(i, forKey: key)
                    // пока идёт правка, ключ уже сменился, но свежий для глаза кадр всё равно показываем — следующий расчёт уже стоит в очереди
                    if self.playerURL == nil { self.previewImage = i }
                }
                self.frameBusy = false
                if self.frameQueued { self.frameQueued = false; self.requestFrame(delay: 0) }
            }
        }
    }

    /// Кадр для приборов (осциллограф, вектороскоп): то, что сейчас под маркером, уже с цветокоррекцией
    private var scopeBusy = false
    func scopeFrame(_ done: @escaping (NSImage?) -> Void) {
        // новым движком — прямо кадр с монитора: мгновенно, во время проигрывания и пока двигают ползунки
        if engineActive, playerURL == MEngine.liveURL || !isPlaying, let cg = engineFrameNow?() {
            done(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
            return
        }
        guard !scopeBusy, let t = ToolsManager.shared.tools else { return }
        scopeBusy = true
        let proj = viewProject, time = playhead, dir = Self.projectDir
        DispatchQueue.global(qos: .userInitiated).async {
            var img: NSImage?
            if let plan = try? MontageRender.plan(proj, tools: t, from: time, to: time + 0.3, mode: .still(width: 320), tempDir: dir) {
                img = MontageRender.runStill(t, plan)
                plan.cleanup()
            }
            DispatchQueue.main.async { self.scopeBusy = false; done(img) }
        }
    }

    // MARK: просмотр отрезка и вывод

    func setProcess(_ p: Process?) { lock.lock(); process = p; lock.unlock() }

    func cancelWork() {
        stopRequested = true
        lock.lock(); let p = process; lock.unlock()
        p?.terminate()
    }

    // Просмотр собирается кусками по chunkLen секунд на общей сетке: первый кусок готов быстро, следующий собирается,
    // пока идёт воспроизведение, а кусок, в котором ничего не менялось, берётся из кеша

    private var chunkBuilding: [String: [(URL?, String?) -> Void]] = [:]

    private func chunkSpan(_ vp: MProject, at time: Double) -> (from: Double, to: Double)? {
        let vTotal = total
        guard !vp.clips.isEmpty, time < vTotal - 0.05 else { return nil }
        let from = (max(0, time) / Self.chunkLen).rounded(.down) * Self.chunkLen
        let to = min(vTotal, from + Self.chunkLen)
        return to - from > 0.1 ? (from, to) : nil
    }

    /// Ключ куска: только клипы, попадающие в его отрезок, и настройки проекта — правка в другом месте кусок не сбрасывает
    private func chunkKey(_ vp: MProject, _ from: Double, _ to: Double) -> String {
        var p = Self.previewProjection(vp)      // заметки, закладки, папки, разбор библиотеки на сборку не влияют
        p.clips = p.clips.filter { $0.end > from - 4 && $0.start < to + 0.5 }
        let used = Set(p.clips.map { $0.path })
        p.media = p.media.filter { used.contains($0.path) }.map { var m = $0; m.bookmark = nil; return m }     // список библиотеки на сборку не влияет
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        var h = SHA256()
        h.update(data: Data("fmt2-pcm".utf8))          // формат кусков: прежние куски (со сжатым звуком) пересоберутся
        h.update(data: (try? e.encode(p)) ?? Data(UUID().uuidString.utf8))
        // исходные файлы: если файл заменили, отпечаток меняется и старый кусок не используется
        for path in Set(p.clips.compactMap { $0.color?.lut }).sorted() {       // таблицу цвета могли заменить, не меняя имени
            let a = try? FileManager.default.attributesOfItem(atPath: path)
            h.update(data: Data("lut|\(path)|\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\((a?[.size] as? NSNumber)?.int64Value ?? 0)".utf8))
        }
        for path in used.sorted() { h.update(data: Data(fileStamp(path).utf8)) }
        let hex = h.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
        return "\(hex)@\(from)-\(to)"
    }

    /// Для журнала: что изменилось в отрезке с прошлой сборки этого же куска (клипы окна, настройки проекта или файлы)
    private var lastBuildParts: [String: (settings: String, clips: [UUID: String], files: String)] = [:]

    private func explainBuild(_ vp: MProject, _ from: Double, _ to: Double) -> String {
        var p = Self.previewProjection(vp)
        p.clips = p.clips.filter { $0.end > from - 4 && $0.start < to + 0.5 }
        let used = Set(p.clips.map { $0.path })
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        func hash(_ d: Data?) -> String { SHA256.hash(data: d ?? Data()).prefix(4).map { String(format: "%02x", $0) }.joined() }
        var clips: [UUID: String] = [:]
        for c in p.clips { clips[c.id] = hash(try? e.encode(c)) }
        var q = p
        q.clips = []
        q.media = q.media.filter { used.contains($0.path) }.map { var m = $0; m.bookmark = nil; return m }
        let parts = (settings: hash(try? e.encode(q)), clips: clips, files: used.sorted().map { fileStamp($0) }.joined(separator: ";"))
        let span = "\(from)-\(to)"
        defer { lastBuildParts[span] = parts }
        guard let old = lastBuildParts[span] else { return T("первая сборка этого куска") }
        var why: [String] = []
        if old.settings != parts.settings { why.append(T("настройки проекта (дорожки, дакинг, размер кадра…)")) }
        if old.files != parts.files { why.append(T("исходные файлы")) }
        let changed = parts.clips.filter { old.clips[$0.key] != $0.value }.map { $0.key }
        let gone = old.clips.keys.filter { parts.clips[$0] == nil }
        if !changed.isEmpty || !gone.isEmpty {
            let names = p.clips.filter { changed.contains($0.id) }.prefix(3).map { "\($0.kind) «\($0.name)»" }.joined(separator: ", ")
            why.append(Tf("клипы окна: изменено %@%@, ушло из окна %@", String(changed.count), names.isEmpty ? "" : " (" + names + ")", String(gone.count)))
        }
        return why.isEmpty ? T("ничего не изменилось (кусок вытеснен из кеша)") : why.joined(separator: "; ")
    }

    /// Отпечаток файла (путь, время изменения, размер); читается с диска не чаще раза в 10 секунд: ключи считаются по всем кускам сразу
    private func fileStamp(_ path: String) -> String {
        if let c = stampCache[path], Date().timeIntervalSince(c.at) < 10 { return c.stamp }
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        let mt = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let sz = (a?[.size] as? NSNumber)?.int64Value ?? 0
        let s = "\(path)|\(mt)|\(sz)"
        stampCache[path] = (Date(), s)
        return s
    }
    private var stampCache: [String: (at: Date, stamp: String)] = [:]

    private func cachedChunk(_ key: String) -> (from: Double, len: Double, url: URL)? {
        guard let i = previewCache.firstIndex(where: { $0.key == key && FileManager.default.fileExists(atPath: $0.url.path) }) else { return nil }
        let hit = previewCache.remove(at: i)
        previewCache.append(hit)                      // недавно использованный уходит в конец: вытесняются самые давние
        return (hit.from, hit.len, hit.url)
    }

    // MARK: кеш просмотра на диске и фоновая подготовка

    /// Потолок кеша просмотра на диске, МБ
    static var previewCacheLimitMB: Int { let v = UserDefaults.standard.integer(forKey: "montagePreviewCacheMB"); return v >= 200 ? v : 2048 }
    private static var previewIndexURL: URL { cacheDir.appendingPathComponent("previewcache.json") }
    private struct PreviewEntry: Codable { var key: String; var from: Double; var len: Double; var file: String }

    private func loadPreviewIndex() {
        // старый просмотр кусками убран: куски от прежних запусков больше не нужны — убираются все вместе с их списком
        let keep = Set<String>()
        try? FileManager.default.removeItem(at: Self.previewIndexURL)
        // лишние куски в папке кеша и отрезки, оставшиеся от прежних версий в корне папки монтажа
        for dir in [Self.cacheDir, Self.projectDir] {
            guard let all = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for u in all where (u.lastPathComponent.hasPrefix("pv-") || u.lastPathComponent.hasPrefix("preview-"))
                && !(dir == Self.cacheDir && keep.contains(u.lastPathComponent)) {
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    private func savePreviewIndex() {
        let list = previewCache.map { PreviewEntry(key: $0.key, from: $0.from, len: $0.len, file: $0.url.lastPathComponent) }
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: Self.previewIndexURL, options: .atomic) }
    }

    /// Держит кеш в пределах потолка: убирает самые давние куски (тот, что сейчас играет, не трогает)
    private func trimPreviewCache() {
        func size(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        let limit = Int64(Self.previewCacheLimitMB) * 1_048_576
        var total = previewCache.reduce(Int64(0)) { $0 + size($1.url) }
        var i = 0
        while total > limit, i < previewCache.count {
            let e = previewCache[i]
            if e.url == currentURL || e.url == playerURL { i += 1; continue }
            total -= size(e.url)
            try? FileManager.default.removeItem(at: e.url)
            previewCache.remove(at: i)
        }
        savePreviewIndex()
    }

    /// Предсборка просмотра: сколько кусков сетки уже собрано (для индикатора в списке файлов)
    /// Собирать куски впрок и во время воспроизведения (по умолчанию да; выключить, если на слабом Маке просмотр подтормаживает)
    static var prepWhilePlaying: Bool { true }        // настройки больше нет: старый путь собирает и при воспроизведении
    /// Скорость фоновой сборки: 0 — бережная (2 потока, один кусок), 1 — обычная (4 потока, один кусок), 2 — быстрая (все ядра, два куска сразу)
    static var buildSpeed: Int { 2 }                   // настройки больше нет: старый путь собирает быстро (все ядра)
    /// Чтение исходников видеокартой при сборке просмотра (быстрее на тяжёлых исходниках; если что-то не читается, ffmpeg сам переходит на процессор)
    static var previewHardwareDecode: Bool { UserDefaults.standard.object(forKey: "montagePreviewHW") as? Bool ?? true }
    @Published var prepDone = 0
    @Published var prepTotal = 0
    @Published var prepBusy = false

    func refreshPrepStatus() {
        let vTotal = total
        guard vTotal >= 0.2, !project.clips.isEmpty else { if prepTotal != 0 { prepTotal = 0; prepDone = 0 }; return }
        let vp = viewProject
        let grid = Int((vTotal / Self.chunkLen).rounded(.up))
        var done = 0, all = 0
        for i in 0..<grid {
            let from = Double(i) * Self.chunkLen, to = min(vTotal, from + Self.chunkLen)
            guard to - from > 0.1 else { continue }
            all += 1
            let key = chunkKey(vp, from, to)
            if previewCache.contains(where: { $0.key == key && FileManager.default.fileExists(atPath: $0.url.path) }) { done += 1 }
        }
        let busy = !chunkBuilding.isEmpty || prepRunning
        if done != prepDone { prepDone = done }
        if all != prepTotal { prepTotal = all }
        if busy != prepBusy { prepBusy = busy }
    }

    private var prepWork: DispatchWorkItem?
    private var prepRunning = false
    private var prepFailed = Set<String>()

    /// Фоновая подготовка: пока вы монтируете, куски просмотра собираются сами — сначала от маркера вперёд, потом назад.
    /// Что не менялось (отпечаток тот же), не пересобирается
    func schedulePrep(delay: Double) {
        prepWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.prepNext() }
        prepWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func prepNext() {
        guard ToolsManager.shared.tools != nil, total >= 0.2, !engineActive else { return }
        refreshPrepStatus()
        // пока играет просмотр, лишнего впрок не собираем, если так выбрано (нужные следующие куски плеер запрашивает сам)
        guard scrubTime == nil, rendering == nil, exporting == nil, !(playerURL != nil && isPlaying && !Self.prepWhilePlaying) else { schedulePrep(delay: 3); return }   // занято — попробуем позже
        let maxPar = Self.buildSpeed == 2 ? 2 : 1
        guard chunkBuilding.count < maxPar else { return }          // когда кусок соберётся, подготовка продолжится сама
        let vp = viewProject
        let vTotal = total
        let grid = Int((vTotal / Self.chunkLen).rounded(.up))
        let cur = min(max(0, Int(playhead / Self.chunkLen)), max(0, grid - 1))
        for i in Array(cur..<grid) + Array((0..<cur).reversed()) {
            let from = Double(i) * Self.chunkLen, to = min(vTotal, from + Self.chunkLen)
            guard to - from > 0.1 else { continue }
            let key = chunkKey(vp, from, to)
            if prepFailed.contains(key) || cachedChunk(key) != nil || chunkBuilding[key] != nil { continue }
            prepRunning = true
            buildChunk(vp, from: from, to: to, foreground: false) { [weak self] url, _ in
                guard let self = self else { return }
                self.prepRunning = !self.chunkBuilding.isEmpty
                if url == nil { self.prepFailed.insert(key) }
                self.schedulePrep(delay: url == nil ? 2 : 0.2)
            }
            if chunkBuilding.count >= maxPar { return }
        }
    }

    /// Собирает кусок (или берёт готовый). foreground — с полосой хода и кнопкой «Стоп»; иначе тихо, в фоне
    private func buildChunk(_ vp: MProject, from: Double, to: Double, foreground: Bool, completion: @escaping (URL?, String?) -> Void) {
        let key = chunkKey(vp, from, to)
        if let hit = cachedChunk(key) { completion(hit.url, nil); return }
        if chunkBuilding[key] != nil { chunkBuilding[key]?.append(completion); return }
        guard let t = ToolsManager.shared.tools, exporting == nil else { completion(nil, nil); return }
        if foreground { rendering = 0; stopRequested = false } else if rendering != nil { completion(nil, nil); return }
        chunkBuilding[key] = [completion]
        Self.chunkBuilds += 1
        let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
        let entry = Tf("%@ — кусок %@–%@ с (%@): %@", df.string(from: Date()), String(Int(from)), String(Int(to)), T(foreground ? "сразу" : "впрок"), explainBuild(vp, from, to))
        Self.buildLog.append(entry)
        if Self.buildLog.count > 200 { Self.buildLog.removeFirst(Self.buildLog.count - 200) }
        NSLog("[Монтаж] %@", entry)
        let dir = Self.projectDir
        let out = Self.cacheDir.appendingPathComponent("pv-" + key.replacingOccurrences(of: "@", with: "_").replacingOccurrences(of: ".", with: "p") + ".mov")
        DispatchQueue.global(qos: foreground ? .userInitiated : .utility).async {
            var failure: String?
            do {
                var plan = try MontageRender.plan(vp, tools: t, from: from, to: to, mode: .preview(width: 640), tempDir: dir)
                plan.args = plan.args.map { $0 == "__OUTPUT__" ? out.path : $0 }
                if !foreground, let i = plan.args.lastIndex(of: out.path) {
                    // фоновая сборка не должна отнимать у воспроизведения все ядра: иначе кадры и звук идут рывками (особенно на переходах)
                    let th = [2, 4, 0][Self.buildSpeed]
                    if th > 0 {
                        plan.args.insert(contentsOf: ["-threads", "\(th)"], at: i)
                        plan.args.insert(contentsOf: ["-filter_complex_threads", "\(th)"], at: 1)
                    }
                }
                let r = FFmpegRunner.run(t.ffmpeg, args: plan.args, duration: plan.duration,
                                         register: { if foreground { self.setProcess($0) } },
                                         lowPriority: !foreground,
                                         progress: { v in if foreground { DispatchQueue.main.async { self.rendering = v } } })
                plan.cleanup()
                if r.status != 0 { failure = r.error ?? T("Не удалось собрать просмотр") }
            } catch { failure = error.localizedDescription }
            DispatchQueue.main.async {
                if foreground { self.rendering = nil }
                let waiters = self.chunkBuilding.removeValue(forKey: key) ?? []
                if foreground && self.stopRequested {
                    try? FileManager.default.removeItem(at: out)
                    waiters.forEach { $0(nil, nil) }
                    return
                }
                if let f = failure {
                    try? FileManager.default.removeItem(at: out)
                    waiters.forEach { $0(nil, foreground ? f : nil) }
                    return
                }
                self.previewCache.removeAll { $0.key == key }
                self.previewCache.append((key: key, from: from, len: to - from, url: out))
                self.trimPreviewCache()
                self.refreshPrepStatus()
                waiters.forEach { $0(out, nil) }
            }
        }
    }

    /// Собирает отрезок в маленькое видео и показывает в окне предпросмотра
    func renderPreview(fullscreen: Bool = false, play: Bool = true) {
        guard ToolsManager.shared.tools != nil, rendering == nil else { return }
        // на весь экран новым движком: своя сборка крупнее (до 1920) и со всеми титрами — их рисует движок
        if fullscreen {
            guard let b = MEngine.build(viewProjectFull, maxSide: 1920, split: false) else { message = T("На дорожках пока ничего нет"); return }
            isPlaying = false
            fullscreenEngine = true
            MontageFullscreen.showEngine(b, start: min(max(playhead, 0), max(0, viewTotal - 0.05)), total: viewTotal, model: self)
            return
        }
        // старый просмотр кусками ffmpeg убран: окно просмотра — всегда движок
        if true { startEngine(play: play); return }
        wantFullscreen = fullscreen          // до выбора проекта: в полноэкранном просмотре титры идут в куске, а не слоем
        if engineActive { startEngine(play: play); return }      // новый движок играет сам и выводу в фоне не мешает
        if exporting != nil { wantFullscreen = false; return }   // старый просмотр кусками собирается ffmpeg: пока идёт вывод, не запускаем
        let vp = viewProject
        let vTotal = total
        let ph = min(max(playhead, 0), max(0, vTotal - 0.1))
        guard let aligned = chunkSpan(vp, at: ph) else { message = T("На дорожках пока ничего нет"); return }
        // Если готовый кусок сетки покрывает хотя бы 5 секунд впереди — берём его. Иначе первый кусок собирается от самого маркера
        // до границы сетки, которая не ближе 5 секунд: так следующий кусок успеет собраться, пока играет этот
        var span = aligned
        let ready = cachedChunk(chunkKey(vp, aligned.from, aligned.to)) != nil
        if !(ready && aligned.to - ph >= 5) || aligned.to - ph < 5 {
            let from = max(0, (ph * 10).rounded(.down) / 10)
            let to = min(vTotal, ((ph + 5) / Self.chunkLen).rounded(.up) * Self.chunkLen)
            if to - from > 0.1 { span = (from, to) }
        }
        pendingPlay = play
        // Уже собранный и не устаревший кусок, в который попадает маркер, берём из кеша — заново ничего не собираем
        if let hit = previewCache.reversed().first(where: { e in
            e.from <= ph + 0.001 && ph < e.from + e.len - 0.1 && FileManager.default.fileExists(atPath: e.url.path)
                && e.key == chunkKey(vp, e.from, e.from + e.len)
        }) {
            showChunk(hit.url, from: hit.from, len: hit.len)
            return
        }
        buildingChunk = true
        buildChunk(vp, from: span.from, to: span.to, foreground: true) { [weak self] url, err in
            guard let self = self else { return }
            if let e = err { self.buildingChunk = false; self.restarting = false; self.message = e; return }
            guard let url = url else { self.buildingChunk = false; self.restarting = false; return }
            self.showChunk(url, from: span.from, len: span.to - span.from)
        }
    }

    private func showChunk(_ url: URL, from: Double, len: Double) {
        restarting = false
        buildingChunk = false
        previewBase = from
        previewLen = len
        currentURL = url
        isPlaying = pendingPlay
        previewSession = UUID()
        playerURL = url
        if wantFullscreen { wantFullscreen = false; MontageFullscreen.show(url: url, start: max(0, playhead - from), base: from, len: len, model: self) }
    }

    /// Маркер передвинули за пределы уже собранного — начинаем просмотр с нового места (после короткой паузы, пока маркер ещё тянут)
    private var restartWork: DispatchWorkItem?
    func restartPreviewSoon() {
        restartWork?.cancel()
        // сразу убираем плеер: вместо чёрного кадра показывается неподвижный кадр того места, куда ушёл маркер
        if playerURL != nil {
            restarting = true
            playerURL = nil
            requestFrame(delay: 0)
        }
        guard restarting else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.restarting else { return }
            if self.rendering != nil { self.restartPreviewSoon(); return }
            self.renderPreview(play: self.isPlaying)        // маркер двигали рукой: пауза остаётся паузой
            if self.rendering == nil && self.playerURL == nil && !self.buildingChunk { self.restarting = false }
        }
        restartWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    /// Двойной щелчок по линии времени: играть с красного маркера
    func playFromMarker() {
        MEngineView.Coordinator.trace(String(format: "Двойной щелчок: маркер %.2f, всего %.2f, плеер=%@, новый движок=%@", playhead, total, playerURL?.lastPathComponent ?? "нет", engineActive ? "да" : "нет"))
        restartWork?.cancel()
        restarting = false
        guard total >= 0.1, rendering == nil, ToolsManager.shared.tools != nil else { return }
        if playerURL != nil { playerURL = nil }
        renderPreview(play: true)
    }

    /// Пуск/пауза просмотра    /// Пуск/пауза просмотра (если просмотра ещё нет — собирает и запускает)
    /// ↑/↓: маркер к предыдущему или следующему стыку — началу или концу любого клипа
    func jumpToEdit(forward: Bool) {
        let eps = 0.02
        let pts = Set(project.clips.flatMap { [$0.start, $0.end] } + [0, total]).sorted()
        if forward { if let t = pts.first(where: { $0 > playhead + eps }) { playhead = t } }
        else { if let t = pts.last(where: { $0 < playhead - eps }) { playhead = t } }
    }

    /// ⌘+ / ⌘−: масштаб стола
    /// Чувствительность масштаба стола для щипка и колеса (настройки «Монтажа»): 1 — как обычно
    static let zoomSensKey = "montage.zoomSens"
    static var zoomSens: Double {
        let v = UserDefaults.standard.double(forKey: zoomSensKey)
        return v > 0 ? min(max(v, 0.25), 3) : 1
    }
    func zoomTimeline(by f: Double) { zoomSoft(f) }
    /// Шаг масштаба в k раз (k < 1 — мельче) с мягкой посадкой: примерно в последней трети хода к самому мелкому масштабу уменьшение
    /// замедляется (чем ближе к пределу, тем мельче шаг), чтобы стол не схлопывался рывком. Укрупнение идёт как есть
    func zoomSoft(_ k0: Double) {
        var k = k0
        if k < 1, pps < minPps * 3 { k = pow(k, max(0.35, (pps / minPps - 1) / 2)) }
        pps = min(max(pps * k, minPps), maxPps)
    }

    /// ⌥← / ⌥→: выбранный клип (со связанными и выбранными вместе с ним) сдвигается на frames кадров, по тем же правилам, что перетаскивание
    func nudgeSelected(frames: Int) {
        guard let id = selection, let c = clip(id) else { return }
        if selLocked() { return }
        let d = Double(frames) / Double(max(1, project.fps))
        checkpoint()
        beginDrag()
        move(id, start: max(0, c.start + d), track: c.track)
        endDrag()
    }

    /// Просмотр наведением: включён по умолчанию, выключается кнопкой у масштаба стола
    @Published var skimOn: Bool = UserDefaults.standard.object(forKey: "montageSkim") as? Bool ?? true {
        didSet { UserDefaults.standard.set(skimOn, forKey: "montageSkim"); if !skimOn { endSkim() } }
    }
    private(set) var skimming = false
    /// Показать в окне просмотра кадр в момент t, не трогая маркер; false — сейчас нельзя (идёт проигрывание, перетаскивание, кнопка мыши нажата)
    @discardableResult
    func skim(_ t: Double) -> Bool {
        guard skimOn, sourcePath == nil, !(playerURL != nil && isPlaying), dragBase == nil, NSEvent.pressedMouseButtons == 0, total > 0.05 else { endSkim(); return false }
        // остановленный просмотр старым путём закрывается: показывается неподвижный кадр; плеер нового движка остаётся и сам показывает кадр под мышью
        if playerURL != nil && playerURL != MEngine.liveURL { playerURL = nil }
        skimming = true
        scrubTime = min(max(0, t), total)
        requestFrame(delay: 0.03)
        return true
    }
    /// Пуск при просмотре наведением: маркер встаёт на линию под мышью (как в Final Cut), и наведение заканчивается
    func skimToPlayhead() {
        if skimming, let t = scrubTime { playhead = min(max(0, t), max(0, total)) }
        endSkim()
    }
    func endSkim() {
        guard skimming else { return }
        skimming = false
        scrubTime = nil
        requestFrame(delay: 0)
    }

    /// Маркер — к началу следующего (или предыдущего) клипа на любой дорожке; дальше последнего — в конец проекта, раньше первого — в начало
    func jumpToClip(forward: Bool) {
        let eps = 0.02
        let starts = Set(project.clips.map { $0.start }).sorted()
        if forward {
            if let t = starts.first(where: { $0 > playhead + eps }) { playhead = t }
            else if total > playhead + eps { playhead = total }
        } else {
            if let t = starts.last(where: { $0 < playhead - eps }) { playhead = t } else { playhead = 0 }
        }
    }

    func togglePlay() {
        shuttle = 0
        // состояние просмотра в журнал при каждом пуске: если видео «не играет», по журналу видно, что мешает (журнал просмотра в настройках)
        let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
        Self.buildLog.append(df.string(from: Date()) + " — Пуск: новый движок=\(engineActive), причина отказа=\(engineReason ?? "нет"), плеер=\(playerURL?.lastPathComponent ?? "нет"), играет=\(isPlaying), сборка=\(rendering != nil), вывод=\(exporting != nil), полный экран=\(fullscreenOpen), маркер=\(String(format: "%.2f", playhead)), всего=\(String(format: "%.2f", total))")
        if Self.buildLog.count > 200 { Self.buildLog.removeFirst(Self.buildLog.count - 200) }
        skimToPlayhead()    // как в Final Cut: мышь над дорожками при просмотре наведением — пуск с её линии, иначе — от маркера
        // повтор отрезка: пуск снаружи отрезка начинается с его начала
        if engineActive, !isPlaying, let (a, b) = loopRange, playhead < a - 0.01 || playhead >= b - 0.05 { playhead = a }
        if engineActive && playerURL != MEngine.liveURL { renderPreview(); return }
        // плеер уже стоит: пуск с конца монтажа (маркер на конце или правее — после удаления последних клипов) идёт с начала,
        // как первый пуск; иначе плеер доигрывал бы последние 0,05 с и сразу вставал
        if engineActive, !isPlaying, playhead >= total - 0.05 { playhead = 0 }
        if playerURL == nil { renderPreview() } else { isPlaying.toggle() }
    }

    /// Кусок, который идёт сразу после времени time (ждёт, пока соберётся)
    /// Кусок, в котором лежит момент time (для перемотки в полноэкранном просмотре); собирается вне очереди
    func fetchChunk(at time: Double, failed: (() -> Void)? = nil, _ done: @escaping (URL, Double, Double) -> Void) {
        let vp = viewProject
        guard let span = chunkSpan(vp, at: min(max(0, time), max(0, viewTotal - 0.02))) else { failed?(); return }
        buildChunk(vp, from: span.from, to: span.to, foreground: true) { url, _ in
            if let u = url { done(u, span.from, span.to - span.from) } else { failed?() }
        }
    }

    private var prepCancelled = false
    func cancelPrepare() { prepCancelled = true }

    /// Заранее собирает все куски просмотра от времени t0 до конца (уже собранные не трогает), чтобы запись шла без пауз
    func prepareChunks(from t0: Double, progress: @escaping (Int, Int) -> Void, done: @escaping (Bool) -> Void) {
        if engineActive { done(true); return }          // новому движку готовить нечего
        prepCancelled = false
        let vp = viewProject
        let vTotal = vp.clips.map { $0.end }.max() ?? 0
        var spans: [(Double, Double)] = []
        var i = Int(max(0, t0) / Self.chunkLen)
        while true {
            let f = Double(i) * Self.chunkLen, to = min(vTotal, f + Self.chunkLen)
            if to - f <= 0.1 { break }
            if cachedChunk(chunkKey(vp, f, to)) == nil { spans.append((f, to)) }
            i += 1
        }
        let n = spans.count
        func step(_ k: Int) {
            if prepCancelled { done(false); return }
            if k >= n { done(true); return }
            progress(k, n)
            if rendering != nil || !chunkBuilding.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { step(k) }; return }
            let (f, to) = spans[k]
            buildChunk(vp, from: f, to: to, foreground: false) { url, _ in
                if url == nil { done(false) } else { step(k + 1) }
            }
        }
        step(0)
    }

    func fetchChunk(after time: Double, failed: (() -> Void)? = nil, _ done: @escaping (URL, Double, Double) -> Void) {
        let vp = viewProject
        guard let span = chunkSpan(vp, at: time + 0.01) else { return }    // конец монтажа: следующего куска нет
        buildChunk(vp, from: span.from, to: span.to, foreground: false) { url, _ in
            if let u = url { done(u, span.from, span.to - span.from) } else { failed?() }
        }
    }

    /// Уже собранные подряд идущие куски после времени time (ничего не собирает): плеер склеивает их в один элемент без стыков
    func cachedRun(after time: Double, maxSpan: Double) -> [(url: URL, from: Double, len: Double)] {
        let vp = viewProject
        var out: [(url: URL, from: Double, len: Double)] = []
        var t = time
        while t - time < maxSpan, let span = chunkSpan(vp, at: t + 0.01), abs(span.from - t) < 0.02 || out.isEmpty,
              let hit = cachedChunk(chunkKey(vp, span.from, span.to)) {
            out.append((hit.url, span.from, span.to - span.from))
            t = span.to
        }
        return out
    }

    /// Скрывает просмотр; собранный отрезок остаётся в кеше и пригодится, если проект не меняли
    func closePreview() {
        restartWork?.cancel()
        restarting = false
        playerURL = nil
        requestFrame(delay: 0)
    }

    /// Удаляет собранные отрезки просмотра с диска (при закрытии окна)
    func purgePreviews() {
        savePreviewIndex()          // закрытие окна кеш не трогает: собранное переживёт и перезапуск
    }

    /// Удаляет все собранные куски просмотра с диска (закрытие проекта, новый или открытый проект, кнопка «Очистить кеш просмотра»)
    func clearPreviewCache() {
        prepWork?.cancel()
        playerURL = nil
        currentURL = nil
        for e in previewCache { try? FileManager.default.removeItem(at: e.url) }
        previewCache.removeAll()
        prepFailed.removeAll()
        savePreviewIndex()
        // готовые куски нового движка (разворот, стабилизация, звук, эффекты): нужные приготовятся заново в фоне
        MEnginePrep.clear()
        if engineActive { engineRev &+= 1 }
    }

    var hasPreviewCache: Bool { !previewCache.isEmpty }

    /// Прогноз размера до начала вывода по настройкам: по среднему числу бит на пиксель для кодека и качества. Время до запуска не оценивается:
    /// оно сильно зависит от компьютера и проекта, его считает exportForecast по ходу самой работы
    func exportEstimate(_ s: MontageExportSettings, hardware: Bool) -> String? {
        let range = s.useRange && hasMarks ? exportRange : (0, total)
        let dur = range.1 - range.0
        guard dur > 0.1 else { return nil }
        var bits = 0.0
        if !s.soundOnly {
            var w = Double(project.width), h = Double(project.height)
            if let side = s.size.side, h > 0 { w = (w * Double(side) / h).rounded(); h = Double(side) }
            let px = w * h
            var bpp: Double
            switch s.quality { case .best: bpp = 0.12; case .transparent: bpp = 0.07; case .small: bpp = 0.045 }
            switch s.format {
            case .gif: bpp = 0.35
            case .avi: bpp *= 2.2
            case .webm: bpp *= 0.8
            default: if s.codec == .hevc { bpp *= 0.6 }
            }
            let useHW = hardware && s.hardware
            if useHW { bpp *= 1.3 }
            bits = px * Double(project.fps) * bpp * dur
            if let k = s.videoKbps { bits = Double(k) * 1000 * dur }
            if s.format.hasAudio && s.sound != .muted && s.format != .gif { bits += (s.quality == .small ? 128_000 : 160_000) * dur }
        } else {
            let kbps: Double
            switch s.audioFormat {
            case .wav, .aiff: kbps = 1411
            case .flac: kbps = 800
            default: kbps = Double(s.audioKbps)
            }
            bits = kbps * 1000 * dur
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bits / 8), countStyle: .file)
        return Tf("Размер файла ≈ %@", size)
    }

    static func exportDurationText(_ left: Int) -> String {
        if left >= 3600 { return String(format: T("%d ч %d мин"), left / 3600, (left % 3600) / 60) }
        if left >= 60 { return String(format: T("%d мин %d с"), left / 60, left % 60) }
        return String(format: T("%d с"), left)
    }

    /// Оставшееся время и размер файла по доле готового: время — по скорости работы, размер — по тому, сколько уже записано
    static func exportForecast(_ v: Double, since start: Date, temp: URL) -> String? {
        let el = Date().timeIntervalSince(start)
        guard v >= 0.03, v < 0.999, el >= 3 else { return nil }
        let left = Int((el * (1 - v) / v).rounded())
        var parts: [String] = []
        let t = Self.exportDurationText(max(left, 1))
        parts.append(Tf("Осталось ≈ %@", t))
        if v >= 0.05, let sz = (try? FileManager.default.attributesOfItem(atPath: temp.path))?[.size] as? NSNumber, sz.int64Value > 0 {
            parts.append(Tf("Размер файла ≈ %@", ByteCountFormatter.string(fromByteCount: Int64(Double(sz.int64Value) / v), countStyle: .file)))
        }
        return parts.joined(separator: " · ")
    }

    func export(_ s: MontageExportSettings, to url: URL, only tracks: Set<Int>? = nil, toLibrary: Bool = false) {
        guard let t = ToolsManager.shared.tools, exporting == nil, rendering == nil else { return }
        guard total > 0.1 else { message = T("На дорожках пока ничего нет"); return }
        refreshMissing()
        if !missingPaths.isEmpty {
            message = Tf("Не найдены файлы: %@", missingPaths.map { ($0 as NSString).lastPathComponent }.sorted().prefix(5).joined(separator: ", "))
            return
        }
        exporting = 0
        exportInfo = nil
        exportResult = nil
        exportedURL = nil
        stopRequested = false
        var base = project
        if let tr = tracks { base.clips = base.clips.filter { tr.contains($0.track) } }       // вывод только выбранных дорожек
        let proj = materialized(base)
        let dir = Self.projectDir
        let ext = s.ext
        let temp = url.deletingLastPathComponent().appendingPathComponent("." + url.deletingPathExtension().lastPathComponent + ".partial." + ext)
        let range = s.useRange ? exportRange : (0, total)
        let startedAt = Date()
        let epoch = projectEpoch
        guard range.1 - range.0 > 0.1 else { exporting = nil; message = T("Отрезок между «входом» и «выходом» слишком короткий"); return }
        // вывод идёт в фоне: окно настроек можно закрыть, ход и прогноз видны слева внизу
        let task = startBg(Tf("Вывод: %@", url.lastPathComponent))
        task.progress = 0
        task.onCancel = { [weak self] in self?.cancelWork() }
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            var ok = false
            try? FileManager.default.removeItem(at: temp)
            do {
                var plan = try MontageRender.plan(proj, tools: t, from: range.0, to: range.1, mode: .export(s), tempDir: dir)
                plan.args = plan.args.map { $0 == "__OUTPUT__" ? temp.path : $0 }
                let r = FFmpegRunner.run(t.ffmpeg, args: plan.args, duration: plan.duration,
                                         register: { self.setProcess($0) },
                                         progress: { v in DispatchQueue.main.async {
                                             self.exporting = v
                                             self.exportInfo = Self.exportForecast(v, since: startedAt, temp: temp)
                                             task.progress = v
                                             task.detail = self.exportInfo ?? T("Считаю оставшееся время…")
                                         } })
                plan.cleanup()
                if r.status == 0 && !self.stopRequested {
                    try? FileManager.default.removeItem(at: url)
                    do {
                        try FileManager.default.moveItem(at: temp, to: url); ok = true
                        // субтитры не вшиты в картинку — кладём их рядом файлом .srt
                        let subs = proj.clips.filter { $0.kind == .title && $0.sub == true }
                        if !s.burnSubs, !subs.isEmpty {
                            let srt = url.deletingPathExtension().appendingPathExtension("srt")
                            try? MontageModel.srtText(subs, offset: range.0, to: range.1).write(to: srt, atomically: true, encoding: .utf8)
                        }
                    }
                    catch { failure = error.localizedDescription }
                } else if !self.stopRequested {
                    failure = r.error ?? LF("vid.ffmpegError", String(r.status))
                }
            } catch { failure = error.localizedDescription }
            try? FileManager.default.removeItem(at: temp)
            DispatchQueue.main.async {
                self.exporting = nil
                self.exportInfo = nil
                if self.stopRequested { self.exportResult = T("Вывод остановлен"); self.finishBg(task); return }
                if ok {
                    // готово: строка слева внизу показывает результат ещё несколько секунд, кнопка закрывает её
                    task.progress = 1
                    task.detail = Tf("Готово: %@", url.lastPathComponent)
                    task.onCancel = { self.finishBg(task) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { self.finishBg(task) }
                    self.exportedURL = url
                    if (toLibrary || s.addToLibrary) && epoch == self.projectEpoch { self.addFiles([url]); self.libraryQuery = "" }
                    self.exportResult = Tf("Готово: %@", url.lastPathComponent)
                    NSSound(named: NSSound.Name("Glass"))?.play()
                } else {
                    self.finishBg(task)
                    self.exportResult = failure ?? T("Не удалось сохранить")
                    if !self.exportSheetOpen { self.message = Tf("Вывод не удался: %@", self.exportResult ?? "") }
                }
            }
        }
    }
}

/// Картинка, которую ffmpeg не открывает сам (HEIC, HEIF, AVIF и т. п.), один раз переводится в PNG через ImageIO с учётом поворота из EXIF;
/// готовый файл лежит во временной папке и берётся снова, пока исходник не изменился. JPEG, PNG и другие привычные форматы идут как есть
func mtFFmpegImage(_ path: String) -> String {
    let ext = (path as NSString).pathExtension.lowercased()
    if ["jpg", "jpeg", "png", "bmp", "tif", "tiff", "gif", "webp", "tga"].contains(ext) { return path }
    let fm = FileManager.default
    let mt = ((try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    let digest = SHA256.hash(data: Data("\(path)|\(mt)".utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
    let dir = fm.temporaryDirectory.appendingPathComponent("StartForMac-images", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let out = dir.appendingPathComponent("\(digest).png")
    if fm.fileExists(atPath: out.path) { return out.path }
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return path }
    let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
    let w = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 4096, h = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 4096
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                kCGImageSourceCreateThumbnailWithTransform: true,
                                                                kCGImageSourceThumbnailMaxPixelSize: max(w, h)] as CFDictionary),
          let dst = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil) else { return path }
    CGImageDestinationAddImage(dst, cg, nil)
    return CGImageDestinationFinalize(dst) ? out.path : path
}

extension Notification.Name { static let montageMouseHeld = Notification.Name("montageMouseHeld") }
