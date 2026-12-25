import Foundation
import AppKit
import SwiftUI
import CoreImage
import Vision

// «Панель эффектов»: стопка эффектов у клипа (видео, картинка) или у корректирующего слоя. Каждый эффект действует на весь кадр,
// в своих областях (прямоугольники и овалы, можно несколько; «наоборот» — везде, кроме них), с мягким краем, и/или по маске
// «Человек и предмет». Сила эффекта и области могут меняться во времени по ключам; область может следить за предметом.
// Сборка — ffmpeg (MFxStack.lines), просмотр — движок Core Image (MFxStack.applyCI) по тем же правилам.
// Цветовые эффекты строятся из тех же фильтров, что и цвет корректирующего слоя (MontageRender.adjustmentFilters / MEngineFx.adjust),
// стили — из MFx.lookLines (у клипа с ними просмотр «запекается»).
// Сила по ключам: эффект строится с самым сильным значением из ключей и смешивается с исходным кадром по доле силы в данный момент.

/// Один эффект стопки
struct MFxItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: String = "blur"          // вид (MFxKind), стиль — "look:N"
    var on: Bool = true
    var amount: Double = 0.5           // сила или значение (диапазон — у вида)
    var regions: [MFxRegion] = []      // пусто — весь кадр
    var invert: Bool = false           // везде, кроме областей (и маски)
    var feather: Double = 0.2          // мягкость края областей, 0…1
    var keys: [MFxVKey]? = nil         // сила во времени (nil — постоянная amount)
    var useMask: Bool? = nil           // по маске «Человек и предмет» клипа (вместе с областями — складываются; с «наоборот» — всё остальное)
    var shapes: [MFxMaskRef]? = nil    // фигуры ручной маски клипа, которые берёт эффект
    var mix: Double? = nil             // смешивание с исходным кадром, 0…1 (nil — 1, эффект целиком)
    var blend: String? = nil           // режим наложения эффекта на исходный кадр (MBlend; nil — обычный)
    var every: Double? = nil           // «Вспышки»: интервал, секунды (nil — 1)
}

/// Фигура ручной маски, взятая эффектом, и как она складывается с тем, что выше (как у областей)
struct MFxMaskRef: Codable, Equatable {
    var id: UUID
    var op: Int = 0
}

/// Значение эффекта в момент t от начала клипа, секунды
struct MFxVKey: Codable, Equatable {
    var t: Double
    var v: Double
    var ease: Int? = nil               // как идёт к следующему ключу: nil/0 по прямой, 1 плавно, 2 «пружина»
}

/// Характер перехода между ключами
enum MFxEase {
    static let names = ["По прямой", "Плавно", "Пружина"]
    /// u — доля пути 0…1 → доля значения
    static func apply(_ e: Int?, _ u: Double) -> Double {
        switch e ?? 0 {
        case 1: return u * u * (3 - 2 * u)
        case 2: let v = u - 1; return 1 + 2.70158 * v * v * v + 1.70158 * v * v      // с небольшим перелётом и возвратом
        default: return u
        }
    }
    /// То же формулой ffmpeg (u — выражение)
    static func expr(_ e: Int?, _ u: String) -> String {
        switch e ?? 0 {
        case 1: return "(\(u)*\(u)*(3-2*\(u)))"
        case 2: return "(1+2.70158*pow(\(u)-1,3)+1.70158*pow(\(u)-1,2))"
        default: return u
        }
    }
}

/// Область эффекта: в долях кадра клипа (у корректирующего слоя — кадра проекта); x, y — центр, w, h — размер
struct MFxRegion: Codable, Identifiable, Equatable {
    var id = UUID()
    var ellipse: Bool = false
    var keys: [MFxRKey] = [MFxRKey()]  // один ключ — область стоит на месте
    var op: Int? = nil                 // как складывается с областями выше: nil/0 добавить, 1 вычесть, 2 пересечь, 3 кроме общего
    var shape: Int? = nil              // готовая фигура из MShapes (звезда, сердце…); nil — прямоугольник или овал по ellipse
    var pts: [Double]? = nil           // своя фигура: пары x, y в рамке области (−1…1)
}

/// Положение области в момент t от начала клипа, секунды
struct MFxRKey: Codable, Equatable {
    var t: Double = 0
    var x: Double = 0.5
    var y: Double = 0.5
    var w: Double = 0.4
    var h: Double = 0.4
    var ease: Int? = nil               // как идёт к следующему ключу (MFxEase)
}

enum MFxKind {
    struct Info {
        let range: ClosedRange<Double>
        let def: Double
        let fmt: (Double) -> String
    }

    static let blurGroup = ["blur", "mosaic", "sharpen", "motionblur"]
    static let colorGroup = ["exposure", "brightness", "contrast", "saturation", "bw", "warmth", "hue", "isolate", "opacity"]
    /// Делают кадр прозрачным: под корректирующим слоем это был бы чёрный экран, поэтому ему недоступны
    static let seeThrough = "opacity"
    static let styleGroup = ["glow", "vignette", "sepia", "negate", "grain", "shake"]
    /// Искажения кадра — те же, что в разделе «Деформация» свойств клипа
    static let warpGroup = ["ripple", "wave", "bulge", "fisheye", "twirl", "kaleido", "keyH", "keyV", "mirror", "polar"]
    static let mirrorTitles = ["Левая половина", "Правая половина", "Верхняя половина", "Нижняя половина"]
    /// Свет и вспышки — те же, что в разделе «Свет и вспышки» свойств клипа
    static let lightGroup = ["bloom", "anamorphic", "rays", "flare", "neon", "halation", "flash", "strobe"]
    /// Движок просмотра сам не рисует (готовые стили, деформация, свет и вспышки): клип «запекается»; корректирующему слою недоступно
    static func isBaked(_ k: String) -> Bool { lookIndex(k) != nil || warpGroup.contains(k) || lightGroup.contains(k) }
    /// Сила — доля смеси с исходным кадром: эффект строится во всю силу
    static let mixKinds: Set<String> = ["sepia", "negate", "polar", "opacity"]
    /// Сила меняется во времени внутри самого эффекта (не смесью с исходным кадром)
    static let selfAnimated: Set<String> = ["shake", "isolate", "mirror"]     // у «одного цвета» и «зеркала» ключей нет
    /// Новые эффекты, которые рисуются своими фильтрами (не цветом корректирующего слоя)
    static let own: Set<String> = ["motionblur", "isolate", "glow", "vignette", "sepia", "negate", "grain", "shake", "opacity"]

    static func lookIndex(_ k: String) -> Int? {
        guard k.hasPrefix("look:"), let i = Int(k.dropFirst(5)), let l = MLook(rawValue: i), l != .none else { return nil }
        return i
    }

    static func title(_ k: String) -> String {
        if let i = lookIndex(k), let l = MLook(rawValue: i) { return T("Стиль") + ": " + l.title }
        switch k {
        case "blur": return T("Размытие")
        case "mosaic": return T("Мозаика")
        case "sharpen": return T("Резкость")
        case "exposure": return T("Экспозиция")
        case "brightness": return T("Яркость")
        case "contrast": return T("Контраст")
        case "saturation": return T("Цветность")
        case "bw": return T("Чёрно-белое")
        case "warmth": return T("Теплота")
        case "hue": return T("Оттенок")
        case "motionblur": return T("Размытие движения")
        case "isolate": return T("Оставить один цвет")
        case "opacity": return T("Прозрачность")
        case "glow": return T("Свечение")
        case "vignette": return T("Виньетка")
        case "sepia": return T("Сепия")
        case "negate": return T("Негатив")
        case "grain": return T("Зерно")
        case "shake": return T("Тряска камеры")
        case "ripple": return T("Рябь")
        case "wave": return T("Волна")
        case "bulge": return T("Выпуклость")
        case "fisheye": return T("Рыбий глаз")
        case "twirl": return T("Закручивание")
        case "kaleido": return T("Калейдоскоп")
        case "keyH": return T("Перспектива по горизонтали")
        case "keyV": return T("Перспектива по вертикали")
        case "mirror": return T("Зеркало")
        case "polar": return T("Полярные координаты")
        case "bloom": return T("Рассеивание")
        case "anamorphic": return T("Анаморфные блики")
        case "rays": return T("Лучи света")
        case "flare": return T("Блики объектива")
        case "neon": return T("Неон")
        case "halation": return T("Гало")
        case "flash": return T("Вспышки")
        case "strobe": return T("Стробоскоп")
        default: return k
        }
    }

    static func icon(_ k: String) -> String {
        if lookIndex(k) != nil { return "camera.filters" }
        switch k {
        case "blur": return "drop"
        case "mosaic": return "square.grid.3x3"
        case "sharpen": return "triangle"
        case "exposure", "brightness": return "sun.max"
        case "contrast": return "circle.lefthalf.filled"
        case "saturation": return "paintpalette"
        case "bw": return "circle.righthalf.filled"
        case "warmth": return "thermometer"
        case "hue": return "dial.min"
        case "motionblur": return "wind"
        case "isolate": return "eyedropper"
        case "opacity": return "square.dashed"
        case "glow": return "sun.haze"
        case "vignette": return "circle.dashed"
        case "sepia": return "photo"
        case "negate": return "circle.lefthalf.filled.inverse"
        case "grain": return "aqi.medium"
        case "shake": return "waveform.path.ecg"
        case "ripple": return "dot.radiowaves.left.and.right"
        case "wave": return "waveform.path"
        case "bulge": return "circle.circle"
        case "fisheye": return "eye"
        case "twirl": return "tornado"
        case "kaleido": return "hexagon"
        case "keyH": return "rectangle.portrait.arrowtriangle.2.outward"
        case "keyV": return "rectangle.arrowtriangle.2.outward"
        case "mirror": return "rectangle.split.2x1"
        case "polar": return "globe"
        case "bloom": return "sun.min"
        case "anamorphic": return "minus"
        case "rays": return "sun.max.fill"
        case "flare": return "sparkle"
        case "neon": return "lightbulb"
        case "halation": return "circle.hexagongrid"
        case "flash": return "bolt"
        case "strobe": return "bolt.fill"
        default: return "sparkles"
        }
    }

    static func info(_ k: String) -> Info {
        let pct: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
        switch k {
        case "exposure": return Info(range: -3...3, def: 1, fmt: { String(format: "%+.1f", $0) })
        case "brightness": return Info(range: -1...1, def: 0.3, fmt: pct)
        case "contrast": return Info(range: 0.2...2, def: 1.3, fmt: pct)
        case "saturation": return Info(range: 0...3, def: 1.5, fmt: pct)
        case "bw": return Info(range: 0...1, def: 1, fmt: pct)
        case "warmth": return Info(range: -1...1, def: 0.4, fmt: pct)
        case "hue": return Info(range: -180...180, def: 30, fmt: { "\(Int($0.rounded()))°" })
        case "blur": return Info(range: 0...1, def: 0.4, fmt: pct)
        case "mosaic": return Info(range: 0...1, def: 0.5, fmt: pct)
        case "sharpen": return Info(range: 0...1, def: 0.5, fmt: pct)
        case "isolate": return Info(range: 0...360, def: 0, fmt: { "\(Int($0.rounded()))°" })     // какой цвет оставить (оттенок)
        case "glow", "grain": return Info(range: 0...1, def: 0.5, fmt: pct)
        case "motionblur": return Info(range: 0...1, def: 0.4, fmt: pct)
        case "vignette", "opacity": return Info(range: 0...1, def: 0.5, fmt: pct)
        case "shake": return Info(range: 0...1, def: 0.4, fmt: pct)
        case "bulge", "twirl", "keyH", "keyV": return Info(range: -1...1, def: 0.5, fmt: pct)
        case "mirror": return Info(range: 1...4, def: 1, fmt: { T(mirrorTitles[max(0, min(3, Int($0.rounded()) - 1))]) })
        case "ripple", "wave", "fisheye", "kaleido", "bloom", "anamorphic", "rays", "flare", "neon", "halation", "flash", "strobe": return Info(range: 0...1, def: 0.5, fmt: pct)
        default: return Info(range: 0...1, def: 1, fmt: pct)        // стиль, сепия, негатив: сила
        }
    }

    /// Значение, при котором эффект ничего не меняет
    static func neutral(_ k: String) -> Double { (k == "contrast" || k == "saturation") ? 1 : 0 }

    /// Цветовой эффект как цвет корректирующего слоя
    static func adj(_ kind: String, _ a: Double) -> MColorAdj {
        var k = MColorAdj()
        switch kind {
        case "blur": k.blur = max(0, a) * 20
        case "mosaic": k.mosaic = max(0, min(1, a))
        case "sharpen": k.sharpness = max(0, a) * 2
        case "exposure": k.exposure = a
        case "brightness": k.brightness = a
        case "contrast": k.contrast = a
        case "saturation": k.saturation = a
        case "bw": k.saturation = max(0, 1 - a)
        case "warmth": k.warmth = a
        case "hue": k.hue = a
        case "ripple": k.ripple = max(0, min(1, a))
        case "wave": k.wave = max(0, min(1, a))
        case "bulge": k.bulge = max(-1, min(1, a))
        case "fisheye": k.fisheye = max(0, min(1, a))
        case "twirl": k.twirl = max(-1, min(1, a))
        case "kaleido": k.kaleido = max(0, min(1, a))
        case "keyH": k.keyH = max(-1, min(1, a))
        case "keyV": k.keyV = max(-1, min(1, a))
        case "mirror": k.mirrorMode = max(1, min(4, Int(a.rounded())))
        case "polar": k.polar = true
        case "bloom": k.bloom = max(0, min(1, a))
        case "anamorphic": k.anamorphic = max(0, min(1, a))
        case "rays": k.rays = max(0, min(1, a))
        case "flare": k.flare = max(0, min(1, a))
        case "neon": k.neon = max(0, min(1, a))
        case "halation": k.halation = max(0, min(1, a))
        case "flash": k.flash = max(0, min(1, a))
        case "strobe": k.strobe = max(0, min(1, a))
        default: break
        }
        return k
    }
}

extension MFxItem {
    var animated: Bool { (keys?.count ?? 0) >= 1 }

    var sortedKeys: [MFxVKey] { (keys ?? []).sorted { $0.t < $1.t } }

    /// Значение в момент local (между ключами — по прямой)
    func value(at local: Double) -> Double {
        let ks = sortedKeys
        guard !ks.isEmpty else { return amount }
        if ks.count == 1 || local <= ks[0].t { return ks[0].v }
        for i in 0..<(ks.count - 1) where local < ks[i + 1].t {
            let a = ks[i], b = ks[i + 1]
            return a.v + (b.v - a.v) * MFxEase.apply(a.ease, min(1, max(0, (local - a.t) / max(0.001, b.t - a.t))))
        }
        return ks[ks.count - 1].v
    }

    /// С каким значением строится эффект: без ключей — amount, с ключами — самое сильное из ключей
    var buildValue: Double {
        if MFxKind.mixKinds.contains(kind) { return 1 }
        guard animated else { return amount }
        let n0 = MFxKind.neutral(kind)
        return sortedKeys.max { abs($0.v - n0) < abs($1.v - n0) }?.v ?? amount
    }

    /// Доля силы в ключах (0 — эффекта нет, 1 — во всю силу buildValue); nil — без ключей
    var factorKeys: [MFxRKey]? {
        if MFxKind.selfAnimated.contains(kind) { return nil }
        if MFxKind.mixKinds.contains(kind) {
            // смесь: доля — само значение; без ключей — один ключ с постоянной долей (если не вся сила)
            guard animated else { return amount < 0.999 ? [MFxRKey(t: 0, x: max(0, min(1, amount)), y: 0, w: 0, h: 0)] : nil }
            return sortedKeys.map { MFxRKey(t: $0.t, x: max(0, min(1, $0.v)), y: 0, w: 0, h: 0, ease: $0.ease) }
        }
        guard animated else { return nil }
        let n0 = MFxKind.neutral(kind), ref = buildValue - n0
        return sortedKeys.map { k in
            let f = abs(ref) < 1e-9 ? 0 : min(1, max(0, (k.v - n0) / ref))
            return MFxRKey(t: k.t, x: f, y: 0, w: 0, h: 0, ease: k.ease)
        }
    }

    func factor(at local: Double) -> Double {
        if MFxKind.selfAnimated.contains(kind) { return 1 }
        if MFxKind.mixKinds.contains(kind) { return max(0, min(1, value(at: local))) }
        guard animated else { return 1 }
        let n0 = MFxKind.neutral(kind), ref = buildValue - n0
        return abs(ref) < 1e-9 ? 0 : min(1, max(0, (value(at: local) - n0) / ref))
    }
}

/// Наборы эффектов: стопка под именем, хранится в настройках программы
enum MFxPresets {
    struct Preset: Codable, Identifiable {
        var id = UUID()
        var name: String
        var items: [MFxItem]
    }
    private static let key = "montage.fxPresets"
    static func load() -> [Preset] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Preset].self, from: d)) ?? []
    }
    static func save(_ p: [Preset]) {
        if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: key) }
    }
}

enum MFxStack {
    /// Буфер «Скопировать эффекты»
    static var clipboard: [MFxItem] = []
    /// Эффект, маска которого сейчас показана в окне просмотра вместо результата (только просмотр, в вывод не попадает)
    static var showMaskID: UUID?
    static func supports(_ c: MClip) -> Bool { c.kind == .video || c.kind == .image || (c.kind == .title && c.adj == true && c.hide == nil) }

    /// Включённые эффекты, которые действуют на этот клип (стили — только у видео и картинок)
    static func active(_ c: MClip) -> [MFxItem] {
        guard supports(c) else { return [] }
        return (c.fxStack ?? []).filter { $0.on && (c.adj != true || !(MFxKind.isBaked($0.kind) || $0.kind == MFxKind.seeThrough)) }
    }

    /// Маска этого эффекта: автоматическая (если выбрана) и выбранные фигуры ручной, по порядку; nil — эффект масками не ограничен
    static func maskFor(_ it: MFxItem, _ c: MClip) -> MAutoMask? {
        guard c.adj != true, var am = c.activeMask else { return nil }
        if it.useMask != true { am.dir = "" }
        let picked = (am.hand ?? []).compactMap { s -> MHandShape? in
            guard let ref = it.shapes?.first(where: { $0.id == s.id }) else { return nil }
            var x = s
            x.op = ref.op
            return x
        }
        am.hand = picked.isEmpty ? nil : picked
        return am.dir.isEmpty && picked.isEmpty ? nil : am
    }

    static func usesMask(_ it: MFxItem, _ c: MClip) -> Bool { maskFor(it, c) != nil }

    /// Сколько эффектов клипа берут маски
    static func maskUsers(_ c: MClip) -> Int { active(c).filter { usesMask($0, c) }.count }

    /// Стиль движок просмотра сам не рисует: клип «запекается»
    static func needsBake(_ c: MClip) -> Bool {
        c.adj != true && active(c).contains { MFxKind.isBaked($0.kind) }
    }

    static func sorted(_ r: MFxRegion) -> [MFxRKey] {
        r.keys.isEmpty ? [MFxRKey()] : r.keys.sorted { $0.t < $1.t }
    }

    // MARK: сборка (ffmpeg)

    /// Значение ключей во времени — дерево условий (log N шагов), между ключами по прямой
    static func lerp(_ ks: [MFxRKey], _ loc: String, n: (Double) -> String, _ f: (MFxRKey) -> Double) -> String {
        if ks.count == 1 { return "(\(n(f(ks[0]))))" }
        func seg(_ i: Int) -> String {
            let a = ks[i], b = ks[i + 1]
            return "(\(n(f(a)))+(\(n(f(b) - f(a))))*\(MFxEase.expr(a.ease, "clip((\(loc)-\(n(a.t)))/\(n(max(0.001, b.t - a.t))),0,1)")))"
        }
        func tree(_ lo: Int, _ hi: Int) -> String {
            if lo == hi { return seg(lo) }
            let mid = (lo + hi) / 2
            return "if(lt(\(loc),\(n(ks[mid + 1].t))),\(tree(lo, mid)),\(tree(mid + 1, hi)))"
        }
        return tree(0, ks.count - 2)
    }

    /// Объединение областей формулой geq (0…1); nil — областей нет
    static func regionsExpr(_ it: MFxItem, loc: String, base: String? = nil, n: (Double) -> String) -> String? {
        guard !it.regions.isEmpty else { return nil }
        let soft = n(0.01 + max(0, min(1, it.feather)) * 0.5)
        let textured = it.regions.filter { MFxShapes.isTextured($0) }.count
        var tile = 0
        let parts: [String] = it.regions.map { r in
            let ks = sorted(r)
            let cx = lerp(ks, loc, n: n) { $0.x }, cy = lerp(ks, loc, n: n) { $0.y }
            let hw = lerp(ks, loc, n: n) { max(0.01, $0.w) / 2 }, hh = lerp(ks, loc, n: n) { max(0.01, $0.h) / 2 }
            let dx = "(((X+0.5)/W-\(cx))/\(hw))", dy = "(((Y+0.5)/H-\(cy))/\(hh))"
            if MFxShapes.isTextured(r) {
                // фигура берётся из своей клетки картинки масок (ею заменён кадр, по которому считается формула)
                let tw = "floor(W/\(textured))"
                let e = "lte(abs(\(dx)),1)*lte(abs(\(dy)),1)*lum(\(tile)*\(tw)+clip((\(dx)+1)/2,0,1)*(\(tw)-1),clip((\(dy)+1)/2,0,1)*(H-1))/255"
                tile += 1
                return e
            }
            let d = r.ellipse ? "hypot(\(dx),\(dy))" : "max(abs(\(dx)),abs(\(dy)))"
            return "clip((1-\(d))/\(soft),0,1)"
        }
        var u = base ?? parts[0]
        let skip = base == nil ? 1 : 0
        for (p, r) in zip(parts.dropFirst(skip), it.regions.dropFirst(skip)) {
            switch r.op ?? 0 {
            case 1: u = "(\(u))*(1-\(p))"                 // вычесть
            case 2: u = "min(\(u),\(p))"                  // пересечь
            case 3: u = "abs((\(u))-(\(p)))"              // кроме общего
            default: u = "max(\(u),\(p))"                 // добавить
            }
        }
        return u
    }

    /// Строки схемы: вход inL, выход outL. loc — время от начала клипа в выражении geq (через T).
    /// amIns — потоки масок эффектов (по порядку эффектов с маской), уже приведённые к кадру клипа (отражение, поворот, обрезка)
    static func lines(_ c: MClip, items: [MFxItem], tag: String, inL: String, outL: String, loc: String, kw: Double,
                      amIns: [String] = [], n: (Double) -> String) -> [String] {
        guard !items.isEmpty else {
            var l = ["[\(inL)]null[\(outL)]"]
            for a in amIns { l.append("[\(a)]nullsink") }
            return l
        }
        var out: [String] = []
        // у каждого эффекта с маской — свой поток (в порядке эффектов)
        var amLabels = amIns
        var cur = inL
        for (i, it) in items.enumerated() {
            let t = "\(tag)f\(i)", nxt = i == items.count - 1 ? outL : "\(tag)n\(i)"
            let useM = !amLabels.isEmpty && usesMask(it, c)
            let amL = useM ? amLabels.removeFirst() : nil
            let reg = regionsExpr(it, loc: loc, base: useM ? "cb(X,Y)/255" : nil, n: n)
            var fk = it.factorKeys.map { lerp($0, loc, n: n) { $0.x } }
            if let mx = it.mix, mx < 0.999 { fk = fk.map { "(\($0))*\(n(max(0, mx)))" } ?? n(max(0, mx)) }
            let bm = it.blend.flatMap { MBlend(rawValue: $0) }
            // формула маски, которую считаем по кадру: области (с «наоборот», если маски нет) и доля силы
            var geqE: String?
            var postF: String?            // доля силы, когда «наоборот» применяется к маске уже после умножения
            if useM {
                geqE = reg
                postF = fk
            } else {
                var e = reg
                if let r = e, it.invert { e = "(1-\(r))" }
                if let f = fk { e = e.map { "(\($0))*(\(f))" } ?? f }
                geqE = e
            }
            let needMask = geqE != nil || useM
            out.append("[\(cur)]format=gbrap,split=\((geqE == nil ? 2 : 3) + (bm == nil ? 0 : 1))[\(t)a][\(t)b]" + (geqE == nil ? "" : "[\(t)m]") + (bm == nil ? "" : "[\(t)o]"))
            var ie = it
            ie.amount = it.buildValue
            if let li = MFxKind.lookIndex(it.kind) {
                var k = MColorAdj()
                k.look = li
                k.lookAmount = max(0, min(1, ie.amount))
                out += MFx.lookLines(k, tag: "\(t)L", inL: "\(t)b", outL: "\(t)e0", kw: kw, n: n, hasMedian: false)
            } else if MFxKind.warpGroup.contains(it.kind) {
                out += MFx.geometryLines(MFxKind.adj(it.kind, ie.amount), tag: "\(t)G", inL: "\(t)b", outL: "\(t)e0", n: n, alpha: true)
            } else if MFxKind.lightGroup.contains(it.kind) {
                var k = MFxKind.adj(it.kind, ie.amount)
                k.flashEvery = it.every ?? 1
                if k.hasLight || k.halation > 0.01 {
                    let br = k.halation > 0.01 ? [MFx.halationBranch(k, kw: kw, n: n)] : MFx.lightBranches(k, kw: kw, n: n)
                    out += MFx.screenLines(br, tag: "\(t)S", inL: "\(t)b", outL: "\(t)e0", n: n)
                } else if k.hasTiming {
                    // яркость по времени не знает прозрачности — она откладывается и возвращается
                    out.append("[\(t)b]format=gbrap,split[\(t)Ta][\(t)Tb]")
                    out.append("[\(t)Tb]alphaextract[\(t)Tl]")
                    out.append("[\(t)Ta]format=yuv444p,\(MFx.timing(k, n: n).joined(separator: ",")),format=gbrap[\(t)Tc]")
                    out.append("[\(t)Tc][\(t)Tl]alphamerge[\(t)e0]")
                } else {
                    out.append("[\(t)b]null[\(t)e0]")
                }
            } else if MFxKind.own.contains(it.kind) {
                out += ownLines(it, v: ie.amount, inL: "\(t)b", outL: "\(t)e0", tag: "\(t)o", loc: loc, kw: kw, n: n)
            } else {
                var tc = c
                tc.color = MFxKind.adj(it.kind, ie.amount); tc.vignette = nil; tc.keys = nil
                let fl = MontageRender.adjustmentFilters(tc, n: n)
                out.append("[\(t)b]\(fl.isEmpty ? "null" : fl.joined(separator: ","))[\(t)e0]")
            }
            // размер после эффекта (мозаика) приводится к исходному
            out.append("[\(t)e0][\(t)a]scale2ref=flags=neighbor[\(t)e1x][\(t)a1]")
            if let b = bm {
                // эффект накладывается на исходный кадр выбранным режимом (как «Наложение» у клипа)
                out.append("[\(t)e1x]format=gbrap[\(t)e1y]")
                out.append("[\(t)e1y][\(t)o]blend=all_mode=\(b.rawValue):shortest=1:c3_expr=B[\(t)e1]")
            } else {
                out.append("[\(t)e1x]null[\(t)e1]")
            }
            var ref = "\(t)a1"
            var mask: String?
            if let me = geqE {
                // формула считается на кадре вчетверо меньше и растягивается
                let small = "[\(t)m]format=gray,scale=w='max(16,trunc(iw/4))':h='max(16,trunc(ih/4))'"
                let polys = it.regions.compactMap { MFxShapes.polygon($0) }
                let src = "\(t)q"
                if !polys.isEmpty, let png = MFxShapes.atlas(polys, soft: 0.01 + max(0, min(1, it.feather)) * 0.5) {
                    // кадр нужен только ради размера и времени: его место занимает картинка масок фигур
                    out.append(small + "[\(t)s0]")
                    out.append("movie=filename='\(png)',format=gray[\(t)s1]")
                    out.append("[\(t)s1][\(t)s0]scale2ref=flags=bilinear[\(t)s2][\(t)s3]")
                    out.append("[\(t)s3][\(t)s2]blend=all_expr=B[\(src)]")
                } else {
                    out.append(small + "[\(src)]")
                }
                if let a = amL {
                    // маска идёт вторым каналом: области складываются с ней по порядку
                    out.append("[\(a)]format=gray[\(t)p0]")
                    out.append("[\(t)p0][\(src)]scale2ref=flags=bilinear[\(t)p1][\(t)q1]")
                    out.append("[\(t)q1][\(t)p1]mergeplanes=0x001010:yuv444p,geq=lum='255*(\(me))':cb=128:cr=128,extractplanes=y[\(t)m1]")
                } else {
                    out.append("[\(src)]geq=lum='255*(\(me))'[\(t)m1]")
                }
                out.append("[\(t)m1][\(ref)]scale2ref=flags=bilinear[\(t)m2][\(t)a2]")
                ref = "\(t)a2"; mask = "\(t)m2"
            } else if let a = amL {
                out.append("[\(a)]format=gray[\(t)p0]")
                out.append("[\(t)p0][\(ref)]scale2ref=flags=bilinear[\(t)p1][\(t)a3]")
                ref = "\(t)a3"; mask = "\(t)p1"
            }
            if amL != nil, var mm = mask {
                if it.invert { out.append("[\(mm)]negate[\(t)p3]"); mm = "\(t)p3" }
                if let f = postF { out.append("[\(mm)]geq=lum='lum(X,Y)*(\(f))'[\(t)p4]"); mm = "\(t)p4" }
                mask = mm
            }
            if it.kind == MFxKind.seeThrough, needMask, let mm = mask {
                // прозрачность по маске — прямо в альфа-канал (maskedmerge по маске берёт альфу целиком, а не по яркости)
                out.append("[\(t)e1]nullsink")
                out.append("[\(mm)]format=gray,negate[\(t)k0]")
                out.append("[\(ref)]format=gbrap,split[\(t)k1][\(t)k2]")
                out.append("[\(t)k2]alphaextract[\(t)k3]")
                out.append("[\(t)k3][\(t)k0]blend=all_mode=multiply[\(t)k4]")
                out.append("[\(t)k1][\(t)k4]alphamerge[\(nxt)]")
            } else if needMask, let mm = mask {
                out.append("[\(mm)]format=gbrap[\(t)m3]")
                out.append("[\(t)e1]format=gbrap[\(t)e2]")
                out.append("[\(ref)][\(t)e2][\(t)m3]maskedmerge[\(nxt)]")
            } else {
                out.append("[\(ref)]nullsink")
                out.append("[\(t)e1]format=gbrap[\(nxt)]")
            }
            cur = nxt
        }
        return out
    }

    /// Цвет оттенка h (градусы) при полной насыщенности и яркости
    static func hueRGB(_ h: Double) -> (r: Double, g: Double, b: Double) {
        let x = ((h.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 60
        let i = Int(x), f = x - Double(i)
        switch i {
        case 0: return (1, f, 0)
        case 1: return (1 - f, 1, 0)
        case 2: return (0, 1, f)
        case 3: return (0, 1 - f, 1)
        case 4: return (f, 0, 1)
        default: return (1, 0, 1 - f)
        }
    }
    static let isoSim = 0.35, isoBlend = 0.2
    static let sepiaM: [Double] = [0.393, 0.769, 0.189, 0.349, 0.686, 0.168, 0.272, 0.534, 0.131]

    /// Тряска: смещение окна кадра (−1…1 по осям) во времени u
    static func shakeXY(_ u: Double) -> (Double, Double) {
        (0.6 * sin(u * 31) + 0.4 * sin(u * 17 + 1), 0.6 * sin(u * 27 + 2) + 0.4 * sin(u * 13 + 0.5))
    }

    /// Свои фильтры новых эффектов: вход inL, выход outL (размер может немного отличаться — дальше приводится к исходному)
    static func ownLines(_ it: MFxItem, v: Double, inL: String, outL: String, tag: String, loc: String, kw: Double, n: (Double) -> String) -> [String] {
        let a = max(0, min(1, v))
        switch it.kind {
        case "motionblur":
            let r = max(1, Int((a * 60 * kw).rounded()))
            return ["[\(inL)]avgblur=sizeX=\(r):sizeY=1[\(outL)]"]
        case "isolate":
            let c = hueRGB(v)
            let hex = String(format: "0x%02X%02X%02X", Int(c.r * 255), Int(c.g * 255), Int(c.b * 255))
            return ["[\(inL)]format=gbrp,colorhold=color=\(hex):similarity=\(n(isoSim)):blend=\(n(isoBlend)),format=gbrap[\(outL)]"]
        case "glow":
            return ["[\(inL)]format=gbrap,split[\(tag)0][\(tag)1]",
                    "[\(tag)1]curves=all='0/0 0.6/0 1/1',gblur=sigma=\(n((10 + a * 40) * kw))[\(tag)2]",
                    "[\(tag)0][\(tag)2]blend=all_mode=screen:all_opacity=\(n(min(1, a * 1.5))):c3_expr=A[\(outL)]"]
        case "vignette":
            return ["[\(inL)]vignette=angle=\(n(0.2 + a * 0.9)):mode=forward:eval=init[\(outL)]"]
        case "sepia":
            let m = sepiaM.map { n($0) }
            return ["[\(inL)]colorchannelmixer=rr=\(m[0]):rg=\(m[1]):rb=\(m[2]):gr=\(m[3]):gg=\(m[4]):gb=\(m[5]):br=\(m[6]):bg=\(m[7]):bb=\(m[8])[\(outL)]"]
        case "negate":
            return ["[\(inL)]negate[\(outL)]"]
        case "opacity":
            return ["[\(inL)]format=gbrap,colorchannelmixer=aa=0[\(outL)]"]
        case "grain":
            return ["[\(inL)]noise=alls=\(Int((a * 50).rounded())):allf=t+u[\(outL)]"]
        case "shake":
            // кадр чуть увеличивается, окно ходит по нему; размах — значение (по ключам — во времени) от самого сильного
            let amax = max(0.01, it.animated ? (it.sortedKeys.map { $0.v }.max() ?? a) : a)
            let z = 1 + 0.12 * min(1, amax)
            let tl = loc.replacingOccurrences(of: "T", with: "t")
            let amp = it.animated ? "(\(lerp(it.sortedKeys.map { MFxRKey(t: $0.t, x: max(0, $0.v) / amax, y: 0, w: 0, h: 0, ease: $0.ease) }, tl, n: n) { $0.x }))" : "1"
            let sx = "(0.6*sin(\(tl)*31)+0.4*sin(\(tl)*17+1))", sy = "(0.6*sin(\(tl)*27+2)+0.4*sin(\(tl)*13+0.5))"
            return ["[\(inL)]scale=w='trunc(iw*\(n(z))/2)*2':h='trunc(ih*\(n(z))/2)*2',crop=w='trunc(iw/\(n(z))/2)*2':h='trunc(ih/\(n(z))/2)*2':x='(iw-ow)/2*(1+\(amp)*\(sx))':y='(ih-oh)/2*(1+\(amp)*\(sy))'[\(outL)]"]
        default:
            return ["[\(inL)]null[\(outL)]"]
        }
    }

    /// Свои эффекты в просмотре; nil — эффект рисуется цветом (как у корректирующего слоя)
    static func ownCI(_ it: MFxItem, v: Double, _ src: CIImage, local: Double) -> CIImage? {
        guard MFxKind.own.contains(it.kind) else { return nil }
        let ext = src.extent
        let a = max(0, min(1, v)), kw = Double(ext.width) / 1920
        switch it.kind {
        case "motionblur":
            return src.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: a * 60 * kw, kCIInputAngleKey: 0]).cropped(to: ext)
        case "isolate":
            return src.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": 32, "inputCubeData": isoCube(v),
                                                                               "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
        case "glow":
            let bright = src.applyingFilter("CIToneCurve", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0.3, y: 0),
                                                                         "inputPoint2": CIVector(x: 0.6, y: 0), "inputPoint3": CIVector(x: 0.8, y: 0.5),
                                                                         "inputPoint4": CIVector(x: 1, y: 1)])
            let o = CGFloat(min(1, a * 1.5))
            let bl = MEngineTrans.blur(bright, CGFloat((10 + a * 40) * kw))
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: o, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: o, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0, y: 0, z: o, w: 0)])
            return bl.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: src]).cropped(to: ext)
        case "vignette":
            let ang = 0.2 + a * 0.9
            return src.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: ang * 1.6, kCIInputRadiusKey: 2.2 - ang]).cropped(to: ext)
        case "sepia":
            let m = sepiaM.map { CGFloat($0) }
            return src.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: m[0], y: m[1], z: m[2], w: 0),
                                                                    "inputGVector": CIVector(x: m[3], y: m[4], z: m[5], w: 0),
                                                                    "inputBVector": CIVector(x: m[6], y: m[7], z: m[8], w: 0)]).cropped(to: ext)
        case "negate":
            return src.applyingFilter("CIColorInvert").cropped(to: ext)
        case "opacity":
            return CIImage(color: .clear).cropped(to: ext)
        case "grain":
            // шум меняется от кадра к кадру: сдвиг случайной картинки по времени
            let off = CGFloat(Int(local * 25) % 97) * 37
            let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
                .transformed(by: CGAffineTransform(translationX: off, y: off * 0.7))
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0), "inputGVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
                                                              "inputBVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0)])
                .cropped(to: ext)
            let mixed = noise.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: src]).cropped(to: ext)
            return mixed.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: src, kCIInputTimeKey: 1 - a * 0.8]).cropped(to: ext)
        case "shake":
            let amax = max(0.01, it.animated ? (it.sortedKeys.map { $0.v }.max() ?? a) : a)
            let z = 1 + 0.12 * min(1, amax)
            let amp = it.animated ? max(0, it.value(at: local)) / amax : 1
            let (sx, sy) = shakeXY(local)
            let W = ext.width, H = ext.height
            let dx = (z - 1) * W / 2 * CGFloat(amp * sx), dy = (z - 1) * H / 2 * CGFloat(amp * sy)
            let cx = ext.midX, cy = ext.midY
            let t = CGAffineTransform(translationX: -cx, y: -cy).concatenating(CGAffineTransform(scaleX: CGFloat(z), y: CGFloat(z)))
                .concatenating(CGAffineTransform(translationX: cx - dx, y: cy + dy))
            return src.clampedToExtent().transformed(by: t).cropped(to: ext)
        default:
            return nil
        }
    }

    private static var isoCubes: [Int: Data] = [:]
    private static let isoLock = NSLock()

    /// Таблица «оставить один цвет» — та же формула, что у colorhold в ffmpeg: близкие к цвету точки остаются, прочие становятся серыми
    static func isoCube(_ hue: Double) -> Data {
        let key = Int(hue.rounded())
        isoLock.lock(); defer { isoLock.unlock() }
        if let d = isoCubes[key] { return d }
        let c = hueRGB(hue), d = 32
        var cube = [Float](repeating: 1, count: d * d * d * 4)
        for bi in 0..<d { for gi in 0..<d { for ri in 0..<d {
            let r = Double(ri) / Double(d - 1), g = Double(gi) / Double(d - 1), b = Double(bi) / Double(d - 1)
            let dr = r - c.r, dg = g - c.g, db = b - c.b
            let diff = ((dr * dr + dg * dg + db * db) / 3).squareRoot()
            let tt = min(1, max(0, (diff - isoSim) / isoBlend))
            let avg = (r + g + b) / 3
            let i = ((bi * d + gi) * d + ri) * 4
            cube[i] = Float(avg * tt + r * (1 - tt)); cube[i + 1] = Float(avg * tt + g * (1 - tt)); cube[i + 2] = Float(avg * tt + b * (1 - tt))
        } } }
        let data = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        if isoCubes.count > 40 { isoCubes.removeAll() }
        isoCubes[key] = data
        return data
    }

    /// Маска «Человек и предмет» для эффектов, в сборке: те же отражение, поворот и обрезка, что у кадра клипа (строка фильтров без меток)
    static func maskGeometry(_ c: MClip, n: (Double) -> String) -> String {
        var f = ["format=gray"]
        if c.flipH == true { f.append("hflip") }
        if c.flipV == true { f.append("vflip") }
        switch (c.rot ?? 0) % 4 {
        case 1: f.append("transpose=1")
        case 2: f.append("hflip,vflip")
        case 3: f.append("transpose=2")
        default: break
        }
        if !c.animCrop, let k = c.crop, k.isActive {
            let wf = max(0.1, 1 - k.l - k.r), hf = max(0.1, 1 - k.t - k.b)
            f.append("crop=w=trunc(iw*\(n(wf))/2)*2:h=trunc(ih*\(n(hf))/2)*2:x=trunc(iw*\(n(k.l))/2)*2:y=trunc(ih*\(n(k.t))/2)*2")
        }
        return f.joined(separator: ",")
    }

    // MARK: просмотр (Core Image)

    static func rect(_ r: MFxRegion, _ local: Double) -> (x: Double, y: Double, w: Double, h: Double) {
        let ks = sorted(r)
        func lerp(_ f: (MFxRKey) -> Double) -> Double {
            guard ks.count > 1 else { return f(ks[0]) }
            if local <= ks[0].t { return f(ks[0]) }
            for i in 0..<(ks.count - 1) where local < ks[i + 1].t {
                let a = ks[i], b = ks[i + 1]
                return f(a) + (f(b) - f(a)) * MFxEase.apply(a.ease, min(1, max(0, (local - a.t) / max(0.001, b.t - a.t))))
            }
            return f(ks[ks.count - 1])
        }
        return (lerp { $0.x }, lerp { $0.y }, lerp { $0.w }, lerp { $0.h })
    }

    /// Маска эффекта на кадр ext; nil — весь кадр во всю силу. am — маска «Человек и предмет», уже приведённая к кадру
    static func maskCI(_ it: MFxItem, local: Double, ext: CGRect, am: CIImage?) -> CIImage? {
        let f = it.factor(at: local) * max(0, min(1, it.mix ?? 1))
        if it.regions.isEmpty && am == nil && f >= 0.999 && !it.animated { return nil }
        let full = CGRect(origin: .zero, size: ext.size)
        var m: CIImage
        func fit(_ a: CIImage) -> CIImage {
            let an = a.transformed(by: CGAffineTransform(translationX: -a.extent.minX, y: -a.extent.minY))
            return an.transformed(by: CGAffineTransform(scaleX: ext.width / max(1, an.extent.width), y: ext.height / max(1, an.extent.height))).cropped(to: full)
        }
        if it.regions.isEmpty {
            m = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: full)
        } else {
            let mw = max(16, Int(ext.width) / 4), mh = max(16, Int(ext.height) / 4)
            let soft = 0.01 + max(0, min(1, it.feather)) * 0.5
            let rs = it.regions.map { r -> (Bool, Double, Double, Double, Double, Int, [UInt8]?) in
                let q = rect(r, local)
                return (r.ellipse, q.x, q.y, max(0.01, q.w) / 2, max(0.01, q.h) / 2, r.op ?? 0, MFxShapes.polygon(r).map { MFxShapes.texture($0, soft: soft) })
            }
            func value(_ k: Int, _ fx: Double, _ fy: Double) -> Double {
                let r = rs[k]
                let dx = (fx - r.1) / r.3, dy = (fy - r.2) / r.4
                let d = r.0 ? (dx * dx + dy * dy).squareRoot() : max(abs(dx), abs(dy))
                return r.6.map { MFxShapes.sample($0, dx, dy) } ?? min(1, max(0, (1 - d) / soft))
            }
            func image(_ f: (Double, Double) -> Double) -> CIImage? {
                var px = [UInt8](repeating: 0, count: mw * mh)
                for y in 0..<mh {
                    let fy = (Double(y) + 0.5) / Double(mh)
                    for x in 0..<mw { px[y * mw + x] = UInt8(f((Double(x) + 0.5) / Double(mw), fy) * 255) }
                }
                return MEngineFx.grayImage(px, w: mw, h: mh)?.transformed(by: CGAffineTransform(scaleX: ext.width / CGFloat(mw), y: ext.height / CGFloat(mh)))
            }
            if let a = am {
                // сначала маски клипа, затем области по порядку
                m = fit(a)
                for k in rs.indices { if let g = image({ value(k, $0, $1) }) { m = MHand.combine(m, g, rs[k].5) } }
            } else {
                guard let g = image({ fx, fy in
                    var u = value(0, fx, fy)
                    for k in rs.indices.dropFirst() {
                        let v = value(k, fx, fy)
                        switch rs[k].5 {
                        case 1: u = u * (1 - v)
                        case 2: u = min(u, v)
                        case 3: u = abs(u - v)
                        default: u = max(u, v)
                        }
                    }
                    return u
                }) else { return nil }
                m = g
            }
        }
        if it.regions.isEmpty, let a = am { m = fit(a) }
        if it.invert && (am != nil || !it.regions.isEmpty) { m = m.applyingFilter("CIColorInvert").cropped(to: full) }
        if f < 0.999 {
            m = m.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(f), y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: CGFloat(f), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(f), w: 0)]).cropped(to: full)
        }
        return m.transformed(by: CGAffineTransform(translationX: ext.minX, y: ext.minY))
    }

    /// Стопка на кадре: effect — как эффект рисуется на всём кадре (с данным значением)
    static func applyCI(_ im: CIImage, _ c: MClip, local: Double, am: [UUID: CIImage] = [:], effect: (MFxItem, CIImage) -> CIImage) -> CIImage {
        var out = im
        let ext = im.extent
        for it in active(c) where !MFxKind.isBaked(it.kind) {
            var ie = it
            ie.amount = it.buildValue
            let mk = maskCI(it, local: local, ext: ext, am: am[it.id])
            if it.id == showMaskID {
                // «Показать маску»: белое — эффект действует, чёрное — нет
                return (mk ?? CIImage(color: CIColor(red: 1, green: 1, blue: 1))).cropped(to: ext)
            }
            var e = effect(ie, out).cropped(to: ext)
            if let b = it.blend.flatMap({ MBlend(rawValue: $0) }) {
                e = e.applyingFilter(blendFilter(b), parameters: [kCIInputBackgroundImageKey: out]).cropped(to: ext)
            }
            if let m = mk {
                out = e.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: out, kCIInputMaskImageKey: m]).cropped(to: ext)
            } else {
                out = e
            }
        }
        return out
    }

    static func blendFilter(_ b: MBlend) -> String {
        switch b {
        case .multiply: return "CIMultiplyBlendMode"
        case .screen: return "CIScreenBlendMode"
        case .overlay: return "CIOverlayBlendMode"
        case .softlight: return "CISoftLightBlendMode"
        case .hardlight: return "CIHardLightBlendMode"
        case .lighten: return "CILightenBlendMode"
        case .darken: return "CIDarkenBlendMode"
        case .difference: return "CIDifferenceBlendMode"
        case .exclusion: return "CIExclusionBlendMode"
        case .addition: return "CIAdditionCompositing"
        case .dodge: return "CIColorDodgeBlendMode"
        case .burn: return "CIColorBurnBlendMode"
        }
    }

    /// Эффект у клипа (кадр клипа, до размера и места)
    static func applyClipCI(_ im: CIImage, _ c: MClip, local: Double, ratio: CGFloat, am: [UUID: CIImage]) -> CIImage {
        applyCI(im, c, local: local, am: am) { it, src in
            if let o = ownCI(it, v: it.amount, src, local: local) { return o }
            var tc = c
            tc.color = MFxKind.adj(it.kind, it.amount); tc.vignette = nil; tc.keys = nil
            return MEngineColor.apply(src, tc, local: 0, ratio: ratio)
        }
    }

    /// Эффект у корректирующего слоя (всё, что собрано под ним)
    static func applyAdjCI(_ im: CIImage, _ c: MClip, local: Double, sc: MEngineScene) -> CIImage {
        applyCI(im, c, local: local) { it, src in
            if let o = ownCI(it, v: it.amount, src, local: local) { return o }
            var tc = c
            tc.color = MFxKind.adj(it.kind, it.amount); tc.vignette = nil; tc.keys = nil
            return MEngineFx.adjust(src, tc, sc: sc)
        }
    }
}

// MARK: правки

extension MontageModel {
    func fxStackEdit(_ id: UUID, _ f: (inout [MFxItem]) -> Void) {
        edit(id) { c in
            var s = c.fxStack ?? []
            f(&s)
            c.fxStack = s.isEmpty ? nil : s
        }
    }

    func fxItemEdit(_ id: UUID, _ item: UUID, _ f: (inout MFxItem) -> Void) {
        fxStackEdit(id) { s in
            if let i = s.firstIndex(where: { $0.id == item }) { f(&s[i]) }
        }
    }

    func fxAdd(_ id: UUID, kind: String) {
        checkpoint()
        var it = MFxItem()
        it.kind = kind
        it.amount = MFxKind.info(kind).def
        fxStackEdit(id) { $0.append(it) }
        MFxPanelState.shared.item = it.id
        MFxPanelState.shared.region = nil
    }

    /// Другой вид эффекта: области, маска, «наоборот» и мягкость остаются; значение — по умолчанию нового вида
    func fxChangeKind(_ id: UUID, _ item: UUID, kind: String) {
        checkpoint()
        fxItemEdit(id, item) { it in
            guard it.kind != kind else { return }
            it.kind = kind
            it.amount = MFxKind.info(kind).def
            it.keys = nil
        }
    }

    func fxDuplicate(_ id: UUID, _ item: UUID) {
        checkpoint()
        var newID: UUID?
        fxStackEdit(id) { s in
            guard let i = s.firstIndex(where: { $0.id == item }) else { return }
            var copy = s[i]
            copy.id = UUID()
            copy.regions = copy.regions.map { var r = $0; r.id = UUID(); return r }
            s.insert(copy, at: i + 1)
            newID = copy.id
        }
        if let n = newID { MFxPanelState.shared.item = n; MFxPanelState.shared.region = nil }
    }

    func fxRemove(_ id: UUID, _ item: UUID) {
        checkpoint()
        fxStackEdit(id) { $0.removeAll { $0.id == item } }
    }

    func fxMove(_ id: UUID, _ item: UUID, by d: Int) {
        checkpoint()
        fxStackEdit(id) { s in
            guard let i = s.firstIndex(where: { $0.id == item }) else { return }
            let j = i + d
            guard j >= 0, j < s.count else { return }
            s.swapAt(i, j)
        }
    }

    // MARK: сила по ключам

    /// Значение эффекта: без ключей — просто значение; с ключами — ключ на указателе (новый или ближайший в пределах 0,05 с)
    func fxSetAmount(_ id: UUID, _ item: UUID, _ v: Double) {
        guard let c = clip(id) else { return }
        let t = keyLocal(c)
        fxItemEdit(id, item) { it in
            guard var ks = it.keys, !ks.isEmpty else { it.amount = v; return }
            let old = ks.first { abs($0.t - t) < 0.05 }
            ks.removeAll { abs($0.t - t) < 0.05 }
            ks.append(MFxVKey(t: t, v: v, ease: old?.ease ?? 1))
            it.keys = ks.sorted { $0.t < $1.t }
        }
    }

    /// Ключ силы на указателе: поставить (с текущим значением) или убрать
    func fxToggleAmountKey(_ id: UUID, _ item: UUID) {
        guard let c = clip(id) else { return }
        checkpoint()
        let t = keyLocal(c)
        fxItemEdit(id, item) { it in
            var ks = it.keys ?? []
            if ks.contains(where: { abs($0.t - t) < 0.05 }) {
                let v = it.value(at: t)
                ks.removeAll { abs($0.t - t) < 0.05 }
                if ks.isEmpty { it.amount = v }
            } else {
                ks.append(MFxVKey(t: t, v: it.value(at: t), ease: 1))
            }
            it.keys = ks.isEmpty ? nil : ks.sorted { $0.t < $1.t }
        }
    }

    func fxClearAmountKeys(_ id: UUID, _ item: UUID) {
        guard let c = clip(id) else { return }
        checkpoint()
        let t = keyLocal(c)
        fxItemEdit(id, item) { it in
            it.amount = it.value(at: t)
            it.keys = nil
        }
    }

    /// Правка ключа силы: новое время (от начала клипа) и/или значение. Ключ, оказавшийся на месте другого, заменяет его
    func fxEditAmountKey(_ id: UUID, _ item: UUID, at t0: Double, t: Double? = nil, v: Double? = nil) {
        guard let c = clip(id) else { return }
        let nt = min(max(0, t ?? t0), c.duration)
        fxItemEdit(id, item) { it in
            guard var ks = it.keys, let i = ks.firstIndex(where: { abs($0.t - t0) < 0.0005 }) else { return }
            var k = ks.remove(at: i)
            k.t = nt
            if let v = v { k.v = v }
            ks.removeAll { abs($0.t - nt) < 0.02 }
            ks.append(k)
            it.keys = ks.sorted { $0.t < $1.t }
        }
    }

    func fxDeleteAmountKey(_ id: UUID, _ item: UUID, at t0: Double) {
        checkpoint()
        fxItemEdit(id, item) { it in
            guard var ks = it.keys, let i = ks.firstIndex(where: { abs($0.t - t0) < 0.0005 }) else { return }
            let v = ks[i].v
            ks.remove(at: i)
            if ks.isEmpty { it.amount = v }
            it.keys = ks.isEmpty ? nil : ks
        }
    }

    /// Время ключа области; ключ, оказавшийся на месте другого, заменяет его
    func fxEditRegionKey(_ id: UUID, _ item: UUID, _ region: UUID, at t0: Double, t: Double) {
        guard let c = clip(id) else { return }
        let nt = min(max(0, t), c.duration)
        fxRegionEdit(id, item, region) { r in
            var ks = r.keys
            guard let i = ks.firstIndex(where: { abs($0.t - t0) < 0.0005 }) else { return }
            var k = ks.remove(at: i)
            k.t = nt
            ks.removeAll { abs($0.t - nt) < 0.02 }
            ks.append(k)
            r.keys = ks.sorted { $0.t < $1.t }
        }
    }

    /// Удаление ключа области (последний не удаляется: область остаётся там, где он стоит)
    func fxDeleteRegionKey(_ id: UUID, _ item: UUID, _ region: UUID, at t0: Double) {
        checkpoint()
        fxRegionEdit(id, item, region) { r in
            guard r.keys.count > 1, let i = r.keys.firstIndex(where: { abs($0.t - t0) < 0.0005 }) else { return }
            r.keys.remove(at: i)
            if r.keys.count == 1 { r.keys[0].t = 0 }
        }
    }

    func fxSetAmountKeyEase(_ id: UUID, _ item: UUID, at t0: Double, _ e: Int) {
        checkpoint()
        fxItemEdit(id, item) { it in
            guard var ks = it.keys, let i = ks.firstIndex(where: { abs($0.t - t0) < 0.0005 }) else { return }
            ks[i].ease = e
            it.keys = ks
        }
    }

    func fxSetRegionKeyEase(_ id: UUID, _ item: UUID, _ region: UUID, at t0: Double, _ e: Int) {
        checkpoint()
        fxRegionEdit(id, item, region) { r in
            if let i = r.keys.firstIndex(where: { abs($0.t - t0) < 0.0005 }) { r.keys[i].ease = e }
        }
    }

    func fxSetRegionOp(_ id: UUID, _ item: UUID, _ region: UUID, _ op: Int) {
        checkpoint()
        fxRegionEdit(id, item, region) { $0.op = op == 0 ? nil : op }
    }

    // MARK: наборы эффектов (сохраняются на этом Mac, общие для всех проектов)

    func fxSavePreset(_ id: UUID) {
        guard let c = clip(id), let s = c.fxStack, !s.isEmpty else { return }
        guard let name = askMontageName(T("Название набора эффектов"), initial: s.map { MFxKind.title($0.kind) }.joined(separator: " + ")),
              !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var all = MFxPresets.load()
        all.removeAll { $0.name == name }
        all.append(MFxPresets.Preset(name: name, items: s))
        MFxPresets.save(all)
        message = Tf("Набор «%@» сохранён", name)
    }

    /// Набор — в конец стопки всех выбранных клипов (как «Вставить эффекты»)
    func fxApplyPreset(_ p: MFxPresets.Preset) {
        let keep = MFxStack.clipboard
        MFxStack.clipboard = p.items
        fxPaste()
        MFxStack.clipboard = keep
    }

    // MARK: по ритму музыки

    /// Ключи силы по битам музыки под клипом: на бите — значение эффекта, сразу после — спад до «без эффекта» (вспышка, тряска, наезд по ритму)
    func fxBeatKeys(_ id: UUID, _ item: UUID, every: Int) {
        guard let c = clip(id), let it = c.fxStack?.first(where: { $0.id == item }) else { return }
        let music = project.clips.filter { $0.kind == .audio && !$0.isRev && $0.start < c.end && $0.end > c.start }
            .max { min($0.end, c.end) - max($0.start, c.start) < min($1.end, c.end) - max($1.start, c.start) }
        guard let mu = music else { message = T("Положите на стол музыку под этим клипом"); return }
        guard !bgBusy(clip: id) else { message = T("Для этого клипа уже идёт работа — ход слева внизу"); return }
        let n0 = MFxKind.neutral(it.kind)
        var peak = it.animated ? it.buildValue : it.amount
        if MFxKind.mixKinds.contains(it.kind) { peak = it.animated ? (it.sortedKeys.map { $0.v }.max() ?? 1) : it.amount }
        if abs(peak - n0) < 0.01 { peak = MFxKind.info(it.kind).def }
        let task = startBg(T("Ищу биты музыки…"), clip: id)
        let path = mu.path, lo = mu.inPoint, hi = mu.outPoint, ms = mu.start, sp = mu.speed, cs = c.start, dur = c.duration
        let step = max(1, every)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = MBeats.detect(path: path, from: lo, to: hi)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.finishBg(task)
                if task.cancelled { return }
                guard let r = r else { self.message = T("В музыке не удалось найти ритм"); return }
                let all = r.beats.map { ms + ($0 - lo) / sp - cs }.filter { $0 >= 0 && $0 <= dur }
                let beats = stride(from: 0, to: all.count, by: step).map { all[$0] }
                guard !beats.isEmpty else { self.message = T("Под клипом нет битов музыки"); return }
                var ks: [MFxVKey] = [MFxVKey(t: 0, v: n0)]
                for (i, b) in beats.enumerated() {
                    let gap = i + 1 < beats.count ? beats[i + 1] - b : 0.6
                    let decay = max(0.08, min(0.3, gap * 0.6))
                    if b - 0.03 > (ks.last?.t ?? 0) + 0.01 { ks.append(MFxVKey(t: b - 0.03, v: n0)) }
                    ks.removeAll { abs($0.t - b) < 0.005 }
                    ks.append(MFxVKey(t: b, v: peak, ease: 1))
                    ks.append(MFxVKey(t: min(dur, b + decay), v: n0))
                }
                self.checkpoint()
                self.fxItemEdit(id, item) { $0.keys = ks.sorted { $0.t < $1.t } }
                self.message = Tf("Эффект по ритму: битов %@", "\(beats.count)")
            }
        }
    }

    // MARK: копирование эффектов

    /// Эффекты выбранного клипа — в буфер «Панели эффектов»
    func fxCopy(_ id: UUID) {
        guard let c = clip(id), let s = c.fxStack, !s.isEmpty else { return }
        MFxStack.clipboard = s
        message = Tf("Скопировано эффектов: %@", "\(s.count)")
    }

    /// Эффекты из буфера — в конец стопки всех выбранных клипов (стили к корректирующему слою не добавляются)
    func fxPaste() {
        let src = MFxStack.clipboard
        guard !src.isEmpty else { return }
        let ids = selectedIDs.filter { id in clip(id).map { MFxStack.supports($0) && !isLocked($0) } ?? false }
        guard !ids.isEmpty else { message = T("Выберите на столе видео, картинку или корректирующий слой"); return }
        checkpoint()
        for id in ids {
            guard let c = clip(id) else { continue }
            let add = src.filter { c.adj != true || !MFxKind.isBaked($0.kind) }.map { it -> MFxItem in
                var x = it
                x.id = UUID()
                x.regions = x.regions.map { var r = $0; r.id = UUID(); return r }
                if c.kind != .video { x.useMask = nil; x.shapes = nil }
                return x
            }
            fxStackEdit(id) { $0 += add }
        }
        message = Tf("Эффекты вставлены в клипов: %@", "\(ids.count)")
    }

    /// Перейти к соседнему ключу (dir −1 — к предыдущему, +1 — к следующему)
    func fxJumpKey(_ id: UUID, times: [Double], dir: Int) {
        guard let c = clip(id) else { return }
        let t = keyLocal(c)
        let target = dir < 0 ? times.filter { $0 < t - 0.02 }.max() : times.filter { $0 > t + 0.02 }.min()
        if let x = target { playhead = c.start + x }
    }

    // MARK: области

    func fxAddRegion(_ id: UUID, _ item: UUID, ellipse: Bool, shape: Int? = nil) {
        checkpoint()
        var r = MFxRegion()
        r.ellipse = ellipse
        r.shape = shape
        // следующая область — чуть в стороне, чтобы не легла ровно на прежнюю
        let cnt = clip(id)?.fxStack?.first { $0.id == item }?.regions.count ?? 0
        let off = Double(cnt % 4) * 0.08
        r.keys = [MFxRKey(t: 0, x: 0.5 + off, y: 0.5 + off * 0.6, w: 0.35, h: 0.35)]
        fxItemEdit(id, item) { $0.regions.append(r) }
        MFxPanelState.shared.region = r.id
    }

    /// Другая форма области: место, размер и ключи остаются
    func fxSetShape(_ id: UUID, _ item: UUID, _ region: UUID, ellipse: Bool, shape: Int?) {
        checkpoint()
        fxItemEdit(id, item) { it in
            if let i = it.regions.firstIndex(where: { $0.id == region }) {
                it.regions[i].ellipse = ellipse; it.regions[i].shape = shape; it.regions[i].pts = nil
            }
        }
    }

    func fxRemoveRegion(_ id: UUID, _ item: UUID, _ region: UUID) {
        checkpoint()
        fxItemEdit(id, item) { $0.regions.removeAll { $0.id == region } }
    }

    private func fxRegionEdit(_ id: UUID, _ item: UUID, _ region: UUID, _ f: (inout MFxRegion) -> Void) {
        fxItemEdit(id, item) { it in
            if let i = it.regions.firstIndex(where: { $0.id == region }) { f(&it.regions[i]) }
        }
    }

    /// Перенос области: пока ключ один — область стоит на новом месте всё время клипа; если ключей несколько, ставится ключ на указателе
    func fxSetRegion(_ id: UUID, _ item: UUID, _ region: UUID, x: Double, y: Double, w: Double, h: Double) {
        guard let c = clip(id) else { return }
        let t = keyLocal(c)
        fxRegionEdit(id, item, region) { r in
            var ks = r.keys
            let old = r.keys.first { abs($0.t - t) < 0.05 }
            let nk = MFxRKey(t: t, x: min(1.2, max(-0.2, x)), y: min(1.2, max(-0.2, y)), w: min(2, max(0.02, w)), h: min(2, max(0.02, h)), ease: old?.ease ?? 1)
            if ks.count <= 1 {
                var k = nk
                k.t = ks.first?.t ?? 0
                ks = [k]
            } else {
                ks.removeAll { abs($0.t - t) < 0.05 }
                ks.append(nk)
                ks.sort { $0.t < $1.t }
            }
            r.keys = ks
        }
    }

    /// Ключ области на указателе: поставить (там, где область сейчас) или убрать. Первый ключ превращает «стоит на месте» в движение
    func fxToggleRegionKey(_ id: UUID, _ item: UUID, _ region: UUID) {
        guard let c = clip(id) else { return }
        checkpoint()
        let t = keyLocal(c)
        fxRegionEdit(id, item, region) { r in
            let cur = MFxStack.rect(r, t)
            var ks = r.keys
            if ks.count > 1, ks.contains(where: { abs($0.t - t) < 0.05 }) {
                ks.removeAll { abs($0.t - t) < 0.05 }
            } else if !ks.contains(where: { abs($0.t - t) < 0.05 }) {
                ks.append(MFxRKey(t: t, x: cur.x, y: cur.y, w: cur.w, h: cur.h, ease: 1))
            }
            r.keys = ks.sorted { $0.t < $1.t }
        }
    }

    /// Убрать движение: область остаётся там, где она на указателе
    func fxClearRegionKeys(_ id: UUID, _ item: UUID, _ region: UUID) {
        guard let c = clip(id) else { return }
        checkpoint()
        let t = keyLocal(c)
        fxRegionEdit(id, item, region) { r in
            let cur = MFxStack.rect(r, t)
            r.keys = [MFxRKey(t: 0, x: cur.x, y: cur.y, w: cur.w, h: cur.h)]
        }
    }

    // MARK: слежение

    /// Область следит за предметом по всему клипу (от указателя вперёд и назад). У видео — по самому клипу; у корректирующего слоя — по видео под ним
    func fxTrackRegion(_ id: UUID, _ item: UUID, _ region: UUID) {
        guard let c = clip(id), let it = c.fxStack?.first(where: { $0.id == item }),
              let reg = it.regions.first(where: { $0.id == region }), let tools = ToolsManager.shared.tools else { return }
        let t0 = playhead
        guard t0 >= c.start, t0 < c.end - 0.2 else { message = T("Поставьте указатель внутри клипа"); return }
        let r0 = MFxStack.rect(reg, t0 - c.start)
        typealias R = (x: Double, y: Double, w: Double, h: Double)
        var toSrc: (R) -> R
        var toOwn: (R) -> R
        let v: MClip
        if c.adj == true {
            let under = project.clips.filter { $0.kind == .video && $0.track < c.track && $0.start <= t0 && $0.end > t0 + 0.2 }.max { $0.track < $1.track }
            guard let u = under else { message = T("Под слоем в этом месте нет видео"); return }
            v = u
            // область — в долях кадра проекта; Vision смотрит кадры ролика, который может стоять в кадре не целиком
            let PW = Double(project.width), PH = Double(project.height)
            let fr = frameRect(v) ?? CGRect(x: 0, y: 0, width: PW, height: PH)
            let fx0 = Double(fr.minX) / PW, fy0 = Double(fr.minY) / PH, fw = max(0.001, Double(fr.width) / PW), fh = max(0.001, Double(fr.height) / PH)
            let cr = (v.crop?.isActive == true) ? v.crop! : MCrop()
            let cw = max(0.01, 1 - cr.l - cr.r), ch = max(0.01, 1 - cr.t - cr.b)
            toSrc = { r in (cr.l + (r.x - fx0) / fw * cw, cr.t + (r.y - fy0) / fh * ch, r.w / fw * cw, r.h / fh * ch) }
            toOwn = { r in (fx0 + (r.x - cr.l) / cw * fw, fy0 + (r.y - cr.t) / ch * fh, r.w / cw * fw, r.h / ch * fh) }
        } else {
            guard c.kind == .video, c.freeze != true else { message = T("Следить можно только в видео"); return }
            guard (c.rot ?? 0) % 4 == 0 else { message = T("У повёрнутого клипа слежение не работает"); return }
            v = c
            // область — в долях кадра клипа после отражения и обрезки
            let cr = (!c.animCrop && c.crop?.isActive == true) ? c.crop! : MCrop()
            let cw = max(0.01, 1 - cr.l - cr.r), ch = max(0.01, 1 - cr.t - cr.b)
            let fh = c.flipH == true, fv = c.flipV == true
            toSrc = { r in
                var x = cr.l + r.x * cw, y = cr.t + r.y * ch
                if fh { x = 1 - x }
                if fv { y = 1 - y }
                return (x, y, r.w * cw, r.h * ch)
            }
            toOwn = { r in
                var x = r.x, y = r.y
                if fh { x = 1 - x }
                if fv { y = 1 - y }
                return ((x - cr.l) / cw, (y - cr.t) / ch, r.w / cw, r.h / ch)
            }
        }
        let back = max(0, t0 - max(c.start, v.start)), ahead = min(c.end, v.end) - t0
        let srcStart = v.inPoint + (t0 - v.start) * v.speed
        let path = v.path, speed = v.speed, ffmpeg = tools.ffmpeg
        let step = 0.1
        let clipStart = c.start
        guard !bgBusy(clip: id) else { message = T("Для этого клипа уже идёт работа — ход слева внизу"); return }
        let task = startBg(T("Слежу за предметом…"), clip: id)
        task.progress = 0
        let s0 = toSrc(r0)
        let conv = toOwn
        Task.detached { [model = self] in
            let found = await MFxTracker.around(ffmpeg: ffmpeg, path: path, srcMark: srcStart, back: back, ahead: ahead, speed: speed, step: step,
                                                start: s0, task: task)
            var keys: [MFxRKey] = [MFxRKey(t: t0 - clipStart, x: r0.x, y: r0.y, w: r0.w, h: r0.h)]
            for (i, q) in found {
                let o = conv(q)
                keys.append(MFxRKey(t: t0 - clipStart + Double(i) * step, x: o.x, y: o.y, w: o.w, h: o.h))
            }
            keys.sort { $0.t < $1.t }
            let result = MFxTracker.thin(keys)
            await MainActor.run {
                model.finishBg(task)
                if task.cancelled { return }
                guard let cur = model.clip(id), abs(cur.start - clipStart) < 0.001 else {
                    model.message = T("Слой изменился, пока шло слежение — результат не применён"); return
                }
                guard result.count >= 2 else { model.message = T("Не удалось проследить за предметом: поставьте рамку точно на предмет и попробуйте ещё раз"); return }
                model.checkpoint()
                model.fxRegionEdit(id, item, region) { r in
                    let from = result[0].t      // ключи раньше прослеженного (если назад предмет потерялся) остаются
                    var ks = r.keys.count <= 1 ? [] : r.keys.filter { $0.t < from - 0.001 }
                    ks.append(contentsOf: result)
                    r.keys = ks.sorted { $0.t < $1.t }
                }
                model.message = String(format: T("Рамка следит за предметом: ключей %d"), result.count)
            }
        }
    }
}

/// Слежение за предметом по кадрам ролика (Vision): рамки в долях кадра исходника, сверху вниз
enum MFxTracker {
    typealias R = (x: Double, y: Double, w: Double, h: Double)

    static func track(ffmpeg: URL, path: String, srcStart: Double, span: Double, speed: Double, step: Double,
                      start: R, task: MBgTask, backFrames: Int? = nil, part: (Double, Double) = (0, 1)) async -> [(Int, R)] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("montage-fxtrack-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = Process()
        p.executableURL = ffmpeg
        p.arguments = ["-v", "error", "-ss", String(format: "%.3f", srcStart), "-t", String(format: "%.3f", span * speed), "-i", path,
                       "-vf", String(format: "fps=%.4f,scale=640:-2", 1 / (step * speed)), "-q:v", "3", dir.appendingPathComponent("%05d.jpg").path]
        p.standardInput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        let all = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".jpg") }.sorted()
        let files = backFrames.map { Array(all.prefix($0 + 1).reversed()) } ?? all     // назад: первым идёт кадр под указателем
        var out: [(Int, R)] = []
        guard files.count >= 2 else { return out }
        let handler = VNSequenceRequestHandler()
        var obs = VNDetectedObjectObservation(boundingBox: CGRect(x: start.x - start.w / 2, y: 1 - start.y - start.h / 2, width: start.w, height: start.h))
        for (i, f) in files.enumerated() where i > 0 {
            if task.cancelled { break }
            guard let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(f) as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { break }
            let req = VNTrackObjectRequest(detectedObjectObservation: obs)
            req.trackingLevel = .accurate
            do { try handler.perform([req], on: img) } catch { break }
            guard let res = req.results?.first as? VNDetectedObjectObservation, res.confidence > 0.25 else { break }
            obs = res
            let b = res.boundingBox
            out.append((i, (Double(b.midX), Double(1 - b.midY), Double(b.width), Double(b.height))))
            if i % 5 == 0 {
                let pr = part.0 + (part.1 - part.0) * Double(i) / Double(files.count)
                await MainActor.run { task.progress = pr; task.detail = String(format: T("кадр %d из %d"), i, files.count) }
            }
        }
        return out
    }

    /// Слежение по всему клипу: от кадра под указателем вперёд до конца и назад до начала.
    /// back и ahead — секунды до и после указателя; номера кадров в ответе: назад — отрицательные, по порядку времени
    static func around(ffmpeg: URL, path: String, srcMark: Double, back: Double, ahead: Double, speed: Double, step: Double,
                       start: R, task: MBgTask) async -> [(Int, R)] {
        let n = max(0, Int(back / step + 0.001))
        let mid = back / max(0.001, back + ahead)
        var before: [(Int, R)] = [], after: [(Int, R)] = []
        if ahead >= step * 2 {
            after = await track(ffmpeg: ffmpeg, path: path, srcStart: srcMark, span: ahead, speed: speed, step: step,
                                start: start, task: task, part: (0, 1 - mid))
        }
        if n >= 1, !task.cancelled {
            before = await track(ffmpeg: ffmpeg, path: path, srcStart: max(0, srcMark - Double(n) * step * speed), span: (Double(n) + 0.5) * step,
                                 speed: speed, step: step, start: start, task: task, backFrames: n, part: (1 - mid, 1))
        }
        let b = keepShape(before, start: start).map { (-$0.0, $0.1) }.reversed()
        return Array(b) + keepShape(after, start: start)
    }

    /// Слежение двигает фигуру, а её пропорции не трогает: ширина и высота меняются только вместе, по росту предмета
    /// (рамка распознавания на глаз «гуляет», поэтому рост сглаживается по соседним кадрам)
    static func keepShape(_ found: [(Int, R)], start: R) -> [(Int, R)] {
        let area = max(1e-6, start.w * start.h)
        let sc = found.map { min(2.5, max(0.4, ($0.1.w * $0.1.h / area).squareRoot())) }
        return found.enumerated().map { i, f in
            let win = sc[max(0, i - 3)...min(sc.count - 1, i + 3)]
            let s = win.reduce(0, +) / Double(win.count)
            return (f.0, (f.1.x, f.1.y, start.w * s, start.h * s))
        }
    }

    /// Лишние ключи (область и так идёт по прямой между соседями) убираются
    static func thin(_ k: [MFxRKey]) -> [MFxRKey] {
        guard k.count > 2 else { return k }
        func dev(_ a: MFxRKey, _ b: MFxRKey, _ m: MFxRKey) -> Double {
            let u = (m.t - a.t) / max(0.0001, b.t - a.t)
            return max(abs(a.x + (b.x - a.x) * u - m.x), abs(a.y + (b.y - a.y) * u - m.y),
                       abs(a.w + (b.w - a.w) * u - m.w), abs(a.h + (b.h - a.h) * u - m.h))
        }
        var out = [k[0]]
        var anchor = 0
        for i in 1..<(k.count - 1) {
            let ok = (anchor + 1...i).allSatisfy { dev(k[anchor], k[i + 1], k[$0]) < 0.004 }
            if !ok { out.append(k[i]); anchor = i }
        }
        out.append(k[k.count - 1])
        return out
    }
}

// MARK: окно

extension MFxStack {
    /// Цвет области по номеру: один и тот же в панели и на кадре
    static func regionColor(_ j: Int) -> Color {
        let all: [(Double, Double, Double)] = [(1.0, 0.82, 0.10), (0.20, 0.82, 0.95), (1.0, 0.45, 0.70),
                                               (0.45, 0.88, 0.40), (1.0, 0.60, 0.25), (0.70, 0.62, 1.0)]
        let c = all[j % all.count]
        return Color(red: c.0, green: c.1, blue: c.2)
    }
}

final class MFxPanelState: ObservableObject {
    static let shared = MFxPanelState()
    @Published var open = false
    @Published var item: UUID?          // раскрытый эффект: его области видны в окне просмотра
    @Published var region: UUID?        // выбранная область
    @Published var maskShown: UUID?     // эффект, маска которого показана в окне просмотра
    @Published var drawing: UUID?       // эффект, для которого сейчас рисуют свою фигуру
    @Published var draft: [CGPoint] = []   // нарисованное: доли кадра клипа
}

final class MFxPanelWindow: NSObject, NSWindowDelegate {
    static let shared = MFxPanelWindow()
    private var window: NSWindow?

    func show(_ m: MontageModel) {
        model = m
        MFxPanelState.shared.open = true
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let maxH = (NSScreen.main?.visibleFrame.height ?? 900) - 60
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: min(680, maxH)),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = T("Панель эффектов")
        w.contentView = NSHostingView(rootView: MFxPanelView(m: m, st: MFxPanelState.shared))
        w.minSize = NSSize(width: 430, height: 360)
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.delegate = self
        if !MWindowPlace.apply(w, "MontageFxPanel") { w.center() }
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        MFxPanelState.shared.open = false
        MFxPanelState.shared.drawing = nil; MFxPanelState.shared.draft = []
        if MFxStack.showMaskID != nil { MFxStack.showMaskID = nil; MFxPanelState.shared.maskShown = nil; model?.requestFrame(delay: 0) }
    }
    private weak var model: MontageModel?
}

struct MFxPanelView: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var st: MFxPanelState
    @State private var openKeys: Set<String> = []      // раскрытые списки ключей (силы — "v"+id эффекта, области — "r"+id области)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let c = m.selected, MFxStack.supports(c) {
                HStack {
                    Text(c.name.isEmpty ? T("Клип") : c.name).font(.headline).lineLimit(1)
                    Spacer()
                    Button { m.fxCopy(c.id) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.plain).disabled((c.fxStack ?? []).isEmpty)
                        .help(T("Скопировать эффекты этого клипа"))
                    Button { m.fxPaste() } label: { Image(systemName: "doc.on.clipboard") }
                        .buttonStyle(.plain).disabled(MFxStack.clipboard.isEmpty)
                        .help(T("Вставить скопированные эффекты во все выбранные клипы (добавятся в конец списка)"))
                    presetMenu(c)
                    addMenu(c)
                }
                Text(c.adj == true ? T("Корректирующий слой: эффекты действуют на всё, что лежит под ним.")
                                   : T("Эффекты действуют на этот клип, сверху вниз по списку."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                let items = c.fxStack ?? []
                if items.isEmpty {
                    Spacer()
                    Text(T("Эффектов пока нет. Нажмите «Добавить эффект»."))
                        .foregroundColor(.secondary).frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                                card(c, it, index: i, count: items.count)
                            }
                        }
                    }
                }
            } else {
                Spacer()
                Text(T("Выберите на столе видео, картинку или корректирующий слой"))
                    .foregroundColor(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Пункты видов эффекта (для «Добавить» и для замены)
    @ViewBuilder
    private func kindItems(_ c: MClip, _ pick: @escaping (String) -> Void) -> some View {
        ForEach(MFxKind.blurGroup, id: \.self) { k in Button(MFxKind.title(k)) { pick(k) } }
        Divider()
        ForEach(MFxKind.colorGroup.filter { c.adj != true || $0 != MFxKind.seeThrough }, id: \.self) { k in Button(MFxKind.title(k)) { pick(k) } }
        Divider()
        ForEach(MFxKind.styleGroup, id: \.self) { k in Button(MFxKind.title(k)) { pick(k) } }
        if c.adj != true {
            Divider()
            Menu(T("Деформация")) {
                ForEach(MFxKind.warpGroup, id: \.self) { k in Button(MFxKind.title(k)) { pick(k) } }
            }
            Menu(T("Свет и вспышки")) {
                ForEach(MFxKind.lightGroup, id: \.self) { k in Button(MFxKind.title(k)) { pick(k) } }
            }
            Menu(T("Стиль")) {
                ForEach(MLook.allCases.filter { $0 != .none }) { l in
                    Button(l.title) { pick("look:\(l.rawValue)") }
                }
            }
        }
    }

    /// Наборы: сохранить стопку клипа под именем, применить, удалить
    private func presetMenu(_ c: MClip) -> some View {
        let all = MFxPresets.load()
        return Menu {
            Button(T("Сохранить эффекты клипа как набор…")) { m.fxSavePreset(c.id) }
                .disabled((c.fxStack ?? []).isEmpty)
            if !all.isEmpty {
                Divider()
                ForEach(all) { p in
                    Button(p.name) { m.fxApplyPreset(p) }
                }
                Divider()
                Menu(T("Удалить набор")) {
                    ForEach(all) { p in
                        Button(p.name) {
                            mConfirmClear(Tf("Удалить набор «%@»?", p.name),
                                          T("Набор будет удалён из списка наборов на этом Mac — для всех проектов. Эффекты, уже добавленные в клипы, останутся.")) {
                                MFxPresets.save(MFxPresets.load().filter { $0.id != p.id })
                                m.objectWillChange.send()
                            }
                        }
                    }
                }
            }
        } label: { Image(systemName: "star.square.on.square") }
            .menuStyle(.borderlessButton).fixedSize()
            .help(T("Наборы эффектов: сохранить эффекты клипа под именем и добавлять их другим клипам одним щелчком"))
    }

    private func addMenu(_ c: MClip) -> some View {
        Menu {
            kindItems(c) { k in m.fxAdd(c.id, kind: k) }
        } label: {
            Label(T("Добавить эффект"), systemImage: "plus")
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    // MARK: карточка эффекта

    /// Цвет группы эффекта: размытие — синий, цвет — оранжевый, стили — фиолетовый, готовые стили — розовый
    private func groupColor(_ kind: String) -> Color {
        if MFxKind.lookIndex(kind) != nil { return .pink }
        if MFxKind.blurGroup.contains(kind) { return .blue }
        if MFxKind.colorGroup.contains(kind) { return .orange }
        if MFxKind.warpGroup.contains(kind) { return .green }
        if MFxKind.lightGroup.contains(kind) { return .yellow }
        return .purple
    }

    /// Свёрнутая карточка: что настроено, одной строкой
    private func summary(_ it: MFxItem) -> String {
        var parts = [MFxKind.info(it.kind).fmt(it.value(at: 0))]
        if !it.regions.isEmpty { parts.append(Tf("областей: %@", "\(it.regions.count)")) }
        else if it.useMask == true || it.shapes?.isEmpty == false { parts.append(T("по маске")) }
        else { parts.append(T("весь кадр")) }
        if it.animated { parts.append("◆") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func card(_ c: MClip, _ it: MFxItem, index: Int, count: Int) -> some View {
        let open = st.item == it.id
        let col = groupColor(it.kind)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    st.item = open ? nil : it.id
                    st.region = nil
                } label: {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .bold))
                        .frame(width: 14, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundColor(.secondary)
                Image(systemName: MFxKind.icon(it.kind)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(col))
                VStack(alignment: .leading, spacing: 1) {
                    // название — это и выбор вида: эффект можно заменить другим, области и маска останутся
                    Menu {
                        kindItems(c) { k in m.fxChangeKind(c.id, it.id, kind: k) }
                    } label: {
                        Text(MFxKind.title(it.kind)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(T("Заменить эффект другим: области, маска и мягкость края останутся"))
                    if !open { Text(summary(it)).font(.caption).foregroundColor(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(get: { it.on }, set: { v in m.fxItemEdit(c.id, it.id) { $0.on = v } }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.mini).help(T("Включить или выключить эффект"))
                Menu {
                    Button(T("Выше (раньше в цепочке)")) { m.fxMove(c.id, it.id, by: -1) }.disabled(index == 0)
                    Button(T("Ниже (позже в цепочке)")) { m.fxMove(c.id, it.id, by: 1) }.disabled(index == count - 1)
                    Button(T("Копия эффекта")) { m.fxDuplicate(c.id, it.id) }
                    Divider()
                    Button(T("Удалить эффект")) {
                        mConfirmClear(Tf("Удалить эффект «%@»?", MFxKind.title(it.kind)),
                                      T("Эффект и его области будут удалены только у этого клипа. Вернуть можно сочетанием ⌘Z.")) {
                            m.fxRemove(c.id, it.id)
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(T("Порядок, копия, удаление"))
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(col.opacity(open ? 0.16 : 0.07))
            .contentShape(Rectangle())
            .onTapGesture { st.item = open ? nil : it.id; st.region = nil }
            if open {
                VStack(alignment: .leading, spacing: 10) { details(c, it) }
                    .padding(8)
            }
        }
        .background(Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(open ? col.opacity(0.7) : Color.primary.opacity(0.12), lineWidth: open ? 1.5 : 1))
        .opacity(it.on ? 1 : 0.55)
    }

    /// Блок настроек с заголовком
    private func block<V: View, A: View>(_ title: String, _ icon: String, @ViewBuilder accessory: () -> A, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title.uppercased()).font(.system(size: 10.5, weight: .bold)).kerning(0.6)
                Spacer()
                accessory()
            }
            .foregroundColor(.secondary)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    /// Кнопки ключей: к предыдущему, поставить/убрать на указателе, к следующему
    private func keyButtons(_ c: MClip, times: [Double], onKey: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 2) {
            Button { m.fxJumpKey(c.id, times: times, dir: -1) } label: { Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).disabled(times.isEmpty).help(T("К предыдущему ключу"))
            Button(action: toggle) {
                Image(systemName: onKey ? "diamond.fill" : "diamond").foregroundColor(onKey ? .yellow : .secondary)
            }
            .buttonStyle(.plain)
            .help(onKey ? T("Убрать ключ на указателе") : T("Поставить ключ на указателе: значение будет меняться во времени между ключами"))
            Button { m.fxJumpKey(c.id, times: times, dir: 1) } label: { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).disabled(times.isEmpty).help(T("К следующему ключу"))
        }
    }

    @ViewBuilder
    private func details(_ c: MClip, _ it: MFxItem) -> some View {
        let local = m.keyLocal(c)
        block(T("Эффект"), "slider.horizontal.3", accessory: { EmptyView() }) {
            strength(c, it, local: local)
            mixing(c, it)
        }
        block(T("Где действует"), "viewfinder", accessory: {
            Toggle(T("Показать маску"), isOn: Binding(get: { st.maskShown == it.id }, set: { v in
                st.maskShown = v ? it.id : nil
                MFxStack.showMaskID = st.maskShown
                m.requestFrame(delay: 0)
            }))
            .toggleStyle(.checkbox).font(.caption)
            .help(T("Только в окне просмотра: белое — эффект действует, чёрное — нет, серое — частично. На вывод не влияет."))
        }) {
            place(c, it, local: local)
        }
    }

    /// Сила эффекта и её ключи
    @ViewBuilder
    private func strength(_ c: MClip, _ it: MFxItem, local: Double) -> some View {
        let inf = MFxKind.info(it.kind)
        let isLook = MFxKind.lookIndex(it.kind) != nil
        let cur = it.value(at: local)
        let vTimes = it.sortedKeys.map { $0.t }
        if it.kind == "mirror" {
            Picker("", selection: Binding(get: { Int(cur.rounded()) }, set: { m.fxSetAmount(c.id, it.id, Double($0)) })) {
                ForEach(1...4, id: \.self) { i in Text(T(MFxKind.mirrorTitles[i - 1])).tag(i) }
            }
            .labelsHidden()
        } else {
            HStack(spacing: 6) {
                slider(isLook || MFxKind.mixKinds.contains(it.kind) ? T("Сила") : (it.kind == "isolate" ? T("Цвет") : T("Значение")),
                       cur, inf.range, inf.fmt(cur), def: inf.def) { v in m.fxSetAmount(c.id, it.id, v) }
            }
        }
        if it.kind == "flash" {
            HStack(spacing: 6) {
                slider(T("Интервал"), it.every ?? 1, 0.2...4, String(format: "%.1f ", it.every ?? 1) + T("с"), def: 1) { v in
                    m.fxItemEdit(c.id, it.id) { $0.every = v }
                }
            }
        }
        if it.kind == "isolate" {
            HStack(spacing: 6) {
                Text("").frame(width: 84)
                LinearGradient(colors: stride(from: 0.0, through: 360.0, by: 30).map { h in let q = MFxStack.hueRGB(h); return Color(red: q.r, green: q.g, blue: q.b) },
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 6).clipShape(Capsule())
                Text("").frame(width: 66)
            }
        } else if it.kind != "mirror" {
            HStack(spacing: 8) {
                Text(T("Во времени")).font(.caption).frame(width: 84, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
                keyButtons(c, times: vTimes, onKey: vTimes.contains { abs($0 - local) < 0.05 }) { m.fxToggleAmountKey(c.id, it.id) }
                Menu {
                    ForEach([1, 2, 4], id: \.self) { e in
                        Button(e == 1 ? T("На каждый бит") : (e == 2 ? T("На каждый 2-й бит") : T("На каждый такт (4 бита)"))) {
                            if it.animated {
                                mConfirmClear(T("Заменить ключи силы?"), T("Нынешние ключи силы этого эффекта будут заменены ключами по ритму музыки, только у этого клипа. Вернуть можно сочетанием ⌘Z.")) {
                                    m.fxBeatKeys(c.id, it.id, every: e)
                                }
                            } else {
                                m.fxBeatKeys(c.id, it.id, every: e)
                            }
                        }
                    }
                } label: { Image(systemName: "metronome") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(T("По ритму музыки: на каждом бите эффект вспыхивает во всю силу и быстро спадает (ключи ставятся сами; музыка — звуковой клип под этим клипом)"))
                Spacer()
            }
        }
        if it.animated {
            HStack {
                Button {
                    let k = "v" + it.id.uuidString
                    if openKeys.contains(k) { openKeys.remove(k) } else { openKeys.insert(k) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: openKeys.contains("v" + it.id.uuidString) ? "chevron.down" : "chevron.right").frame(width: 10)
                        Text(Tf("Ключей: %@ — значение меняется во времени", "\(vTimes.count)"))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(T("Убрать ключи")) {
                    mConfirmClear(T("Убрать ключи силы?"), T("Ключи силы этого эффекта будут удалены только у этого клипа; останется значение на указателе. Вернуть можно сочетанием ⌘Z.")) {
                        m.fxClearAmountKeys(c.id, it.id)
                    }
                }
                .controlSize(.small)
            }
            MFxKeyStrip(m: m, clipID: c.id, times: vTimes) { t0, nt in m.fxEditAmountKey(c.id, it.id, at: t0, t: nt) }
            if openKeys.contains("v" + it.id.uuidString) {
                ForEach(Array(it.sortedKeys.enumerated()), id: \.offset) { i, k in
                    HStack(spacing: 6) {
                        keyTime(c, k.t, local: local) { nt in m.fxEditAmountKey(c.id, it.id, at: k.t, t: nt) }
                        Slider(value: Binding(get: { k.v }, set: { v in m.fxEditAmountKey(c.id, it.id, at: k.t, v: v) }), in: inf.range)
                        Text(inf.fmt(k.v)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 44, alignment: .trailing)
                        easeMenu(k.ease, last: i == vTimes.count - 1) { e in m.fxSetAmountKeyEase(c.id, it.id, at: k.t, e) }
                        Button {
                            mConfirmClear(Tf("Удалить ключ %@?", "\(i + 1)"), T("Ключ будет удалён только у этого эффекта. Вернуть можно сочетанием ⌘Z.")) {
                                m.fxDeleteAmountKey(c.id, it.id, at: k.t)
                            }
                        } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить ключ"))
                    }
                    .padding(.leading, 14)
                    .contentShape(Rectangle())
                    .onTapGesture { m.playhead = c.start + k.t }
                }
            }
        }
    }

    /// Смешивание и наложение — под раскрывающейся строкой; если что-то изменено, это видно в ней самой
    @ViewBuilder
    private func mixing(_ c: MClip, _ it: MFxItem) -> some View {
        let key = "m" + it.id.uuidString
        let open = openKeys.contains(key)
        let pct = "\(Int(((it.mix ?? 1) * 100).rounded()))%"
        Button {
            if open { openKeys.remove(key) } else { openKeys.insert(key) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 10)
                Text(T("Смешивание и наложение"))
                if !open && (it.mix != nil || it.blend != nil) {
                    Text(pct + " · " + (MBlend(rawValue: it.blend ?? "")?.title ?? T("Обычное"))).foregroundColor(.accentColor)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).font(.caption).foregroundColor(.secondary)
        if open {
            slider(T("Смешивание"), it.mix ?? 1, 0...1, pct, def: 1) { v in
                m.fxItemEdit(c.id, it.id) { $0.mix = v >= 0.999 ? nil : v }
            }
            .help(T("Сколько эффекта подмешивается к исходному кадру: 100% — эффект целиком, 50% — наполовину"))
            HStack(spacing: 6) {
                Text(T("Наложение")).font(.caption).frame(width: 84, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
                Picker("", selection: Binding<String>(get: { it.blend ?? "" }, set: { v in m.fxItemEdit(c.id, it.id) { $0.blend = v.isEmpty ? nil : v } })) {
                    Text(T("Обычное")).tag("")
                    Divider()
                    ForEach(MBlend.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden().fixedSize()
                .help((MBlend(rawValue: it.blend ?? "")?.help) ?? T("Как результат эффекта ложится на исходный кадр: обычно (заменяет) или смешиванием цветов — экран, умножение, перекрытие и другие"))
                Spacer()
            }
        }
    }

    /// Где действует: маска человека, области, край
    @ViewBuilder
    private func place(_ c: MClip, _ it: MFxItem, local: Double) -> some View {
        if c.kind == .video { maskChoice(c, it) }
        let masked = MFxStack.usesMask(it, c)
        if it.regions.isEmpty && !masked {
            Text(T("На весь кадр. Добавьте область, чтобы эффект действовал только в ней."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(it.regions.enumerated()), id: \.element.id) { j, r in
            regionRow(c, it, r, j, local: local)
        }
        HStack(spacing: 8) {
            if st.drawing == it.id {
                Button { m.fxFinishDrawing(c.id, it.id) } label: { Label(T("Готово"), systemImage: "checkmark") }
                    .disabled(st.draft.count < 3)
                Button(T("Отмена")) { m.fxCancelDrawing() }
                Text(T("Рисуйте в окне просмотра")).font(.caption).foregroundColor(.secondary)
            } else {
                Menu {
                    Button { m.fxAddRegion(c.id, it.id, ellipse: false) } label: { Label(T("Прямоугольник"), systemImage: "rectangle") }
                    Button { m.fxAddRegion(c.id, it.id, ellipse: true) } label: { Label(T("Овал"), systemImage: "circle") }
                    ForEach(MFxShapes.extra, id: \.self) { k in
                        Button { m.fxAddRegion(c.id, it.id, ellipse: false, shape: k) } label: { Label(T(MShapes.names[k]), systemImage: MFxShapes.icons[k] ?? "square") }
                    }
                    Divider()
                    Button { m.fxStartDrawing(it.id) } label: { Label(T("Нарисовать свою"), systemImage: "scribble") }
                } label: { Label(T("Добавить область"), systemImage: "plus") }
                    .fixedSize()
            }
            Spacer()
            if !it.regions.isEmpty {
                Image(systemName: "questionmark.circle").foregroundColor(.secondary)
                    .help(T("Области тянутся мышкой в окне просмотра, квадратик в углу меняет размер. «Ромбик» ставит ключ: между ключами область плавно движется."))
            }
        }
        .controlSize(.small)
        if !it.regions.isEmpty || masked {
            Divider()
            if !it.regions.isEmpty {
                slider(T("Мягкость края"), it.feather, 0...1, "\(Int((it.feather * 100).rounded()))%", def: 0.2) { v in
                    m.fxItemEdit(c.id, it.id) { $0.feather = v }
                }
            }
            Toggle(!masked ? T("Наоборот: везде, кроме областей")
                   : it.regions.isEmpty ? T("Наоборот: по фону") : T("Наоборот: везде, кроме маски и областей"),
                   isOn: Binding(get: { it.invert }, set: { v in m.fxItemEdit(c.id, it.id) { $0.invert = v } }))
                .toggleStyle(.checkbox)
        }
    }

    /// Маски клипа, которые берёт эффект: автоматическая и каждая фигура ручной
    @ViewBuilder
    private func maskChoice(_ c: MClip, _ it: MFxItem) -> some View {
        let hasAuto = c.amask?.dir.isEmpty == false
        let autoOn = hasAuto && it.useMask == true
        let shapes = c.amask?.hand ?? []
        let none = T("Сначала сделайте маску в настройках клипа. Чтобы она сама ничего не делала с кадром, выберите «Только для панели эффектов».")
        Toggle(T("По автоматической маске"), isOn: Binding(get: { autoOn }, set: { v in m.fxItemEdit(c.id, it.id) { $0.useMask = v ? true : nil } }))
            .toggleStyle(.checkbox).disabled(!hasAuto)
            .help(hasAuto ? T("Эффект действует только внутри маски; с «Наоборот» — только снаружи.") : none)
        if autoOn && c.activeMask?.dir.isEmpty != false {
            Text(T("Маска сейчас не действует: клип длиннее обработанного куска, развёрнут, или кадры маски удалены.")).font(.caption).foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if shapes.isEmpty {
            Toggle(T("По ручной маске"), isOn: .constant(false)).toggleStyle(.checkbox).disabled(true).help(none)
        }
        ForEach(Array(shapes.enumerated()), id: \.element.id) { j, s in
            let ref = it.shapes?.first { $0.id == s.id }
            let above = autoOn || shapes.prefix(j).contains { x in it.shapes?.contains { $0.id == x.id } == true }
            if let r = ref, above {
                Picker("", selection: Binding(get: { r.op }, set: { v in
                    m.checkpoint()
                    m.fxItemEdit(c.id, it.id) { x in if let i = x.shapes?.firstIndex(where: { $0.id == s.id }) { x.shapes?[i].op = v } }
                })) {
                    Text(T("＋ Добавить")).tag(0)
                    Text(T("− Вычесть")).tag(1)
                    Text(T("∩ Пересечь")).tag(2)
                    Text(T("⊕ Кроме общего")).tag(3)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            }
            Toggle(T("Ручная маска") + " \(j + 1) · " + MHand.name(s.kind), isOn: Binding(get: { ref != nil }, set: { v in
                m.checkpoint()
                m.fxItemEdit(c.id, it.id) { x in
                    var list = (x.shapes ?? []).filter { $0.id != s.id }
                    if v { list.append(MFxMaskRef(id: s.id)) }
                    x.shapes = list.isEmpty ? nil : list
                }
            }))
            .toggleStyle(.checkbox)
        }
    }

    /// Карточка области: номер и цвет те же, что у рамки в окне просмотра
    @ViewBuilder
    private func regionRow(_ c: MClip, _ it: MFxItem, _ r: MFxRegion, _ j: Int, local: Double) -> some View {
        let times = r.keys.count > 1 ? MFxStack.sorted(r).map { $0.t } : []
        let kOpen = openKeys.contains("r" + r.id.uuidString)
        let col = MFxStack.regionColor(j)
        let sel = st.region == r.id
        if j > 0 || MFxStack.usesMask(it, c) {
            // как эта область складывается с тем, что выше (маски и области), — между карточками
            Picker("", selection: Binding(get: { r.op ?? 0 }, set: { v in m.fxSetRegionOp(c.id, it.id, r.id, v) })) {
                Text(T("＋ Добавить")).tag(0)
                Text(T("− Вычесть")).tag(1)
                Text(T("∩ Пересечь")).tag(2)
                Text(T("⊕ Кроме общего")).tag(3)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            .help(T("Как область складывается с теми, что выше: добавить, вычесть (дырка), пересечь (только общая часть) или кроме общего (обе, но без общей части)"))
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    // щелчок по области выбирает её и раскрывает (или скрывает) её ключи
                    st.region = r.id
                    let k = "r" + r.id.uuidString
                    if openKeys.contains(k) { openKeys.remove(k) } else { openKeys.insert(k) }
                } label: {
                    HStack(spacing: 6) {
                        Text("\(j + 1)").font(.system(size: 11, weight: .bold)).foregroundColor(.black)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(col))
                        Text(T("Область") + " \(j + 1)").font(.system(size: 12, weight: sel ? .bold : .medium))
                        if !times.isEmpty { Image(systemName: kOpen ? "chevron.down" : "chevron.right").font(.system(size: 9)).foregroundColor(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                keyButtons(c, times: times, onKey: times.contains { abs($0 - local) < 0.05 }) { m.fxToggleRegionKey(c.id, it.id, r.id) }
                Button { st.region = r.id; m.fxTrackRegion(c.id, it.id, r.id) } label: { Image(systemName: "scope") }
                    .buttonStyle(.plain)
                    .disabled(c.kind == .image)
                    .help(T("Следить за предметом: поставьте область на предмет — она пойдёт за ним сама по всему клипу, вперёд и назад от указателя"))
                Menu {
                    Button { m.fxSetShape(c.id, it.id, r.id, ellipse: false, shape: nil) } label: { Label(T("Прямоугольник"), systemImage: "rectangle") }
                    Button { m.fxSetShape(c.id, it.id, r.id, ellipse: true, shape: nil) } label: { Label(T("Овал"), systemImage: "circle") }
                    ForEach(MFxShapes.extra, id: \.self) { k in
                        Button { m.fxSetShape(c.id, it.id, r.id, ellipse: false, shape: k) } label: { Label(T(MShapes.names[k]), systemImage: MFxShapes.icons[k] ?? "square") }
                    }
                } label: {
                    Image(systemName: r.pts != nil ? "scribble" : (r.shape.flatMap { MFxShapes.icons[$0] } ?? (r.ellipse ? "circle" : "rectangle")))
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help(T("Форма области"))
                Menu {
                    Button(T("Убрать движение")) {
                        mConfirmClear(Tf("Убрать движение области %@?", "\(j + 1)"), T("Ключи этой области будут удалены, она останется там, где стоит на указателе. Вернуть можно сочетанием ⌘Z.")) {
                            m.fxClearRegionKeys(c.id, it.id, r.id)
                        }
                    }
                    .disabled(r.keys.count <= 1)
                    Button(T("Удалить область")) {
                        mConfirmClear(Tf("Удалить область %@?", "\(j + 1)"), T("Область будет удалена только у этого эффекта. Вернуть можно сочетанием ⌘Z.")) {
                            m.fxRemoveRegion(c.id, it.id, r.id)
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            if !times.isEmpty {
                MFxKeyStrip(m: m, clipID: c.id, times: times) { t0, nt in m.fxEditRegionKey(c.id, it.id, r.id, at: t0, t: nt) }
            }
            if kOpen, !times.isEmpty {
                ForEach(Array(MFxStack.sorted(r).enumerated()), id: \.offset) { i, k in
                    HStack(spacing: 6) {
                        keyTime(c, k.t, local: local) { nt in m.fxEditRegionKey(c.id, it.id, r.id, at: k.t, t: nt) }
                        Text(String(format: "x %.2f  y %.2f  %.2f×%.2f", k.x, k.y, k.w, k.h)).mNum(10).foregroundColor(.secondary).lineLimit(1)
                        Spacer()
                        easeMenu(k.ease, last: i == times.count - 1) { e in m.fxSetRegionKeyEase(c.id, it.id, r.id, at: k.t, e) }
                        Button {
                            mConfirmClear(Tf("Удалить ключ %@?", "\(i + 1)"), T("Ключ будет удалён только у этой области. Вернуть можно сочетанием ⌘Z.")) {
                                m.fxDeleteRegionKey(c.id, it.id, r.id, at: k.t)
                            }
                        } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить ключ"))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { st.region = r.id; m.playhead = c.start + k.t }
                }
                Text(T("Чтобы поменять положение ключа, перейдите к нему и тяните область в окне просмотра."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6).padding(.trailing, 8).padding(.leading, 13)
        .background(col.opacity(sel ? 0.18 : 0.08))
        .overlay(Rectangle().fill(col).frame(width: 5), alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(sel ? col : Color.clear, lineWidth: 1.5))
    }

    /// Как значение идёт от ключа к следующему
    private func easeMenu(_ e: Int?, last: Bool, _ set: @escaping (Int) -> Void) -> some View {
        Menu {
            ForEach(0..<MFxEase.names.count, id: \.self) { i in
                Button((e ?? 0) == i ? "✓ " + T(MFxEase.names[i]) : T(MFxEase.names[i])) { set(i) }
            }
        } label: {
            Image(systemName: ["line.diagonal", "point.topleft.down.curvedto.point.bottomright.up", "waveform.path"][min(2, max(0, e ?? 0))])
        }
        .menuStyle(.borderlessButton).fixedSize()
        .opacity(last ? 0.3 : 1).disabled(last)
        .help(T("Как значение идёт к следующему ключу: по прямой, плавно (разгон и торможение) или «пружиной» (с небольшим перелётом)"))
    }

    /// Время ключа: кнопка «перейти» (ромбик, жёлтый — указатель на ключе) и поле, где время можно поправить, секунды от начала клипа
    private func keyTime(_ c: MClip, _ t: Double, local: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Button { m.playhead = c.start + t } label: {
                Image(systemName: "diamond.fill").font(.system(size: 9)).foregroundColor(abs(t - local) < 0.05 ? .yellow : .secondary)
            }
            .buttonStyle(.plain).help(T("Перейти к ключу"))
            MFxTimeField(value: t, commit: set).frame(width: 58)
        }
    }

    private func slider(_ title: String, _ v: Double, _ range: ClosedRange<Double>, _ text: String, def: Double,
                        _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption).frame(width: 84, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
            Slider(value: Binding(get: { v }, set: set), in: range)
            Text(text).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 44, alignment: .trailing)
            Button { set(def) } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }
}

/// Полоска ключей на всю длину клипа: ромбики — ключи, красная черта — указатель.
/// Щелчок по ромбику переходит к ключу, по пустому месту — ставит туда указатель; ромбик можно перетащить на другое время
struct MFxKeyStrip: View {
    @ObservedObject var m: MontageModel
    let clipID: UUID
    let times: [Double]
    let move: (Double, Double) -> Void

    @State private var drag: (from: Double, to: Double)?

    var body: some View {
        GeometryReader { g in
            let c = m.clip(clipID)
            let dur = max(0.01, c?.duration ?? 1)
            let w = max(1, g.size.width - 12)
            let x: (Double) -> CGFloat = { 6 + CGFloat(min(1, max(0, $0 / dur))) * w }
            let local = c.map { m.keyLocal($0) } ?? 0
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.07))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        guard let c = c else { return }
                        m.playhead = c.start + min(dur, max(0, Double((v.location.x - 6) / w) * dur))
                    })
                Rectangle().fill(Color.red).frame(width: 1.5, height: g.size.height)
                    .offset(x: x(local) - 0.75).allowsHitTesting(false)
                ForEach(Array(times.enumerated()), id: \.offset) { _, t in
                    let shown = (drag?.from == t) ? drag!.to : t
                    let on = abs(t - local) < 0.05
                    Image(systemName: "diamond.fill").font(.system(size: 10))
                        .foregroundColor(on ? .yellow : .accentColor)
                        .shadow(color: .black.opacity(0.5), radius: 0.5)
                        .frame(width: 14, height: g.size.height)
                        .contentShape(Rectangle())
                        .offset(x: x(shown) - 7)
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                if abs(v.translation.width) > 2 {
                                    drag = (t, min(dur, max(0, t + Double(v.translation.width / w) * dur)))
                                }
                            }
                            .onEnded { _ in
                                if let d = drag, abs(d.to - d.from) > 0.01 { move(d.from, d.to) }
                                else if let c = c { m.playhead = c.start + t }
                                drag = nil
                            })
                        .help(T("Щелчок — перейти к ключу, перетаскивание — сдвинуть ключ во времени"))
                }
            }
        }
        .frame(height: 16)
    }
}

/// Поле времени ключа в секундах: правка применяется по Return или при уходе из поля
struct MFxTimeField: View {
    let value: Double
    let commit: (Double) -> Void
    @State private var text = ""
    @State private var editing = false

    var body: some View {
        TextField("", text: $text, onEditingChanged: { e in
            editing = e
            if !e { apply() }
        }, onCommit: apply)
        .textFieldStyle(.roundedBorder).font(.system(size: 10.5).monospacedDigit())
        .onAppear { text = Self.fmt(value) }
        .onChange(of: value) { v in if !editing { text = Self.fmt(v) } }
        .help(T("Время ключа от начала клипа, секунды"))
    }

    private func apply() {
        let v = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        if let v = v, abs(v - value) > 0.0005 { commit(v) } else { text = Self.fmt(value) }
    }

    static func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
}

// MARK: области в окне просмотра

/// Области раскрытого в «Панели эффектов» эффекта поверх кадра: тянутся мышкой, угловой квадратик меняет размер
struct MFxRegionLayer: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var st = MFxPanelState.shared
    @ObservedObject var shown = MViewTime.shared      // перерисовка, когда в окне другой кадр
    let id: UUID

    private struct Live { var id: UUID; var x, y, w, h: Double }
    @State private var live: Live?
    private let space = "mfxregions"

    var body: some View {
        if st.open, let c = m.clip(id), let itID = st.item, let it = c.fxStack?.first(where: { $0.id == itID }), !it.regions.isEmpty || st.drawing == itID, let local = c.adj == true ? m.keyLocal(c) : m.shownLocal(c) {
            GeometryReader { g in
                let W = CGFloat(m.project.width), H = CGFloat(m.project.height)
                let s = min(g.size.width / W, g.size.height / H)
                let ox = (g.size.width - W * s) / 2, oy = (g.size.height - H * s) / 2
                let area = c.adj == true ? CGRect(x: 0, y: 0, width: W, height: H) : (m.frameRect(c, local: local) ?? CGRect(x: 0, y: 0, width: W, height: H))
                let ax = ox + area.minX * s, ay = oy + area.minY * s, aw = max(1, area.width * s), ah = max(1, area.height * s)
                let warp = m.viewWarp(c, area: CGRect(x: ax, y: ay, width: aw, height: ah), local: local)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(it.regions.enumerated()), id: \.element.id) { j, r in
                        regionView(c.id, it.id, r, j, local: local, warp: warp)
                    }
                }
                .coordinateSpace(name: space)
                if st.drawing == it.id {
                    MFxDrawLayer(m: m, clip: c.id, item: it.id, warp: warp)
                }
            }
            .help(T("Тяните область мышкой; квадратик в углу меняет размер. Если у области несколько ключей, перенос ставит ключ на указателе."))
        }
    }

    private func regionView(_ cid: UUID, _ iid: UUID, _ r: MFxRegion, _ j: Int, local: Double, warp: MViewWarp) -> some View {
        let b = MFxStack.rect(r, local)
        let cur = (live?.id == r.id) ? (live!.x, live!.y, live!.w, live!.h) : (b.x, b.y, b.w, b.h)
        let ax = warp.area.minX, ay = warp.area.minY, aw = warp.area.width, ah = warp.area.height
        let rw = max(4, CGFloat(cur.2) * aw), rh = max(4, CGFloat(cur.3) * ah)
        let rx = ax + CGFloat(cur.0) * aw - rw / 2, ry = ay + CGFloat(cur.1) * ah - rh / 2
        let sel = st.region == r.id
        // выбранная область — толстая сплошная рамка, остальные — пунктир; цвет и номер как в панели
        let style = StrokeStyle(lineWidth: sel ? 3 : 2, dash: sel ? [] : [7, 4])
        let col = MFxStack.regionColor(j)
        // точки контура в прямоугольнике клипа; на видимый кадр их переносит warp
        let box = CGRect(x: rx, y: ry, width: rw, height: rh)
        let pts: [CGPoint]
        if let poly = MFxShapes.polygon(r) { pts = poly.map { CGPoint(x: box.minX + ($0.x + 1) / 2 * box.width, y: box.minY + ($0.y + 1) / 2 * box.height) } }
        else if r.ellipse { pts = (0..<64).map { i -> CGPoint in let a = CGFloat(i) / 64 * 2 * .pi; return CGPoint(x: box.midX + cos(a) * box.width / 2, y: box.midY + sin(a) * box.height / 2) } }
        else { pts = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)] }
        let shown = warp.outline(pts)
        // сдвиг мыши в долях кадра клипа
        func delta(_ v: DragGesture.Value) -> (Double, Double) {
            let a = warp.unmap(v.startLocation), c = warp.unmap(v.location)
            return (Double((c.x - a.x) / aw), Double((c.y - a.y) / ah))
        }
        return ZStack(alignment: .topLeading) {
            shown.stroke(col, style: style).shadow(color: .black.opacity(0.8), radius: 1)
            shown.fill(Color.white.opacity(0.001))
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                    .onChanged { v in
                        if st.region != r.id { st.region = r.id }
                        let d = delta(v)
                        live = Live(id: r.id, x: b.x + d.0, y: b.y + d.1, w: b.w, h: b.h)
                    }
                    .onEnded { _ in
                        if let l = live { m.fxSetRegion(cid, iid, r.id, x: l.x, y: l.y, w: l.w, h: l.h) }
                        live = nil
                    })
                .onTapGesture { st.region = r.id }
            HStack(spacing: 3) {
                Text("\(j + 1)").font(.system(size: 11, weight: .bold))
                if r.keys.count > 1 { Image(systemName: "diamond.fill").font(.system(size: 7)) }
            }
            .foregroundColor(.black)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(col))
            .shadow(color: .black.opacity(0.6), radius: 1)
            .position(warp.map(CGPoint(x: box.midX, y: box.midY)))
            .allowsHitTesting(false)
            Rectangle().fill(col).overlay(Rectangle().stroke(Color.black, lineWidth: 1))
                .frame(width: 11, height: 11)
                .position(warp.map(CGPoint(x: box.maxX, y: box.maxY)))
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                    .onChanged { v in
                        if st.region != r.id { st.region = r.id }
                        let d = delta(v)
                        live = Live(id: r.id, x: b.x, y: b.y, w: max(0.03, b.w + 2 * d.0), h: max(0.03, b.h + 2 * d.1))
                    }
                    .onEnded { _ in
                        if let l = live { m.fxSetRegion(cid, iid, r.id, x: l.x, y: l.y, w: l.w, h: l.h) }
                        live = nil
                    })
        }
    }
}
