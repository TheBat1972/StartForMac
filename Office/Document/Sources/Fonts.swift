// Цвета и шрифты
import AppKit

struct RGBA: Equatable {
    var r = 0.0, g = 0.0, b = 0.0, a = 1.0
    static let black = RGBA(), white = RGBA(r: 1, g: 1, b: 1)

    init(r: Double = 0, g: Double = 0, b: Double = 0, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init?(hex: String?) {
        guard let h = hex, h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 255) / 255, g: Double((v >> 8) & 255) / 255, b: Double(v & 255) / 255)
    }
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var cg: CGColor { ns.cgColor }
    var hex: String { String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())) }

    var hsl: (h: Double, s: Double, l: Double) {
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
        guard d > 1e-9 else { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        var h = mx == r ? (g - b) / d + (g < b ? 6 : 0) : (mx == g ? (b - r) / d + 2 : (r - g) / d + 4)
        h /= 6
        return (h, s, l)
    }
    init(h: Double, s: Double, l: Double, a: Double) {
        let h = h - floor(h), s = min(max(s, 0), 1), l = min(max(l, 0), 1)
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        func f(_ t0: Double) -> Double {
            let t = t0 < 0 ? t0 + 1 : (t0 > 1 ? t0 - 1 : t0)
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        self.init(r: f(h + 1.0 / 3), g: f(h), b: f(h - 1.0 / 3), a: a)
    }
    static func toLin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func toS(_ c0: Double) -> Double { let c = min(max(c0, 0), 1); return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }
    func linear(_ f: (Double) -> Double) -> RGBA {
        RGBA(r: RGBA.toS(f(RGBA.toLin(r))), g: RGBA.toS(f(RGBA.toLin(g))), b: RGBA.toS(f(RGBA.toLin(b))), a: a)
    }
}

/// Цвет, который пользователь выбрал: из темы (меняется вместе с ней) или точный
enum ColorSpec: Equatable {
    case theme(String, mod: Int, off: Int)
    case rgb(String)
}

/// Шрифты: если нужного нет в системе, берётся близкий по ширине; список недостающих показывается внизу окна
enum Fonts {
    private(set) static var missing = Set<String>()
    private static var cache: [String: NSFont] = [:]
    private static let similar: [String: [String]] = [
        "Calibri": ["Carlito", "Helvetica Neue"], "Calibri Light": ["Carlito", "Helvetica Neue"], "Cambria": ["Caladea", "Georgia"],
        "Aptos": ["Helvetica Neue"], "Aptos Display": ["Helvetica Neue"], "Segoe UI": ["Helvetica Neue"], "Consolas": ["Menlo"],
        "Liberation Sans": ["Arial"], "Liberation Serif": ["Times New Roman"], "Century Gothic": ["Futura"], "Garamond": ["Baskerville"]]

    /// Подключились новые шрифты. Документ раскладывается заново, только если ему такого шрифта не хватало:
    /// иначе каждое открытие заканчивалось бы лишней раскладкой, на время которой окно замирает
    private static func arrived() {
        FontList.warm()
        guard !missing.isEmpty else { return }
        let have = Set((CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? [])
        let found = missing.contains { n in have.contains(n) || NSFont(name: n, size: 12) != nil || (splitWeight(n).map { have.contains($0.0) } ?? false) }
        guard found else { return }
        fresh()
        NotificationCenter.default.post(name: .fontsReady, object: nil)
    }

    /// Установленный Office держит свои шрифты внутри себя. Файлы не копируются: шрифты подключаются только на время работы программы
    static func useOffice() {
        for app in ["Microsoft Word", "Microsoft PowerPoint", "Microsoft Excel"] {
            let d = URL(fileURLWithPath: "/Applications/\(app).app/Contents/Resources/DFonts", isDirectory: true)
            guard let list = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil), !list.isEmpty else { continue }
            let fonts = list.filter { ["ttf", "ttc", "otf"].contains($0.pathExtension.lowercased()) }
            CTFontManagerRegisterFontURLs(fonts as CFArray, .process, true) { _, done in
                if done { DispatchQueue.main.async { arrived() } }
                return true
            }
            return
        }
    }

    /// «Облачные» шрифты Office: Office скачивает их сам и держит в своей папке, поэтому другие программы их не видят
    static func useOfficeDownloaded() {
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/UBF8T346G9.Office/FontCache", isDirectory: true)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let e = FileManager.default.enumerator(at: d, includingPropertiesForKeys: nil) else { return }
            let list = e.compactMap { $0 as? URL }.filter { ["ttf", "ttc", "otf"].contains($0.pathExtension.lowercased()) }
            guard !list.isEmpty else { return }
            CTFontManagerRegisterFontURLs(list as CFArray, .process, true) { _, done in
                if done { DispatchQueue.main.async { arrived() } }
                return true
            }
        }
    }

    /// «Montserrat SemiBold» без такого семейства в системе — это «Montserrat» нужной жирности
    private static func splitWeight(_ n: String) -> (String, Bool)? {
        for (s, bold) in [(" ExtraBold", true), (" Extra Bold", true), (" SemiBold", true), (" Semibold", true), (" Demi Bold", true), (" Bold", true), (" Black", true), (" Heavy", true),
                          (" Medium", false), (" Regular", false), (" ExtraLight", false), (" Light", false), (" Thin", false)] where n.hasSuffix(s) { return (String(n.dropLast(s.count)), bold) }
        return nil
    }

    static func fresh() { cache = [:]; missing = [] }
    /// Чем заменить недостающий шрифт, сказано в самом документе: так же выбирает и Word
    private static var advised: [String: [String]] = [:]
    static func advise(_ l: [String: [String]]) {
        var new = false
        for (k, v) in l where advised[k] != v { advised[k] = v; new = true }
        if new { cache = [:] }
    }
    static func font(_ family: String, _ size: Double, bold: Bool, italic: Bool) -> NSFont {
        let key = "\(family)|\(size)|\(bold)|\(italic)"
        if let f = cache[key] { return f }
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        let m = NSFontManager.shared
        let s = max(1, size)
        func get(_ n: String) -> NSFont? {
            if let f = m.font(withFamily: n, traits: traits, weight: bold ? 9 : 5, size: s) { return f }
            guard var f = m.font(withFamily: n, traits: [], weight: 5, size: s) ?? NSFont(name: n, size: s) else { return nil }
            if bold { f = m.convert(f, toHaveTrait: .boldFontMask) }
            if italic { f = m.convert(f, toHaveTrait: .italicFontMask) }
            return f
        }
        var r = get(family)
        if r == nil, let w = splitWeight(family), let f = get(w.0) { r = w.1 ? m.convert(f, toHaveTrait: .boldFontMask) : f }
        if r == nil {
            missing.insert(family)
            for n in (similar[family] ?? []) + (advised[family] ?? []) + ["Arial", "Helvetica"] { r = get(n); if r != nil { break } }
        }
        let f = r ?? NSFont.systemFont(ofSize: s)
        cache[key] = f
        return f
    }
}

extension Notification.Name {
    static let fontsReady = Notification.Name("fontsReady")
    static let languageChanged = Notification.Name("languageChanged")
}
