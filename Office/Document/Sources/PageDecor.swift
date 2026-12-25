// Подложка, цвет и рамка страницы.
import AppKit
import UniformTypeIdentifiers

/// Подложка в записи Word: надпись или рисунок в колонтитуле, позади текста
struct Water {
    var text = "", image: NSImage?, w = 0.0, h = 0.0, angle = 0.0, color = RGBA(r: 0.75, g: 0.75, b: 0.75), alpha = 0.5, font = "Arial"

    static func shape(_ n: XNode) -> XNode? {
        var out: XNode?
        n.walk { x in if out == nil, x.name == "v:shape", let i = x["id"], i.contains("WaterMark") || i.contains("Watermark") { out = x } }
        return out
    }
    init(text: String, diagonal: Bool, color: RGBA, alpha: Double, font: String) { self.text = text; angle = diagonal ? 315 : 0; self.color = color; self.alpha = alpha; self.font = font }
    init?(_ part: String, _ b: Book) {
        guard let s = b.pack.tree(part).flatMap({ Water.shape($0) }) else { return nil }
        func v(_ st: String?, _ k: String) -> String? {
            for p in (st ?? "").components(separatedBy: ";") { let q = p.components(separatedBy: ":"); if q.count == 2, q[0].trimmingCharacters(in: .whitespaces) == k { return q[1].trimmingCharacters(in: .whitespaces) } }
            return nil
        }
        func size(_ k: String) -> Double { let t = v(s["style"], k) ?? "", d = Double(t.filter { $0.isNumber || $0 == "." }) ?? 0; return t.hasSuffix("in") ? d * 72 : d }
        w = size("width"); h = size("height"); angle = Double(v(s["style"], "rotation") ?? "") ?? 0
        guard w > 1, h > 1 else { return nil }
        if let d = s.first("imagedata") {
            guard let r = b.pack.rel(part, d.rAttr("id")), !r.external, let x = b.pack.blob(r.target) else { return nil }
            image = x.image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) } ?? x.vector
            alpha = d["gain"] == nil ? 1 : 0.3
            if image == nil { return nil }
            return
        }
        text = s.first("textpath")?["string"] ?? ""
        let f = (s["fillcolor"] ?? "silver").components(separatedBy: " ")[0], names = ["silver": "C0C0C0", "gray": "808080", "red": "FF0000", "black": "000000", "blue": "0000FF", "green": "008000", "white": "FFFFFF"]
        color = RGBA(hex: names[f] ?? f.replacingOccurrences(of: "#", with: "")) ?? RGBA(hex: "C0C0C0")!
        let o = s.first("fill")?["opacity"] ?? "1"
        alpha = o.hasSuffix("f") ? (Double(o.dropLast()) ?? 65536) / 65536 : (Double(o.hasPrefix(".") ? "0" + o : o) ?? 1)
        font = v(s.first("textpath")?["style"], "font-family")?.replacingOccurrences(of: "\"", with: "") ?? "Arial"
        if text.isEmpty { return nil }
    }
    private var line: CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: Fonts.font(font, 100, bold: false, italic: false)])) }
    /// Размер по листу: наискосок надпись занимает диагональ, прямо — ширину текста
    mutating func fit(_ g: Geo) {
        var a: CGFloat = 0, d: CGFloat = 0
        let wide = Double(CTLineGetTypographicBounds(line, &a, &d, nil)), high = Double(a + d), k = max(0.3, wide / max(1, high)), bw = g.width, bh = max(100, g.h - g.top - g.bottom)
        if angle == 0 { w = min(bw, bh * 0.4 * k); h = w / k } else { let side: Double = 0.95 * 1.41421 * min(bw, bh); w = side / (1 + 1 / k); h = w / k }
    }
    func draw(_ g: Geo, _ cg: CGContext) {
        cg.saveGState(); defer { cg.restoreGState() }
        cg.translateBy(x: CGFloat(g.left + g.width / 2), y: CGFloat(g.top + (g.h - g.top - g.bottom) / 2))
        cg.rotate(by: CGFloat(angle * .pi / 180))
        let box = NSRect(x: -w / 2, y: -h / 2, width: w, height: h)
        if let i = image { i.draw(in: box, from: .zero, operation: .sourceOver, fraction: CGFloat(alpha), respectFlipped: true, hints: nil); return }
        var a: CGFloat = 0, d: CGFloat = 0
        let l = line, wide = CGFloat(CTLineGetTypographicBounds(l, &a, &d, nil))
        guard wide > 0, a + d > 0 else { return }
        cg.translateBy(x: box.minX, y: box.minY)
        cg.scaleBy(x: box.width / wide, y: box.height / (a + d))
        cg.translateBy(x: 0, y: a); cg.scaleBy(x: 1, y: -1)
        cg.textMatrix = .identity; cg.textPosition = .zero
        cg.setAlpha(CGFloat(alpha))
        // Буквы одним слоем: в местах наложения не темнее
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        cg.setFillColor(color.cg)
        for r in (CTLineGetGlyphRuns(l) as? [CTRun]) ?? [] {
            guard let f = (CTRunGetAttributes(r) as NSDictionary)[kCTFontAttributeName as String] else { continue }
            let font = f as! CTFont
            for k in 0..<CTRunGetGlyphCount(r) {
                var q = CGGlyph(), p = CGPoint.zero
                CTRunGetGlyphs(r, CFRange(location: k, length: 1), &q); CTRunGetPositions(r, CFRange(location: k, length: 1), &p)
                if let o = CTFontCreatePathForGlyph(font, q, nil) { cg.addPath(o.copy(using: [CGAffineTransform(translationX: p.x, y: p.y)]) ?? o); cg.fillPath() }
            }
        }
        cg.endTransparencyLayer()
    }

    private static let spaces = "xmlns:v=\"urn:schemas-microsoft-com:vml\" xmlns:o=\"urn:schemas-microsoft-com:office:office\""
    private static let place = "position:absolute;margin-left:0;margin-top:0;width:%@pt;height:%@pt;%@z-index:-251658752;mso-position-horizontal:center;mso-position-horizontal-relative:margin;mso-position-vertical:center;mso-position-vertical-relative:margin"
    private static func esc(_ s: String) -> String { var o = ""; XNode.escape(s, attr: true, &o); return o }
    /// Кусок текста с подложкой: ровно та запись, которую делает сам Word, поэтому он узнаёт её и умеет убрать
    func node(_ number: Int, rel: String?) -> XNode {
        let st = String(format: Water.place, String(format: "%.1f", w), String(format: "%.1f", h), angle == 0 ? "" : "rotation:\(Int(angle));")
        var x = "<w:r><w:rPr><w:noProof/></w:rPr><w:pict \(Water.spaces)>"
        if let r = rel {
            x += "<v:shapetype id=\"_x0000_t75\" coordsize=\"21600,21600\" o:spt=\"75\" o:preferrelative=\"t\" path=\"m@4@5l@4@11@9@11@9@5xe\" filled=\"f\" stroked=\"f\"><v:stroke joinstyle=\"miter\"/><v:formulas><v:f eqn=\"if lineDrawn pixelLineWidth 0\"/><v:f eqn=\"sum @0 1 0\"/><v:f eqn=\"sum 0 0 @1\"/><v:f eqn=\"prod @2 1 2\"/><v:f eqn=\"prod @3 21600 pixelWidth\"/><v:f eqn=\"prod @3 21600 pixelHeight\"/><v:f eqn=\"sum @0 0 1\"/><v:f eqn=\"prod @6 1 2\"/><v:f eqn=\"prod @7 21600 pixelWidth\"/><v:f eqn=\"sum @8 21600 0\"/><v:f eqn=\"prod @7 21600 pixelHeight\"/><v:f eqn=\"sum @10 21600 0\"/></v:formulas><v:path o:extrusionok=\"f\" gradientshapeok=\"t\" o:connecttype=\"rect\"/><o:lock v:ext=\"edit\" aspectratio=\"t\"/></v:shapetype>"
            x += "<v:shape id=\"WordPictureWatermark\(number)\" o:spid=\"_x0000_s\(2048 + number)\" type=\"#_x0000_t75\" style=\"\(st)\" o:allowincell=\"f\"><v:imagedata xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" r:id=\"\(r)\" o:title=\"\" gain=\"19661f\" blacklevel=\"22938f\"/></v:shape>"
        } else {
            x += "<v:shapetype id=\"_x0000_t136\" coordsize=\"21600,21600\" o:spt=\"136\" adj=\"10800\" path=\"m@7,l@8,m@5,21600l@6,21600e\"><v:formulas><v:f eqn=\"sum #0 0 10800\"/><v:f eqn=\"prod #0 2 1\"/><v:f eqn=\"sum 21600 0 @1\"/><v:f eqn=\"sum 0 0 @2\"/><v:f eqn=\"sum 21600 0 @3\"/><v:f eqn=\"if @0 @3 0\"/><v:f eqn=\"if @0 21600 @1\"/><v:f eqn=\"if @0 0 @2\"/><v:f eqn=\"if @0 @4 21600\"/><v:f eqn=\"mid @5 @6\"/><v:f eqn=\"mid @8 @5\"/><v:f eqn=\"mid @7 @8\"/><v:f eqn=\"mid @6 @7\"/><v:f eqn=\"sum @6 0 @5\"/></v:formulas><v:path textpathok=\"t\" o:connecttype=\"custom\" o:connectlocs=\"@9,0;@10,10800;@11,21600;@12,10800\" o:connectangles=\"270,180,90,0\"/><v:textpath on=\"t\" fitshape=\"t\"/><v:handles><v:h position=\"#0,bottomRight\" xrange=\"6629,14971\"/></v:handles><o:lock v:ext=\"edit\" text=\"t\" shapetype=\"t\"/></v:shapetype>"
            x += "<v:shape id=\"PowerPlusWaterMarkObject\(number)\" o:spid=\"_x0000_s\(2048 + number)\" type=\"#_x0000_t136\" style=\"\(st)\" o:allowincell=\"f\" fillcolor=\"#\(color.hex.lowercased())\" stroked=\"f\"><v:fill opacity=\"\(String(format: "%.2f", alpha))\"/><v:textpath style=\"font-family:&quot;\(Water.esc(font))&quot;;font-size:1pt\" string=\"\(Water.esc(text))\"/></v:shape>"
        }
        return XNode.make(x + "</w:pict></w:r>")
    }
}

/// Рамка вокруг страницы
struct PageRim: Equatable {
    var kind = "single", width = 1.0, color = "000000", space = 24.0, text = false, pages = ""      // pages: "", firstPage, notFirstPage
    static let kinds = [("single", "Линия"), ("double", "Двойная"), ("dashed", "Штрихи"), ("dotted", "Точки"), ("thinThickSmallGap", "Тонкая и толстая")]
    init() {}
    init?(_ sect: XNode?) {
        guard let n = sect?.first("pgBorders"), let e = n.elements.first(where: { !["nil", "none"].contains($0.val ?? "none") }) else { return nil }
        kind = e.val ?? "single"; width = min(6, max(0.25, (e.dbl("w:sz") ?? 8) / 8)); color = RGBA(hex: e["w:color"])?.hex ?? "000000"
        space = e.dbl("w:space") ?? 24; text = n["w:offsetFrom"] != "page"; pages = n["w:display"] == "allPages" ? "" : n["w:display"] ?? ""
    }
    var node: XNode {
        var a = [("offsetFrom", text ? "text" : "page")]
        if !pages.isEmpty { a.insert(("display", pages), at: 0) }
        return W("pgBorders", nil, a, ["top", "left", "bottom", "right"].map { W($0, kind, [("sz", String(Int((width * 8).rounded()))), ("space", String(Int(min(31, space)))), ("color", color)]) })
    }
    func rect(_ g: Geo) -> CGRect {
        let s = space + width / 2
        return text ? CGRect(x: g.left - s, y: g.top - s, width: g.width + 2 * s, height: g.h - g.top - g.bottom + 2 * s) : CGRect(x: s, y: s, width: g.w - 2 * s, height: g.h - 2 * s)
    }
    func draw(_ r: CGRect, _ cg: CGContext, k: Double = 1) {
        let w = CGFloat(width * k)
        cg.saveGState(); defer { cg.restoreGState() }
        cg.setStrokeColor((RGBA(hex: color) ?? .black).cg); cg.setLineWidth(w)
        switch kind {
        case "double": cg.stroke(r); cg.stroke(r.insetBy(dx: w * 2.2, dy: w * 2.2))
        case "thinThickSmallGap": cg.setLineWidth(w * 0.45); cg.stroke(r); cg.setLineWidth(w); cg.stroke(r.insetBy(dx: w * 1.6, dy: w * 1.6))
        case "dashed", "dashSmallGap": cg.setLineDash(phase: 0, lengths: [w * 4 + 1, w * 2 + 1]); cg.stroke(r)
        case "dotted": cg.setLineCap(.round); cg.setLineDash(phase: 0, lengths: [0.01, w * 2.4]); cg.stroke(r)
        default: cg.stroke(r)
        }
    }
}

extension PagesView {
    /// То, что лежит под текстом: цвет бумаги, подложка и рамка
    func paper(_ s: Sheet, color: Bool) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        if color, let c = scene.book.paper { cg.setFillColor(c.cg); cg.fill(CGRect(x: 0, y: 0, width: s.geo.w, height: s.geo.h)) }
        if let p = headPart(s, top: true), let w = Water(p, scene.book) { w.draw(s.geo, cg) }
        let sec = s.index == 0 ? 0 : section(start(s))
        if let r = PageRim(node(sec)) {
            let first = s.index == 0 || (s.index > 0 && sheets.indices.contains(s.index - 1) && section(start(sheets[s.index - 1])) != sec)
            if r.pages.isEmpty || (r.pages == "firstPage") == first { r.draw(r.rect(s.geo), cg) }
        }
    }
}

extension Editor {
    private func begin() { closeHead(); unpick(); goHome() }

    // MARK: Цвет страницы

    func paperColor(_ c: ColorSpec?) {
        begin()
        let main = book.pack.main
        guard let root = book.pack.tree(main) else { return }
        var kids = root.kids.filter { $0.local != "background" }
        if let c = c { kids.insert(W("background", nil, colorAttrs(c, "color", "themeColor")), at: 0) }
        var l: [(part: String, tree: XNode)] = [(part: main, tree: XNode(root.name, root.attrs, kids))]
        var part = book.pack.related(main, "settings")
        if part == nil {
            part = "word/settings.xml"
            book.pack.put("word/settings.xml", Root.w("settings"), type: Pack.ct + "settings+xml")
            book.pack.addRel(main, kind: "settings", target: "word/settings.xml")
        }
        if let p = part, let s = book.pack.tree(p)?.copy() {
            s.remove("displayBackgroundShape")
            if c != nil {
                let before = Set(["writeProtection", "view", "zoom", "removePersonalInformation", "removeDateAndTime", "doNotDisplayPageBoundaries"])
                s.kids.insert(W("displayBackgroundShape"), at: s.kids.firstIndex { !before.contains($0.local) } ?? s.kids.count)
            }
            l.append((part: p, tree: s))
        }
        swapParts(l, "Цвет страницы")
    }

    // MARK: Рамка страницы

    var rim: PageRim? { PageRim(lastSection) }
    func pageRim(_ r: PageRim?) { section("Рамка страницы") { n in n.set(r?.node, "pgBorders", Order.sect) }; restyled() }

    // MARK: Подложка

    private var headerParts: [String] {
        var out: [String] = []
        for i in 0..<pages.sectionCount { for r in pages.node(i)?.all("headerReference") ?? [] { if let t = book.pack.rel(book.pack.main, r.rAttr("id"))?.target, !out.contains(t) { out.append(t) } } }
        return out
    }
    var water: Water? { for p in headerParts { if let w = Water(p, book) { return w } }; return nil }
    private static func dry(_ n: XNode) {
        n.kids.removeAll { $0.local == "r" && Water.shape($0) != nil }
        for k in n.kids { dry(k) }
        // Word оборачивает подложку в свой блок; пустой он не нужен
        n.kids.removeAll { $0.local == "sdt" && ($0.first("sdtContent")?.elements.isEmpty ?? true) }
    }
    /// nil — убрать. Подложка ставится во все виды колонтитулов, чтобы она была на каждой странице
    func setWater(_ w0: Water?, picture: (data: Data, ext: String)? = nil) {
        begin()
        undo?.beginUndoGrouping(); defer { undo?.endUndoGrouping() }
        if w0 != nil {
            var kinds = ["default"]
            if (0..<pages.sectionCount).contains(where: { pages.node($0)?.first("titlePg")?.isOn == true }) { kinds.append("first") }
            if book.pack.related(book.pack.main, "settings").flatMap({ book.pack.tree($0) })?.first("evenAndOddHeaders")?.isOn == true { kinds.append("even") }
            for k in kinds where pages.node(0)?.all("headerReference").contains(where: { ($0["w:type"] ?? "default") == k }) != true { _ = newHead(top: true, kind: k) }
        }
        var l: [(part: String, tree: XNode)] = [], n = 1
        for p in headerParts {
            guard let t = book.pack.tree(p)?.copy() else { continue }
            Editor.dry(t)
            if var w = w0 {
                var rel: String?
                if let x = picture {
                    rel = book.pack.addRel(p, kind: "image", target: book.pack.addImage(x.data, x.ext))
                    let z = w.image?.size ?? NSSize(width: 100, height: 100), k = min(geo.width / Double(max(1, z.width)), (geo.h - geo.top - geo.bottom) * 0.8 / Double(max(1, z.height)))
                    w.w = Double(z.width) * k; w.h = Double(z.height) * k; w.angle = 0
                } else { w.fit(geo) }
                let q = t.first("p") ?? { () -> XNode in let x = W("p"); t.kids.append(x); return x }()
                q.kids.insert(w.node(n, rel: rel), at: q.kids.first?.local == "pPr" ? 1 : 0)
                n += 1
            }
            l.append((part: p, tree: t))
        }
        if !l.isEmpty { swapParts(l, "Подложка") }
    }
    func waterPicture() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.message = T("Рисунок станет бледным и встанет позади текста на каждой странице")
        guard p.runModal() == .OK, let u = p.url, let d = try? Data(contentsOf: u), let (data, ext, size) = Editor.prepare(d, u.pathExtension) else { return }
        var w = Water(text: "", diagonal: false, color: .black, alpha: 0.3, font: "")
        w.image = NSImage(data: data) ?? NSImage(size: NSSize(width: size.width, height: size.height))
        setWater(w, picture: (data: data, ext: ext))
    }
}
