// Наследование PowerPoint: слайд → макет → образец → тема. Цвета, заливки, линии.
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

/// Градиент: полосами, от середины к углам или от середины по форме самой фигуры
enum GradKind { case line, burst, shape }

enum Fill {
    case empty
    case solid(RGBA)
    case gradient([(pos: Double, color: RGBA)], angle: Double, kind: GradKind)
    case picture(XNode, part: String)
}

struct LineStyle {
    var width = 0.0
    var color = RGBA.black
    var dash = "solid"
    var cap = "flat"
    var head: String?, tail: String?
    var gradient: Fill?
    var miter = false, double = false        // острые углы; двойная линия
}

final class Ctx {
    let deck: Deck
    let part: String
    let slide: XNode
    let layoutPart: String?, masterPart: String?, themePart: String?
    let layout: XNode?, master: XNode?, theme: XNode?
    private var map: [String: String] = [:]
    private var scheme: [String: RGBA] = [:]
    let major: String, minor: String

    /// part — слайд, но подходит и макет, и образец
    init(_ deck: Deck, _ part: String) {
        self.deck = deck; self.part = part
        slide = deck.tree(part) ?? XNode("p:sld")
        layoutPart = slide.local == "sldLayout" ? part : deck.related(part, "slideLayout")
        layout = layoutPart.flatMap { deck.tree($0) }
        masterPart = slide.local == "sldMaster" ? part : layoutPart.flatMap { deck.related($0, "slideMaster") }
        master = masterPart.flatMap { deck.tree($0) }
        themePart = masterPart.flatMap { deck.related($0, "theme") }
        theme = themePart.flatMap { deck.tree($0) }
        let fonts = theme?.at("themeElements/fontScheme")
        major = fonts?.at("majorFont/latin")?["typeface"] ?? "Arial"
        minor = fonts?.at("minorFont/latin")?["typeface"] ?? "Arial"
        for a in master?.first("clrMap")?.attrs ?? [] { map[a.k] = a.v }
        for t in [layout, slide] {
            for a in t?.at("clrMapOvr/overrideClrMapping")?.attrs ?? [] { map[a.k] = a.v }
        }
        for c in theme?.at("themeElements/clrScheme")?.elements ?? [] {
            if let e = c.elements.first { scheme[c.local] = RGBA(hex: e.local == "sysClr" ? e["lastClr"] : e["val"]) ?? .black }
        }
    }

    // MARK: Заполнители

    static func ph(_ sp: XNode) -> XNode? { sp.elements.first?.at("nvPr/ph") }

    static func samePh(_ a: XNode, _ b: XNode) -> Bool {
        func t(_ n: XNode) -> String { let v = n["type"] ?? "obj"; return v == "ctrTitle" ? "title" : v }
        if t(a) == "title" || t(b) == "title" { return t(a) == t(b) }
        if ["dt", "ftr", "sldNum"].contains(t(a)) || ["dt", "ftr", "sldNum"].contains(t(b)) { return t(a) == t(b) }
        return (a["idx"] ?? "0") == (b["idx"] ?? "0")
    }

    /// Объект и его прообразы в макете и образце
    func chain(_ sp: XNode, _ part: String) -> [(node: XNode, part: String)] {
        var out = [(node: sp, part: part)]
        guard let ph = Ctx.ph(sp) else { return out }
        var last = ph
        if part != layoutPart, part != masterPart, let l = layout, let lp = layoutPart,
           let m = l.at("cSld/spTree")?.elements.first(where: { Ctx.ph($0).map { Ctx.samePh($0, ph) } ?? false }) {
            out.append((m, lp)); last = Ctx.ph(m) ?? ph
        }
        if part != masterPart, let ms = master, let mp = masterPart {
            let want = Ctx.role(last["type"] ?? ph["type"])
            if let m = ms.at("cSld/spTree")?.elements.first(where: { Ctx.ph($0).map { Ctx.role($0["type"]) == want } ?? false }) { out.append((m, mp)) }
        }
        return out
    }

    static func role(_ type: String?) -> String {
        switch type ?? "obj" {
        case "title", "ctrTitle": return "title"
        case "dt": return "dt"
        case "ftr": return "ftr"
        case "sldNum": return "sldNum"
        default: return "body"
        }
    }

    func frame(_ sp: XNode, _ part: String) -> Frame? {
        switch sp.local {
        case "graphicFrame": return Frame(sp.first("xfrm")) ?? Frame(chain(sp, part).dropFirst().first(where: { $0.node.at("spPr/xfrm") != nil })?.node.at("spPr/xfrm"))
        case "grpSp": return Frame(sp.at("grpSpPr/xfrm"))
        default:
            for c in chain(sp, part) { if let f = Frame(c.node.at("spPr/xfrm")) { return f } }
            return nil
        }
    }

    // MARK: Цвет

    func themeColor(_ name: String) -> RGBA {
        let n = map[name] ?? ["bg1": "lt1", "tx1": "dk1", "bg2": "lt2", "tx2": "dk2"][name] ?? name
        return scheme[n] ?? .black
    }

    private static let presets: [String: String] = ["black": "000000", "white": "FFFFFF", "red": "FF0000", "green": "008000", "blue": "0000FF", "yellow": "FFFF00", "gray": "808080", "grey": "808080", "orange": "FFA500", "purple": "800080", "cyan": "00FFFF", "magenta": "FF00FF", "lime": "00FF00", "navy": "000080", "silver": "C0C0C0", "maroon": "800000", "teal": "008080", "olive": "808000", "ltGray": "D3D3D3", "dkGray": "A9A9A9", "dkBlue": "00008B", "dkRed": "8B0000", "dkGreen": "006400"]

    func color(in parent: XNode?, ph: RGBA? = nil) -> RGBA? {
        guard let c = parent?.elements.first(where: { $0.local.hasSuffix("Clr") }) else { return nil }
        var v: RGBA
        switch c.local {
        case "srgbClr": v = RGBA(hex: c["val"]) ?? .black
        case "sysClr": v = RGBA(hex: c["lastClr"]) ?? (c["val"] == "window" ? .white : .black)
        case "schemeClr": v = c["val"] == "phClr" ? (ph ?? .black) : themeColor(c["val"] ?? "tx1")
        case "prstClr": v = RGBA(hex: Ctx.presets[c["val"] ?? ""]) ?? .black
        case "scrgbClr": v = RGBA(r: RGBA.toS((c.dbl("r") ?? 0) / 100000), g: RGBA.toS((c.dbl("g") ?? 0) / 100000), b: RGBA.toS((c.dbl("b") ?? 0) / 100000))
        case "hslClr": v = RGBA(h: (c.dbl("hue") ?? 0) / 21600000, s: (c.dbl("sat") ?? 0) / 100000, l: (c.dbl("lum") ?? 0) / 100000, a: 1)
        default: return nil
        }
        for m in c.elements {
            let x = (m.dbl("val") ?? 100000) / 100000
            switch m.local {
            case "alpha": v.a = x
            case "alphaMod": v.a *= x
            case "alphaOff": v.a += x
            case "tint": v = v.linear { $0 * x + 1 - x }
            case "shade": v = v.linear { $0 * x }
            case "lumMod": let h = v.hsl; v = RGBA(h: h.h, s: h.s, l: h.l * x, a: v.a)
            case "lumOff": let h = v.hsl; v = RGBA(h: h.h, s: h.s, l: h.l + x, a: v.a)
            case "lum": let h = v.hsl; v = RGBA(h: h.h, s: h.s, l: x, a: v.a)
            case "satMod": let h = v.hsl; v = RGBA(h: h.h, s: h.s * x, l: h.l, a: v.a)
            case "satOff": let h = v.hsl; v = RGBA(h: h.h, s: h.s + x, l: h.l, a: v.a)
            case "hueMod": let h = v.hsl; v = RGBA(h: h.h * x, s: h.s, l: h.l, a: v.a)
            case "hueOff": let h = v.hsl; v = RGBA(h: h.h + (m.dbl("val") ?? 0) / 21600000, s: h.s, l: h.l, a: v.a)
            case "gray": let y = 0.3 * v.r + 0.59 * v.g + 0.11 * v.b; v = RGBA(r: y, g: y, b: y, a: v.a)
            case "inv": v = RGBA(r: 1 - v.r, g: 1 - v.g, b: 1 - v.b, a: v.a)
            default: break
            }
        }
        return v
    }

    // MARK: Заливки

    static let fillNames: Set<String> = ["noFill", "solidFill", "gradFill", "blipFill", "pattFill", "grpFill"]

    /// nil — заливка здесь не задана, ищем дальше по наследованию
    func fill(in parent: XNode?, _ part: String, ph: RGBA? = nil, group: Fill? = nil) -> Fill? {
        guard let f = parent?.elements.first(where: { Ctx.fillNames.contains($0.local) }) else { return nil }
        return fill(node: f, part, ph: ph, group: group)
    }

    func fill(node f: XNode, _ part: String, ph: RGBA? = nil, group: Fill? = nil) -> Fill? {
        switch f.local {
        case "noFill": return Fill.empty
        case "solidFill": return .solid(color(in: f, ph: ph) ?? .black)
        case "grpFill": return group ?? Fill.empty
        case "blipFill": return .picture(f, part: part)
        case "pattFill":
            let a = color(in: f.first("fgClr"), ph: ph) ?? .black, b = color(in: f.first("bgClr"), ph: ph) ?? .white
            let k = Double((f["prst"] ?? "").drop(while: { !$0.isNumber })) ?? 40
            let t = min(max(k / 100, 0), 1)
            return .solid(RGBA(r: a.r * t + b.r * (1 - t), g: a.g * t + b.g * (1 - t), b: a.b * t + b.b * (1 - t), a: a.a * t + b.a * (1 - t)))
        case "gradFill":
            var stops: [(pos: Double, color: RGBA)] = []
            for g in f.first("gsLst")?.all("gs") ?? [] {
                if let c = color(in: g, ph: ph) { stops.append((pos: (g.dbl("pos") ?? 0) / 100000, color: c)) }
            }
            stops.sort { $0.pos < $1.pos }
            guard stops.count > 1 else { return stops.first.map { Fill.solid($0.color) } ?? Fill.empty }
            var kind = GradKind.line
            if let p = f.first("path") {
                let q = p.first("fillToRect")
                func side(_ k: String) -> Double { (q?.dbl(k) ?? 0) / 100000 }
                let mid = abs(side("l") - side("r")) < 0.02 && abs(side("t") - side("b")) < 0.02
                kind = mid && p["path"] != "rect" ? .shape : .burst
            }
            return .gradient(stops, angle: (f.first("lin")?.dbl("ang") ?? 0) / 60000, kind: kind)
        default: return nil
        }
    }

    private func styleFill(_ ref: XNode?) -> Fill? {
        guard let r = ref, let i = r.int("idx"), let tp = themePart else { return nil }
        if i == 0 || i == 1000 { return Fill.empty }
        let list = theme?.at(i > 1000 ? "themeElements/fmtScheme/bgFillStyleLst" : "themeElements/fmtScheme/fillStyleLst")?.elements ?? []
        let k = i > 1000 ? i - 1001 : i - 1
        guard k < list.count else { return nil }
        return fill(node: list[k], tp, ph: color(in: r))
    }

    func shapeFill(_ sp: XNode, _ part: String, group: Fill?) -> Fill {
        let ch = chain(sp, part)
        for c in ch { if let f = fill(in: c.node.first("spPr"), c.part, group: group) { return f } }
        for c in ch { if let f = styleFill(c.node.at("style/fillRef")) { return f } }
        return .empty
    }

    func shapeLine(_ sp: XNode, _ part: String) -> LineStyle? {
        let ch = chain(sp, part)
        var nodes = ch.compactMap { $0.node.at("spPr/ln") }
        var ph: RGBA?
        if let r = ch.compactMap({ $0.node.at("style/lnRef") }).first, let i = r.int("idx"), i > 0 {
            ph = color(in: r)
            let list = theme?.at("themeElements/fmtScheme/lnStyleLst")?.all("ln") ?? []
            if i - 1 < list.count { nodes.append(list[i - 1]) }
        }
        return line(nodes, ph: ph)
    }

    /// Свойства линии собираются по отдельности: цвет может быть у фигуры, а толщина — в теме
    func line(_ nodes: [XNode], ph: RGBA? = nil) -> LineStyle? {
        var s = LineStyle()
        guard let fn = nodes.first(where: { $0.elements.contains { Ctx.fillNames.contains($0.local) } }), let f = fill(in: fn, part, ph: ph) else { return nil }
        switch f {
        case .empty, .picture: return nil
        case .solid(let c): s.color = c
        case .gradient(let st, _, _): s.color = st.max(by: { $0.color.a < $1.color.a })?.color ?? .black; s.gradient = f
        }
        s.width = (nodes.compactMap { $0.dbl("w") }.first ?? 9525) / 12700
        s.cap = nodes.compactMap { $0["cap"] }.first ?? "flat"
        s.dash = nodes.compactMap { $0.first("prstDash")?["val"] }.first ?? "solid"
        func end(_ n: String) -> String? { nodes.compactMap { $0.first(n)?["type"] }.first.flatMap { $0 == "none" ? nil : $0 } }
        s.miter = nodes.compactMap { n in ["miter", "round", "bevel"].first { n.first($0) != nil } }.first == "miter"
        s.double = nodes.compactMap { $0["cmpd"] }.first == "dbl"
        s.head = end("headEnd"); s.tail = end("tailEnd")
        return s
    }

    func background() -> Fill {
        for (t, p) in [(slide, part as String?), (layout, layoutPart), (master, masterPart)] as [(XNode?, String?)] {
            guard let bg = t?.at("cSld/bg"), let p = p else { continue }
            if let pr = bg.first("bgPr"), let f = fill(in: pr, p) { return f }
            if let f = styleFill(bg.first("bgRef")) { return f }
        }
        return .solid(themeColor("bg1"))
    }

    // MARK: Шрифты

    func typeface(_ t: String) -> String {
        switch t {
        case "+mj-lt": return major
        case "+mn-lt": return minor
        case "+mj-ea", "+mj-cs": return major
        case "+mn-ea", "+mn-cs": return minor
        default: return t.isEmpty ? minor : t
        }
    }
}

/// Шрифты: если нужного нет в системе, берётся близкий по ширине; список недостающих показывается внизу окна
enum Fonts {
    private(set) static var missing = Set<String>()
    private static var cache: [String: NSFont] = [:]
    private static let similar: [String: [String]] = [
        "Calibri": ["Carlito", "Helvetica Neue"], "Calibri Light": ["Carlito", "Helvetica Neue"], "Cambria": ["Caladea", "Georgia"],
        "Aptos": ["Helvetica Neue"], "Aptos Display": ["Helvetica Neue"], "Segoe UI": ["Helvetica Neue"], "Consolas": ["Menlo"],
        "Liberation Sans": ["Arial"], "Liberation Serif": ["Times New Roman"], "Century Gothic": ["Futura"], "Garamond": ["Baskerville"]]

    private static func key0(_ f: String, _ b: Bool, _ i: Bool) -> String { "\(f)|\(b)|\(i)" }

    /// Установленный PowerPoint держит свои шрифты внутри себя. Файлы не копируются: шрифты подключаются только на время работы программы
    static func useOffice() {
        for app in ["Microsoft PowerPoint", "Microsoft Word", "Microsoft Excel"] {
            let d = URL(fileURLWithPath: "/Applications/\(app).app/Contents/Resources/DFonts", isDirectory: true)
            guard let list = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil), !list.isEmpty else { continue }
            let fonts = list.filter { ["ttf", "ttc", "otf"].contains($0.pathExtension.lowercased()) }
            CTFontManagerRegisterFontURLs(fonts as CFArray, .process, true) { _, done in
                if done { DispatchQueue.main.async { cache = [:]; missing = []; NotificationCenter.default.post(name: .fontsReady, object: nil) } }
                return true
            }
            return
        }
    }

    /// «Облачные» шрифты Office: PowerPoint скачивает их сам и держит в своей папке, поэтому другие программы их не видят
    static func useOfficeDownloaded() {
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/UBF8T346G9.Office/FontCache", isDirectory: true)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let e = FileManager.default.enumerator(at: d, includingPropertiesForKeys: nil) else { return }
            let list = e.compactMap { $0 as? URL }.filter { ["ttf", "ttc", "otf"].contains($0.pathExtension.lowercased()) }
            guard !list.isEmpty else { return }
            CTFontManagerRegisterFontURLs(list as CFArray, .process, true) { _, done in
                if done { DispatchQueue.main.async { cache = [:]; missing = []; NotificationCenter.default.post(name: .fontsReady, object: nil) } }
                return true
            }
        }
    }

    // Шрифты, вложенные в саму презентацию: «имя|жирный|курсив» → внутреннее имя шрифта
    private static var embedded: [String: String] = [:]
    private static var embeddedSeen = Set<UInt32>()

    /// Распаковка идёт в фоне: слайды видны сразу, а текст перерисуется, когда шрифты готовы
    static func useEmbedded(_ deck: Deck) {
        var jobs: [(key: String, crc: UInt32, blob: Blob)] = []
        for f in deck.pres.first("embeddedFontLst")?.all("embeddedFont") ?? [] {
            guard let face = f.first("font")?["typeface"] else { continue }
            for (tag, b, i) in [("regular", false, false), ("bold", true, false), ("italic", false, true), ("boldItalic", true, true)] {
                guard let r = deck.rel(deck.presPart, id: f.first(tag)?.rAttr("id")), let blob = deck.blob(r.target), !embeddedSeen.contains(blob.crc) else { continue }
                embeddedSeen.insert(blob.crc)
                jobs.append((key: key0(face, b, i), crc: blob.crc, blob: blob))
            }
        }
        guard !jobs.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [String: String] = [:]
            for j in jobs {
                let u = FileManager.default.temporaryDirectory.appendingPathComponent("presentation-font-\(j.crc).ttf")
                if !FileManager.default.fileExists(atPath: u.path) {   // повторно открытый файл берёт готовое
                    guard let d = try? j.blob.bytes(), let ttf = FontUnpack.ttf(d), (try? ttf.write(to: u, options: .atomic)) != nil else { continue }
                }
                CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil)
                guard let ds = CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor], let one = ds.first,
                      let ps = CTFontDescriptorCopyAttribute(one, kCTFontNameAttribute) as? String else { continue }
                found[j.key] = ps
            }
            guard !found.isEmpty else { return }
            DispatchQueue.main.async {
                embedded.merge(found) { $1 }
                cache = [:]; missing = []
                NotificationCenter.default.post(name: .fontsReady, object: nil)
            }
        }
    }

    /// «Montserrat SemiBold» без такого семейства в системе — это «Montserrat» нужной жирности
    private static func splitWeight(_ n: String) -> (String, Bool)? {
        for (s, bold) in [(" ExtraBold", true), (" Extra Bold", true), (" SemiBold", true), (" Semibold", true), (" Demi Bold", true), (" Bold", true), (" Black", true), (" Heavy", true),
                          (" Medium", false), (" Regular", false), (" ExtraLight", false), (" Light", false), (" Thin", false)] where n.hasSuffix(s) { return (String(n.dropLast(s.count)), bold) }
        return nil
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
        var r = (embedded[key0(family, bold, italic)] ?? embedded[key0(family, false, false)]).flatMap { NSFont(name: $0, size: s) } ?? get(family)
        if r == nil, let w = splitWeight(family), let f = get(w.0) { r = w.1 ? m.convert(f, toHaveTrait: .boldFontMask) : f }
        if r == nil {
            missing.insert(family)
            for n in (similar[family] ?? []) + ["Arial", "Helvetica"] { r = get(n); if r != nil { break } }
        }
        let f = r ?? NSFont.systemFont(ofSize: s)
        cache[key] = f
        return f
    }
}

extension Notification.Name {
    static let fontsReady = Notification.Name("fontsReady")
    static let languageChanged = Notification.Name("languageChanged")
    static let presenterChanged = Notification.Name("presenterChanged")
}
