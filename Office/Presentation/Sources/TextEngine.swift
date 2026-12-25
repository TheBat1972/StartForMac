// Текст: из разметки PowerPoint в строку с оформлением и обратно.
// Каждый кусок строки помнит свой исходный rPr/pPr, поэтому после правки в файл возвращаются и те свойства,
// которых программа не показывает (язык, эффекты, расширения).
import AppKit

extension NSAttributedString.Key {
    static let pxRun = NSAttributedString.Key("px.run")          // XBox: rPr (или весь элемент для поля и неизвестного)
    static let pxPara = NSAttributedString.Key("px.para")        // XBox: pPr
    static let pxBullet = NSAttributedString.Key("px.bullet")    // Bullet
    static let pxShadow = NSAttributedString.Key("px.shadow")    // GlyphShadow
}

/// Узел XML внутри строки. Считается неизменяемым: правка кладёт новую копию
final class XBox: NSObject {
    let node: XNode
    init(_ n: XNode) { node = n }
}

final class Bullet: NSObject {
    let text: String, font: NSFont, color: NSColor, x: Double
    let art: CGImage?                       // маркер-рисунок
    init(_ t: String, _ f: NSFont, _ c: NSColor, _ x: Double, art: CGImage? = nil) { text = t; font = f; color = c; self.x = x; self.art = art }
    private var artHeight: CGFloat { font.pointSize * 0.8 }
    var width: CGFloat {
        if let a = art { return artHeight * CGFloat(a.width) / CGFloat(max(1, a.height)) }
        return NSAttributedString(string: text, attributes: [.font: font]).size().width
    }
    /// p — начало базовой линии
    func draw(at p: NSPoint) {
        if let a = art {
            NSImage(cgImage: a, size: .zero).draw(in: NSRect(x: p.x, y: p.y - artHeight * 0.92, width: width, height: artHeight), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]).draw(at: NSPoint(x: p.x, y: p.y - font.ascender))
    }
}

/// Тень самих букв (в отличие от тени фигуры); размеры в пунктах слайда
final class GlyphShadow: NSObject {
    let spec: ShadowSpec, dx: Double, dy: Double, color: CGColor
    var blur: Double { spec.blur }
    init(_ s: ShadowSpec, _ c: CGColor) {
        spec = s; color = c
        let a = s.angle * .pi / 180
        dx = s.distance * cos(a); dy = s.distance * sin(a)
    }
}

/// Рисует маркеры списков и тень букв, следит за высотой строк: и на слайде, и во время набора
final class SlideLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    override init() { super.init(); delegate = self }
    required init?(coder: NSCoder) { fatalError() }

    /// Верхний и нижний индекс сдвигают буквы, но строку не раздвигают, как в PowerPoint
    func layoutManager(_ lm: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>, lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>, in tc: NSTextContainer, forGlyphRange g: NSRange) -> Bool {
        guard let st = textStorage else { return false }
        let r = NSIntersectionRange(characterRange(forGlyphRange: g, actualGlyphRange: nil), NSRange(location: 0, length: st.length))
        guard r.length > 0 else { return false }
        var up: CGFloat = 0, down: CGFloat = 0, upShifted: CGFloat = 0, downShifted: CGFloat = 0, moved = false
        st.enumerateAttributes(in: r, options: []) { a, _, _ in
            guard let f = a[.font] as? NSFont else { return }
            let o = CGFloat((a[.baselineOffset] as? NSNumber)?.doubleValue ?? 0)
            if o != 0 { moved = true }
            up = max(up, f.ascender); down = max(down, -f.descender)
            upShifted = max(upShifted, f.ascender + max(0, o)); downShifted = max(downShifted, -f.descender + max(0, -o))
        }
        let ps = st.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle
        guard moved, (ps?.maximumLineHeight ?? 0) == 0 else { return false }     // при точном интервале высота строки задана
        let many = (ps?.lineHeightMultiple ?? 0) > 0 ? ps!.lineHeightMultiple : 1
        let top = (upShifted - up) * many, bottom = (downShifted - down) * many
        guard top + bottom > 0.01, rect.pointee.height > top + bottom + 1 else { return false }
        rect.pointee.size.height -= top + bottom
        used.pointee.size.height = min(used.pointee.height, rect.pointee.height)
        baselineOffset.pointee -= top
        return true
    }

    override func showCGGlyphs(_ glyphs: UnsafePointer<CGGlyph>, positions: UnsafePointer<NSPoint>, count: Int, font: NSFont, textMatrix: CGAffineTransform,
                               attributes: [NSAttributedString.Key: Any] = [:], in cg: CGContext) {
        guard let s = attributes[.pxShadow] as? GlyphShadow else {
            super.showCGGlyphs(glyphs, positions: positions, count: count, font: font, textMatrix: textMatrix, attributes: attributes, in: cg)
            return
        }
        let m = cg.ctm, k = Double(abs(m.a * m.d - m.b * m.c)).squareRoot()      // тень задаётся в точках экрана
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: s.dx * k, height: -s.dy * k), blur: CGFloat(s.blur * k), color: s.color)
        super.showCGGlyphs(glyphs, positions: positions, count: count, font: font, textMatrix: textMatrix, attributes: attributes, in: cg)
        cg.restoreGState()
    }

    var bare = false          // без маркеров: рисуется кусок из середины абзаца
    override func drawGlyphs(forGlyphRange r: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: r, at: origin)
        guard !bare else { return }
        guard let st = textStorage, st.length > 0 else { return }
        let chars = characterRange(forGlyphRange: r, actualGlyphRange: nil)
        let s = st.string as NSString
        var i = chars.location
        while i < NSMaxRange(chars), i < s.length {
            let p = s.paragraphRange(for: NSRange(location: i, length: 0))
            if let b = st.attribute(.pxBullet, at: p.location, effectiveRange: nil) as? Bullet,
               s.substring(with: p).contains(where: { !$0.isNewline && $0 != "\u{200B}" }) {
                let g = glyphIndexForCharacter(at: p.location)
                var used = NSRange()
                let line = lineFragmentRect(forGlyphAt: g, effectiveRange: &used)
                let base = location(forGlyphAt: g)
                b.draw(at: NSPoint(x: origin.x + CGFloat(b.x), y: origin.y + line.minY + base.y))
            }
            i = max(NSMaxRange(p), i + 1)
        }
    }
}

/// Готовая раскладка: хранит текстовую систему целиком
final class TextLayout {
    let storage: NSTextStorage
    let manager = SlideLayoutManager()
    let height: Double
    let width: Double

    init(_ s: NSAttributedString, width: Double, columns: Int = 1, gap: Double = 0, height colH: Double = 0) {
        storage = NSTextStorage(attributedString: s)
        manager.usesFontLeading = true
        storage.addLayoutManager(manager)
        self.width = width
        if columns > 1 {
            let cw = max(1, (width - gap * Double(columns - 1)) / Double(columns))
            for i in 0..<columns {
                let c = NSTextContainer(size: NSSize(width: cw, height: i == columns - 1 ? 1e6 : max(colH, 10)))
                c.lineFragmentPadding = 0
                manager.addTextContainer(c)
            }
            var h = 0.0
            for c in manager.textContainers { manager.ensureLayout(for: c); h = max(h, Double(manager.usedRect(for: c).height)) }
            height = h
        } else {
            let c = NSTextContainer(size: NSSize(width: max(width, 1), height: 1e6))
            c.lineFragmentPadding = 0
            manager.addTextContainer(c)
            manager.ensureLayout(for: c)
            height = Double(manager.usedRect(for: c).height)
        }
        self.gap = gap
    }
    private let gap: Double

    /// Место каждого абзаца: строки во всю ширину набранного, вместе с маркером
    func bands() -> [CGRect] {
        let s = storage.string as NSString
        var out: [CGRect] = [], at = 0
        while at <= s.length {
            let p = at < s.length ? s.paragraphRange(for: NSRange(location: at, length: 0)) : NSRange(location: at, length: 0)
            if p.length == 0 { if at == s.length, s.length > 0, !s.hasSuffix("\n") { break }; out.append(manager.extraLineFragmentRect); break }
            let g = manager.glyphRange(forCharacterRange: p, actualCharacterRange: nil)
            var line = CGRect.null, used = CGRect.null
            manager.enumerateLineFragments(forGlyphRange: g) { r, u, _, _, _ in line = line.union(r); used = used.union(u) }
            out.append(line.isNull ? .zero : CGRect(x: used.minX, y: line.minY, width: used.width, height: line.height))
            at = NSMaxRange(p)
            if at == s.length, !s.hasSuffix("\n") { break }
        }
        return out
    }

    /// Буква или слово для анимации: номер абзаца, символы и место в раскладке
    struct Unit { let para: Int, chars: NSRange, box: CGRect, head: Bool }
    func units(words: Bool) -> [Unit] {
        let s = storage.string as NSString
        guard let c = manager.textContainers.first else { return [] }
        let blank = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}"))
        func space(_ r: NSRange) -> Bool { s.substring(with: r).unicodeScalars.allSatisfy { blank.contains($0) } }
        var out: [Unit] = [], at = 0, para = 0
        while at < s.length {
            let p = s.paragraphRange(for: NSRange(location: at, length: 0)), end = NSMaxRange(p)
            var i = p.location, head = true
            while i < end {
                var r = s.rangeOfComposedCharacterSequence(at: i)
                if space(r) { i = max(NSMaxRange(r), i + 1); continue }
                while words, NSMaxRange(r) < end {
                    let q = s.rangeOfComposedCharacterSequence(at: NSMaxRange(r))
                    if space(q) { break }
                    r = NSUnionRange(r, q)
                }
                var box = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: c)
                // Маркер списка приходит вместе с началом абзаца
                if head, let b = storage.attribute(.pxBullet, at: p.location, effectiveRange: nil) as? Bullet, CGFloat(b.x) < box.minX { box = CGRect(x: CGFloat(b.x), y: box.minY, width: box.maxX - CGFloat(b.x), height: box.height) }
                out.append(Unit(para: para, chars: r, box: box, head: head))
                head = false
                i = max(NSMaxRange(r), i + 1)
            }
            at = max(end, at + 1); para += 1
        }
        return out
    }
    func draw(_ u: Unit, at p: CGPoint) {
        NSGraphicsContext.current?.cgContext.beginPath()
        let g = manager.glyphRange(forCharacterRange: u.chars, actualCharacterRange: nil)
        manager.bare = !u.head
        manager.drawBackground(forGlyphRange: g, at: p)
        manager.drawGlyphs(forGlyphRange: g, at: p)
        manager.bare = false
    }

    /// Контекст должен быть «перевёрнутым» (ось y вниз)
    func draw(at p: CGPoint) {
        NSGraphicsContext.current?.cgContext.beginPath()        // иначе подчёркивание обвело бы и контур, оставшийся от фигуры
        var x = p.x
        for c in manager.textContainers {
            let r = manager.glyphRange(for: c)
            manager.drawBackground(forGlyphRange: r, at: NSPoint(x: x, y: p.y))
            manager.drawGlyphs(forGlyphRange: r, at: NSPoint(x: x, y: p.y))
            x += c.size.width + CGFloat(gap)
        }
    }
}

/// Оформление одного текстового блока с учётом всего наследования
final class TextStyle {
    let ctx: Ctx
    private let lists: [XNode]              // lstStyle и стили образца, от ближнего к дальнему
    let bodies: [XNode]                     // bodyPr, от ближнего к дальнему
    private let baseColor: RGBA?            // из style/fontRef или стиля таблицы
    private var baseNode: XNode?            // тот же цвет, как он записан в файле
    private let baseFace: String?
    private let forceBold: Bool?
    var scale = 1.0, spaceCut = 0.0
    private var levelCache: [Int: [XNode]] = [:]

    init(_ ctx: Ctx, shape sp: XNode, part: String) {
        self.ctx = ctx
        let ch = ctx.chain(sp, part)
        var l = ch.compactMap { $0.node.at("txBody/lstStyle") }
        bodies = ch.compactMap { $0.node.at("txBody/bodyPr") }
        if let ph = Ctx.ph(sp) {
            let role = Ctx.role(Ctx.ph(ch.count > 1 ? ch[1].node : sp)?["type"] ?? ph["type"])
            if let s = ctx.master?.at("txStyles/" + (role == "title" ? "titleStyle" : (role == "body" ? "bodyStyle" : "otherStyle"))) { l.append(s) }
        }
        if let d = ctx.deck.pres.first("defaultTextStyle") { l.append(d) }
        lists = l
        let fr = ch.compactMap { $0.node.at("style/fontRef") }.first
        baseColor = ctx.color(in: fr)
        baseNode = fr?.elements.first(where: { $0.local.hasSuffix("Clr") })
        baseFace = fr?["idx"] == "major" ? ctx.major : (fr?["idx"] == "minor" ? ctx.minor : nil)
        forceBold = nil
        if let a = bodies.first(where: { TextStyle.fit($0) != nil }).flatMap({ TextStyle.fit($0) }), a.local == "normAutofit" {
            scale = (a.dbl("fontScale") ?? 100000) / 100000
            spaceCut = (a.dbl("lnSpcReduction") ?? 0) / 100000
        }
    }

    init(_ ctx: Ctx, cell txBody: XNode, color: RGBA?, bold: Bool?) {
        self.ctx = ctx
        lists = [txBody.first("lstStyle"), ctx.deck.pres.first("defaultTextStyle")].compactMap { $0 }
        bodies = [txBody.first("bodyPr")].compactMap { $0 }
        baseColor = color; baseFace = nil; forceBold = bold
    }

    static func fit(_ b: XNode) -> XNode? { b.elements.first(where: { ["normAutofit", "spAutoFit", "noAutofit"].contains($0.local) }) }
    var autofit: String { bodies.compactMap { TextStyle.fit($0)?.local }.first ?? "noAutofit" }
    func body(_ k: String) -> String? { bodies.compactMap { $0[k] }.first }
    func inset(_ k: String, _ d: Double) -> Double { (body(k).flatMap { Double($0) } ?? d) / 12700 }

    private func levels(_ lvl: Int) -> [XNode] {
        if let c = levelCache[lvl] { return c }
        let r = lists.flatMap { l in [l.first("lvl\(lvl + 1)pPr"), l.first("defPPr")].compactMap { $0 } }
        levelCache[lvl] = r
        return r
    }

    // MARK: Символы

    func runAttributes(_ rPr: XNode?, _ pPr: XNode?) -> [NSAttributedString.Key: Any] {
        let lv = levels(pPr?.int("lvl") ?? 0)
        let ch = [rPr].compactMap { $0 } + lv.compactMap { $0.first("defRPr") }
        func a(_ k: String) -> String? { for c in ch { if let v = c[k] { return v } }; return nil }
        var size = (a("sz").flatMap { Double($0) } ?? 1800) / 100 * scale
        let shift = (rPr?.dbl("baseline") ?? 0) / 100000
        let full = size
        if shift != 0 { size *= 2.0 / 3 }
        // Цвет: свой → из стиля фигуры → из списка стилей
        var color = colorOf(rPr)
        // PowerPoint красит ссылку цветом темы, даже если у слов был свой цвет, — кроме новых файлов с особой отметкой
        if let h = rPr?.first("hlinkClick"), color == nil || h.descend("hlinkClr")?["val"] != "tx" { color = ctx.themeColor("hlink") }
        if color == nil, let b = baseColor { color = b }
        if color == nil { color = lv.compactMap { colorOf($0.first("defRPr")) }.first }
        let own = rPr?.first("latin")?["typeface"]
        let face = own ?? baseFace ?? ch.compactMap { $0.first("latin")?["typeface"] }.first ?? "+mn-lt"
        let bold = rPr?.flag("b") ?? forceBold ?? (a("b").map { $0 == "1" || $0 == "true" } ?? false)
        let italic = a("i").map { $0 == "1" || $0 == "true" } ?? false
        let font = Fonts.font(ctx.typeface(face), size, bold: bold, italic: italic)
        var r: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: (color ?? ctx.themeColor("tx1")).ns]
        // У шрифта нет жирного начертания (например, Franklin Gothic): буквы утолщаются, как в PowerPoint. Величина измерена по нему
        if bold, !font.fontDescriptor.symbolicTraits.contains(.bold) { r[.strokeWidth] = -1.7 }
        if let u = a("u"), u != "none" { r[.underlineStyle] = (u == "dbl" ? NSUnderlineStyle.double : (u == "heavy" ? .thick : .single)).rawValue }
        else if rPr?.first("hlinkClick") != nil { r[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let s = a("strike"), s != "noStrike" { r[.strikethroughStyle] = (s == "dblStrike" ? NSUnderlineStyle.double : .single).rawValue }
        if shift != 0 { r[.baselineOffset] = full * shift }
        if let sp = a("spc").flatMap({ Double($0) }), sp != 0 { r[.kern] = sp / 100 * scale * (shift != 0 ? 2.0 / 3 : 1) }
        if let h = ctx.color(in: rPr?.first("highlight")) { r[.backgroundColor] = h.ns }
        // Пустой effectLst у самого текста отменяет унаследованную тень
        if let e = ch.compactMap({ $0.first("effectLst") }).first, let s = e.first("outerShdw"), let c = ctx.color(in: s) {
            r[.pxShadow] = GlyphShadow(ShadowSpec.read(s), c.cg)
        }
        return r
    }

    /// Полное оформление символов, вместе с унаследованным: чтобы перенести его в другой блок и получить тот же вид
    func effectiveRun(_ rPr: XNode?, _ pPr: XNode?) -> XNode {
        let lv = levels(pPr?.int("lvl") ?? 0)
        let ch = [rPr].compactMap { $0 } + lv.compactMap { $0.first("defRPr") }
        let out = XNode("a:rPr")
        for k in ["sz", "b", "i", "u", "strike", "cap", "spc", "baseline"] { if let v = ch.compactMap({ $0[k] }).first { out[k] = v } }
        if rPr?["b"] == nil, let f = forceBold { out["b"] = f ? "1" : "0" }
        if out["sz"] == nil { out["sz"] = "1800" }
        func fill(_ n: XNode?) -> XNode? { n?.elements.first(where: { Ctx.fillNames.contains($0.local) && $0.local != "blipFill" })?.copy() }
        if let f = fill(rPr) { out.kids.append(f) }
        else if let c = baseNode { out.kids.append(XNode("a:solidFill", [], [c.copy()])) }
        else if let c = baseColor { out.kids.append(Snip.solid(.rgb(c.hex))) }
        else if let f = lv.compactMap({ fill($0.first("defRPr")) }).first { out.kids.append(f) }
        if let s = ch.compactMap({ $0.first("effectLst") }).first { out.kids.append(s.copy()) }
        if let h = rPr?.first("highlight") { out.kids.append(h.copy()) }
        let face = rPr?.first("latin")?["typeface"] ?? baseFace ?? ch.compactMap { $0.first("latin")?["typeface"] }.first ?? "+mn-lt"
        out.kids.append(XNode("a:latin", [(k: "typeface", v: face)]))
        if !face.hasPrefix("+") { out.kids.append(XNode("a:cs", [(k: "typeface", v: face)])) }
        return out
    }

    private func colorOf(_ n: XNode?) -> RGBA? {
        guard let f = ctx.fill(in: n, ctx.part) else { return nil }
        switch f {
        case .solid(let c): return c
        case .gradient(let s, _, _): return s[0].color
        default: return nil
        }
    }

    // MARK: Абзацы

    func paragraphStyle(_ pPr: XNode?, size: Double) -> (NSParagraphStyle, Bullet?, auto: String?) {
        let ch = [pPr].compactMap { $0 } + levels(pPr?.int("lvl") ?? 0)
        func a(_ k: String) -> String? { for c in ch { if let v = c[k] { return v } }; return nil }
        func d(_ k: String) -> Double { (a(k).flatMap { Double($0) } ?? 0) / 12700 }
        let ps = NSMutableParagraphStyle()
        switch a("algn") ?? "l" {
        case "ctr": ps.alignment = .center
        case "r": ps.alignment = .right
        case "just", "dist", "justLow", "thaiDist": ps.alignment = .justified
        default: ps.alignment = .left
        }
        let left = d("marL"), ind = d("indent")
        ps.tailIndent = -CGFloat(d("marR"))
        ps.headIndent = CGFloat(left)
        ps.firstLineHeadIndent = CGFloat(max(0, left + ind))
        ps.defaultTabInterval = CGFloat(max(1, (a("defTabSz").flatMap { Double($0) } ?? 914400) / 12700))
        ps.tabStops = (ch.compactMap { $0.first("tabLst") }.first?.all("tab") ?? []).map { t in
            let al: NSTextAlignment = t["algn"] == "ctr" ? .center : (t["algn"] == "r" ? .right : .left)
            return NSTextTab(textAlignment: al, location: CGFloat((t.dbl("pos") ?? 0) / 12700))
        }
        func space(_ k: String) -> Double {
            guard let s = ch.compactMap({ $0.first(k) }).first else { return 0 }
            if let p = s.first("spcPts")?.dbl("val") { return p / 100 }
            if let p = s.first("spcPct")?.dbl("val") { return p / 100000 * size * 1.2 }
            return 0
        }
        ps.paragraphSpacingBefore = CGFloat(space("spcBef") * (1 - spaceCut))
        ps.paragraphSpacing = CGFloat(space("spcAft") * (1 - spaceCut))
        if let s = ch.compactMap({ $0.first("lnSpc") }).first {
            if let p = s.first("spcPts")?.dbl("val") { ps.minimumLineHeight = CGFloat(p / 100 * scale); ps.maximumLineHeight = ps.minimumLineHeight }
            else if let p = s.first("spcPct")?.dbl("val") { ps.lineHeightMultiple = CGFloat(max(0.2, p / 100000 - spaceCut)) }
        } else if spaceCut > 0 { ps.lineHeightMultiple = CGFloat(1 - spaceCut) }

        // Маркер
        guard let bn = ch.compactMap({ $0.elements.first(where: { ["buNone", "buChar", "buAutoNum", "buBlip"].contains($0.local) }) }).first, bn.local != "buNone" else {
            return (ps, nil, auto: nil)
        }
        let first = runAttributes(nil, pPr)
        var col = first[.foregroundColor] as? NSColor ?? .black
        if let c = near(ch, ["buClr", "buClrTx"]), c.local == "buClr", let k = ctx.color(in: c) { col = k.ns }
        var bs = size
        if let z = near(ch, ["buSzPct", "buSzPts", "buSzTx"]), let p = z.dbl("val") { bs = z.local == "buSzPct" ? size * p / 100000 : p / 100 * scale }
        let face = near(ch, ["buFont", "buFontTx"]).flatMap { $0.local == "buFont" ? $0["typeface"] : nil }
        var text = "•"
        if bn.local == "buChar" { text = TextStyle.symbol(bn["char"] ?? "•", face) }
        let isSym = ["Wingdings", "Wingdings 2", "Wingdings 3", "Symbol", "Webdings"].contains(face ?? "")
        let base = (first[.font] as? NSFont)?.familyName ?? "Arial"
        let f = Fonts.font(isSym || face == nil ? (bn.local == "buAutoNum" ? base : "Arial") : ctx.typeface(face!), bs, bold: false, italic: false)
        // Текст начинается от левого поля, если перед ним есть место для маркера
        if ind < 0 { ps.firstLineHeadIndent = CGFloat(left) }
        else { ps.firstLineHeadIndent = CGFloat(left + ind + bs * 0.9) }
        var art: CGImage?
        if bn.local == "buBlip", let id = bn.first("blip")?.rAttr("embed") {
            // Свой рисунок лежит в связях слайда, унаследованный — в связях образца или макета
            let own = pPr?.first("buBlip") === bn
            let parts = own ? [ctx.part] : [ctx.masterPart, ctx.layoutPart, ctx.part].compactMap { $0 }
            for p in parts { if let l = ctx.deck.rel(p, id: id), let i = ctx.deck.blob(l.target)?.image { art = i; break } }
        }
        return (ps, Bullet(text, f, col, max(0, left + ind), art: art), auto: bn.local == "buAutoNum" ? (bn["type"] ?? "arabicPeriod") + "|" + (bn["startAt"] ?? "1") : nil)
    }

    /// Ближайшая из взаимоисключающих настроек: «как у текста» перекрывает унаследованное
    private func near(_ ch: [XNode], _ names: [String]) -> XNode? { for c in ch { if let x = c.elements.first(where: { names.contains($0.local) }) { return x } }; return nil }
    /// Размер маркера в процентах от текста
    func markSize(_ pPr: XNode?) -> Int {
        guard let z = near([pPr].compactMap { $0 } + levels(pPr?.int("lvl") ?? 0), ["buSzPct", "buSzPts", "buSzTx"]), z.local == "buSzPct", let v = z.dbl("val") else { return 100 }
        return min(400, max(25, Int((v / 1000).rounded())))
    }

    /// Маркеры из символьных шрифтов Windows заменяются такими же знаками Юникода
    static func symbol(_ c: String, _ font: String?) -> String {
        guard let f = font, let u = c.unicodeScalars.first else { return c }
        let code = u.value >= 0xF000 && u.value <= 0xF0FF ? u.value - 0xF000 : u.value
        if f == "Wingdings" {
            return [0xA7: "▪", 0xFC: "✓", 0xD8: "➢", 0x71: "❑", 0x76: "❖", 0x6C: "●", 0x6E: "■", 0xA8: "◻", 0xFB: "✗", 0xE0: "→", 0xE8: "➔", 0xF0: "⇨", 0x9F: "•", 0xFE: "☑", 0x6F: "□", 0x75: "◆", 0x77: "⬥", 0x78: "⌧", 0x72: "❏", 0x70: "◻", 0xA1: "○", 0xA4: "◉", 0xAB: "★", 0xAA: "✦", 0xDF: "←", 0xE1: "↑", 0xE2: "↓", 0xEF: "⇦", 0xF1: "⇧", 0xF2: "⇩", 0xFD: "☒", 0xD2: "✓", 0x46: "☞", 0x4A: "☺", 0x28: "☎", 0x2A: "✉"][code] ?? "•"
        }
        if f == "Symbol" { return [0xB7: "•", 0xDE: "⇒", 0xAE: "→", 0x2D: "−"][code] ?? "•" }
        if ["Wingdings 2", "Wingdings 3", "Webdings"].contains(f) { 
            if f == "Wingdings 3" { return [0x7D: "▶", 0x84: "▸", 0x75: "▶", 0x70: "▲", 0x71: "▼", 0x74: "◀", 0xC6: "⇒", 0x22: "→", 0x67: "→"][code] ?? "▸" }
            if f == "Wingdings 2" { return [0x50: "✓", 0x4F: "✗", 0x52: "☑", 0x51: "☒", 0xA3: "□", 0x97: "●", 0x98: "●", 0xA2: "■", 0x9A: "○"][code] ?? "•" }
            return "•"
        }
        return c
    }

    static func number(_ n: Int, _ type: String) -> String {
        func roman(_ v: Int) -> String {
            var v = v, s = ""
            for (k, t) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] { while v >= k { s += t; v -= k } }
            return s
        }
        func alpha(_ v: Int) -> String {
            var v = v, s = ""
            while v > 0 { v -= 1; s = String(UnicodeScalar(UInt8(65 + v % 26))) + s; v /= 26 }
            return s
        }
        if type.hasPrefix("circleNum") {
            if (1...20).contains(n), let u = UnicodeScalar((type.contains("Blk") || type.contains("WdBlack") ? (n <= 10 ? 0x2775 : 0x24E0) : 0x245F) + n) { return String(Character(u)) }
            return String(n)
        }
        var s = String(n)
        if type.hasPrefix("roman") { s = roman(n) } else if type.hasPrefix("alpha") { s = alpha(n) }
        if type.contains("Lc") { s = s.lowercased() }
        if type.hasSuffix("ParenBoth") { return "(\(s))" }
        if type.hasSuffix("ParenR") { return s + ")" }
        return type.hasSuffix("Plain") ? s : s + "."
    }

    // MARK: Сборка строки

    private static let fffc = "\u{FFFC}"

    /// editing: строка для набора — без служебных знаков, поля и неизвестные элементы стоят одним знаком-вложением
    func string(_ txBody: XNode, editing: Bool = false, slideNumber: Int = 0) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let paras = txBody.all("p")
        for (i, p) in paras.enumerated() {
            let start = out.length
            let pPr = p.first("pPr")
            for k in p.elements {
                switch k.local {
                case "pPr", "endParaRPr": continue
                case "r":
                    var at = runAttributes(k.first("rPr"), pPr)
                    at[.pxRun] = XBox(k.first("rPr") ?? XNode("a:rPr"))
                    var t = (k.first("t")?.innerText ?? "").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\u{0B}", with: "\u{2028}")
                    if !editing, k.first("rPr")?["cap"] == "all" { t = t.uppercased() }
                    out.append(NSAttributedString(string: t, attributes: at))
                case "br":
                    var at = runAttributes(k.first("rPr"), pPr)
                    at[.pxRun] = XBox(k.first("rPr") ?? XNode("a:rPr"))
                    out.append(NSAttributedString(string: "\u{2028}", attributes: at))
                case "m" where Equation.isMath(k): out.append(NSAttributedString(string: TextStyle.fffc, attributes: math(k, pPr)))
                default:
                    // Поле (номер слайда, дата) или неизвестное: при наборе — один неделимый знак
                    var at = runAttributes(k.first("rPr"), pPr)
                    var t = k.first("t")?.innerText ?? ""
                    if k.local == "fld", k["type"] == "slidenum", slideNumber > 0 { t = String(slideNumber) }
                    if k.local == "fld", let d = Stamp.text(k["type"], k.first("rPr")?["lang"]) { t = d }
                    if k.local != "fld" { t = "[" + T("формула") + "]" }
                    if editing {
                        let cell = NSTextAttachmentCell(textCell: t.isEmpty ? "#" : t)
                        cell.font = at[.font] as? NSFont
                        let a = NSTextAttachment(); a.attachmentCell = cell
                        at[.attachment] = a
                        at[.pxRun] = XBox(k)
                        t = TextStyle.fffc
                    }
                    out.append(NSAttributedString(string: t, attributes: at))
                }
            }
            let endPr = p.first("endParaRPr")
            var end = runAttributes(endPr ?? p.elements.last(where: { $0.local == "r" })?.first("rPr"), pPr)
            let er = endPr?.copy() ?? p.elements.last(where: { $0.local == "r" })?.first("rPr")?.copy() ?? XNode("a:rPr")
            er.name = "a:rPr"
            end[.pxRun] = XBox(er)
            if i < paras.count - 1 { out.append(NSAttributedString(string: "\n", attributes: end)) }
            else if !editing && out.length == start { out.append(NSAttributedString(string: "\u{200B}", attributes: end)) }   // высота пустой строки
            out.addAttribute(.pxPara, value: XBox(pPr ?? XNode("a:pPr")), range: NSRange(location: start, length: out.length - start))
        }
        applyParagraphs(out)
        return out
    }

    /// Пересчитывает абзацные стили и нумерацию по всей строке
    private func ownBulletColor(_ pPr: XNode?) -> Bool {
        near([pPr].compactMap { $0 } + levels(pPr?.int("lvl") ?? 0), ["buClr", "buClrTx"])?.local == "buClr"
    }

    func applyParagraphs(_ s: NSMutableAttributedString) {
        let ns = s.string as NSString
        var pos = 0
        var counts: [Int: (type: String, n: Int)] = [:]
        while pos < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: pos, length: 0))
            let pPr = (s.attribute(.pxPara, at: r.location, effectiveRange: nil) as? XBox)?.node
            let size = Double((s.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 18)
            let st = paragraphStyle(pPr, size: size)
            var b = st.1
            let lvl = pPr?.int("lvl") ?? 0
            for k in counts.keys where k > lvl { counts[k] = nil }
            // Без собственного цвета маркер красится как начало текста
            if let old = b, !ownBulletColor(pPr), let ink = s.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? NSColor { b = Bullet(old.text, old.font, ink, old.x, art: old.art) }
            let empty = !ns.substring(with: r).contains(where: { !$0.isNewline && $0 != "\u{200B}" })
            if let a = st.auto {
                if !empty {
                    let c = a.split(separator: "|").map(String.init)
                    let start = Int(c.last ?? "1") ?? 1
                    var n = start
                    if let o = counts[lvl], o.type == a { n = o.n + 1 }
                    counts[lvl] = (type: a, n: n)
                    if let old = b { b = Bullet(TextStyle.number(n, c[0]), old.font, old.color, old.x) }
                }
            } else { counts[lvl] = nil }
            // Широкий номер («VIII.») отодвигает текст, а не ложится на него
            if let k = b, st.0.alignment == .left || st.0.alignment == .natural || st.0.alignment == .justified, CGFloat(k.x) + k.width > st.0.firstLineHeadIndent, let m = st.0.mutableCopy() as? NSMutableParagraphStyle {
                m.firstLineHeadIndent = CGFloat(k.x) + k.width + k.font.pointSize * 0.2
                s.addAttribute(.paragraphStyle, value: m, range: r)
            } else { s.addAttribute(.paragraphStyle, value: st.0, range: r) }
            // Формула отдельной строкой стоит посередине и без маркера
            if let f = (s.attribute(.pxRun, at: r.location, effectiveRange: nil) as? XBox)?.node, Equation.isMath(f), Equation.alone(f), ns.substring(with: r).filter({ !$0.isNewline }) == TextStyle.fffc, let m = st.0.mutableCopy() as? NSMutableParagraphStyle {
                m.alignment = Equation.side(f); m.firstLineHeadIndent = 0; m.headIndent = 0
                s.addAttribute(.paragraphStyle, value: m, range: r)
                b = nil
            }
            if let b = b { s.addAttribute(.pxBullet, value: b, range: r) } else { s.removeAttribute(.pxBullet, range: r) }
            pos = NSMaxRange(r)
        }
    }

    /// Пересчитывает вид символов по их rPr (после смены свойств)
    func refresh(_ s: NSMutableAttributedString, _ range: NSRange) {
        s.enumerateAttributes(in: range, options: []) { at, r, _ in
            guard let box = at[.pxRun] as? XBox else { return }
            let pPr = (at[.pxPara] as? XBox)?.node
            if Equation.isMath(box.node) {
                var a = math(box.node, pPr)
                if let p = at[.pxPara] { a[.pxPara] = p }
                s.setAttributes(a, range: r)
                return
            }
            let isObj = at[.attachment] != nil
            var new = runAttributes(isObj ? box.node.first("rPr") : box.node, pPr)
            new[.pxRun] = box
            if let p = at[.pxPara] { new[.pxPara] = p }
            if let a = at[.attachment] { new[.attachment] = a }
            s.setAttributes(new, range: r)
        }
        applyParagraphs(s)
    }

    /// Набранная строка → абзацы для файла
    static func paragraphs(_ s: NSAttributedString, tail: [NSAttributedString.Key: Any]) -> [XNode] {
        let ns = s.string as NSString
        var out: [XNode] = []
        var pos = 0
        func para(_ r: NSRange, _ end: [NSAttributedString.Key: Any]) -> XNode {
            let p = XNode("a:p")
            let at0 = r.length > 0 ? s.attributes(at: r.location, effectiveRange: nil) : end
            if let pr = (at0[.pxPara] as? XBox)?.node, !pr.attrs.isEmpty || !pr.kids.isEmpty { let c = pr.copy(); c.name = "a:pPr"; p.kids.append(c) }
            if r.length > 0 {
                s.enumerateAttribute(.pxRun, in: r, options: []) { v, rr, _ in
                    let box = (v as? XBox)?.node ?? XNode("a:rPr", [(k: "lang", v: "ru-RU")])
                    if box.local != "rPr" {   // поле или формула
                        for _ in 0..<rr.length { p.kids.append(box.copy()) }
                        return
                    }
                    var buf = ""
                    func flush() {
                        if buf.isEmpty { return }
                        let rp = box.copy(); rp.name = "a:rPr"
                        p.kids.append(XNode("a:r", [], [rp, XNode("a:t", [], [.textNode(buf)])]))
                        buf = ""
                    }
                    for ch in ns.substring(with: rr) {
                        if ch == "\u{2028}" || ch == "\u{0B}" { flush(); let rp = box.copy(); rp.name = "a:rPr"; p.kids.append(XNode("a:br", [], [rp])) }
                        else if ch == "\u{FFFC}" || ch == "\u{200B}" { continue }
                        else { buf.append(ch) }
                    }
                    flush()
                }
            }
            if let e = (end[.pxRun] as? XBox)?.node, e.local == "rPr" { let c = e.copy(); c.name = "a:endParaRPr"; c.kids.removeAll { $0.local == "hlinkClick" }; p.kids.append(c) }
            return p
        }
        while pos < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: pos, length: 0))
            var content = r
            var end = tail
            if r.length > 0, let c = ns.substring(with: NSRange(location: NSMaxRange(r) - 1, length: 1)).first, c.isNewline, c != "\u{2028}" {
                content.length -= 1
                end = s.attributes(at: NSMaxRange(r) - 1, effectiveRange: nil)
            } else if r.length > 0 { end = s.attributes(at: NSMaxRange(r) - 1, effectiveRange: nil) }
            out.append(para(content, end))
            pos = NSMaxRange(r)
        }
        if ns.length == 0 || ns.hasSuffix("\n") { out.append(para(NSRange(location: ns.length, length: 0), tail)) }
        return out
    }
}

/// Правка свойств текста: одна и та же функция работает и для выделенного текста, и для целой фигуры
enum RunEdit {
    case bold(Bool), italic(Bool), underline(Bool), strike(Bool)
    case size(Double), grow(Int), font(String), color(ColorSpec), highlight(ColorSpec?), baseline(Int), clear
    case shadow(ShadowSpec, ColorSpec?)
    case link(XNode?)
    case linkColor(ColorSpec?)      // nil — цвет ссылок темы
    case replace(XNode)      // перенос стиля: всё оформление целиком

    /// Отметка «у ссылки свой цвет»: без неё PowerPoint красит ссылку цветом темы
    static func ownColor(_ h: XNode) -> Bool { h.descend("hlinkClr")?["val"] == "tx" }
    static func setOwnColor(_ h: XNode, _ on: Bool) {
        let id = "{A12FA001-AC4F-418D-AE19-62706E023703}"
        if let l = h.first("extLst") {
            l.kids.removeAll { $0["uri"] == id }
            if l.elements.isEmpty { h.remove("extLst") }
        }
        guard on else { return }
        h.ensure("a:extLst").kids.append(XNode("a:ext", [(k: "uri", v: id)], [XNode("ahyp:hlinkClr", [(k: "xmlns:ahyp", v: "http://schemas.microsoft.com/office/drawing/2018/hyperlinkcolor"), (k: "val", v: "tx")])]))
    }

    static let steps: [Double] = [8, 9, 10, 10.5, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 40, 44, 48, 54, 60, 66, 72, 80, 88, 96, 115, 138, 166, 199, 239, 287, 344, 413]
    private static let afterFill = ["effectLst", "effectDag", "highlight", "uLnTx", "uLn", "uFillTx", "uFill", "latin", "ea", "cs", "sym", "hlinkClick", "hlinkMouseOver", "rtl", "extLst"]

    func apply(_ n: XNode, currentSize: Double) {
        switch self {
        case .bold(let v): n["b"] = v ? "1" : "0"
        case .italic(let v): n["i"] = v ? "1" : "0"
        case .underline(let v): n["u"] = v ? "sng" : "none"
        case .strike(let v): n["strike"] = v ? "sngStrike" : "noStrike"
        case .baseline(let v): n["baseline"] = v == 0 ? nil : String(v)
        case .size(let v): n["sz"] = String(Int((min(max(v, 1), 4000) * 100).rounded()))
        case .grow(let d):
            let v = d > 0 ? RunEdit.steps.first(where: { $0 > currentSize + 0.01 }) : RunEdit.steps.last(where: { $0 < currentSize - 0.01 })
            if let v = v { n["sz"] = String(Int(v * 100)) }
        case .font(let f):
            n.kids.removeAll { ["latin", "cs"].contains($0.local) }
            n.insert(XNode("a:latin", [(k: "typeface", v: f)]), before: ["ea", "cs", "sym", "hlinkClick", "hlinkMouseOver", "rtl", "extLst"])
            n.insert(XNode("a:cs", [(k: "typeface", v: f)]), before: ["sym", "hlinkClick", "hlinkMouseOver", "rtl", "extLst"])
        case .color(let c):
            n.kids.removeAll { Ctx.fillNames.contains($0.local) }
            n.insert(Snip.solid(c), before: RunEdit.afterFill)
            if let h = n.first("hlinkClick") { RunEdit.setOwnColor(h, true) }
        case .linkColor(let c):
            guard let h = n.first("hlinkClick") else { return }
            if let c = c { RunEdit.color(c).apply(n, currentSize: currentSize); return }
            RunEdit.setOwnColor(h, false)
            n.kids.removeAll { Ctx.fillNames.contains($0.local) }
        case .shadow(let s, let c):
            // Выключенная тень оставляет пустой effectLst: он отменяет тень, пришедшую из макета
            n.remove("effectDag")
            s.write(n.ensure("a:effectLst", before: Array(RunEdit.afterFill.dropFirst())), color: c, letters: true)
        case .replace(let f):
            // Язык и ссылка принадлежат самому тексту, а не его стилю
            n.attrs = n.attrs.filter { ["lang", "altLang"].contains($0.k) } + f.attrs
            n.kids = f.kids.map { $0.copy() } + n.kids.filter { ["hlinkClick", "hlinkMouseOver"].contains($0.local) }
        case .link(let h):
            let own = n.first("hlinkClick").map { RunEdit.ownColor($0) } ?? false
            n.kids.removeAll { $0.local == "hlinkClick" }
            // Новая ссылка красится цветом ссылок темы; если меняют адрес у перекрашенной, её цвет остаётся
            if (h == nil) == own { n.kids.removeAll { Ctx.fillNames.contains($0.local) } }
            if let h = h {
                let c = h.copy()
                if own { RunEdit.setOwnColor(c, true) }
                n.insert(c, before: ["hlinkMouseOver", "rtl", "extLst"])
            }
        case .highlight(let c):
            n.remove("highlight")
            if let c = c { n.insert(XNode("a:highlight", [], [c.node]), before: Array(RunEdit.afterFill.dropFirst(3))) }
        case .clear:
            n.attrs.removeAll { !["lang", "altLang"].contains($0.k) }
            n.kids.removeAll { !["hlinkClick", "hlinkMouseOver"].contains($0.local) }
            if let h = n.first("hlinkClick") { RunEdit.setOwnColor(h, false) }
        }
    }
}

enum ParaEdit {
    case align(String), bullet(Bool), numbered(Bool), level(Int), spacing(Int)
    case marker(ListKind.Mark), numbering(String, Int), markColor(ColorSpec?), markSize(Int)
    private static let order = ["lnSpc", "spcBef", "spcAft", "buClrTx", "buClr", "buSzTx", "buSzPct", "buSzPts", "buFontTx", "buFont", "buNone", "buAutoNum", "buChar", "buBlip", "tabLst", "defRPr", "extLst"]
    private static func after(_ n: String) -> [String] { Array(order[(order.firstIndex(of: n)! + 1)...]) }

    /// inherited: есть ли маркер и отступ у этого уровня по наследству
    func apply(_ n: XNode, inheritedIndent: Bool) {
        func mark(_ x: XNode?, _ on: Bool, font: XNode? = nil, indent: Int = 342900) {
            n.kids.removeAll { ["buNone", "buAutoNum", "buChar", "buBlip", "buFont", "buFontTx"].contains($0.local) }
            if on, let x = x {
                if x.local == "buChar" { n.insert(font ?? XNode("a:buFont", [(k: "typeface", v: "Arial")]), before: ParaEdit.after("buFont")) }
                n.insert(x, before: ParaEdit.after(x.local))
                if !inheritedIndent {
                    let l = n.int("lvl") ?? 0
                    // Уже настроенный отступ списка остаётся
                    if n.int("indent") ?? 0 >= 0 { n["marL"] = String(indent + 457200 * l); n["indent"] = String(-indent) }
                }
            } else {
                n.insert(XNode("a:buNone"), before: ParaEdit.after("buNone"))
                n["marL"] = "0"; n["indent"] = "0"
            }
        }
        switch self {
        case .align(let a): n["algn"] = a
        case .bullet(let on): if on { n["marL"] = nil; n["indent"] = nil }; mark(XNode("a:buChar", [(k: "char", v: "•")]), on)
        case .numbered(let on): if on { n["marL"] = nil; n["indent"] = nil }; mark(XNode("a:buAutoNum", [(k: "type", v: "arabicPeriod")]), on)
        case .marker(let m):
            if n.int("indent") ?? 0 >= 0 { n["marL"] = nil; n["indent"] = nil }
            mark(XNode("a:buChar", [(k: "char", v: m.char)]), true, font: ListKind.font(m))
        case .numbering(let t, let start):
            if n.int("indent") ?? 0 >= 0 { n["marL"] = nil; n["indent"] = nil }
            var a: [(k: String, v: String)] = [(k: "type", v: t)]
            if start > 1 { a.append((k: "startAt", v: String(start))) }
            mark(XNode("a:buAutoNum", a), true, indent: t.hasPrefix("roman") ? 457200 : 342900)
            // Номер набирается шрифтом текста, а не унаследованным символьным
            n.insert(XNode("a:buFont", [(k: "typeface", v: "+mj-lt")]), before: ParaEdit.after("buFont"))
        case .markColor(let c):
            n.kids.removeAll { ["buClr", "buClrTx"].contains($0.local) }
            if let c = c { n.insert(XNode("a:buClr", [], [c.node]), before: ParaEdit.after("buClr")) } else { n.insert(XNode("a:buClrTx"), before: ParaEdit.after("buClrTx")) }
        case .markSize(let p):
            n.kids.removeAll { ["buSzTx", "buSzPct", "buSzPts"].contains($0.local) }
            n.insert(XNode("a:buSzPct", [(k: "val", v: String(p * 1000))]), before: ParaEdit.after("buSzPct"))
        case .level(let d):
            let l = min(8, max(0, (n.int("lvl") ?? 0) + d))
            n["lvl"] = l == 0 ? nil : String(l)
            if let m = n.int("marL"), n.int("indent") ?? 0 < 0 { n["marL"] = String(max(342900, m + 457200 * d)) }
        case .spacing(let p):
            n.remove("lnSpc")
            n.insert(XNode("a:lnSpc", [], [XNode("a:spcPct", [(k: "val", v: String(p * 1000))])]), before: ParaEdit.after("lnSpc"))
        }
    }
}
