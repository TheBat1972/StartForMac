// Диаграмма как набор рядов: чтение из файла, сборка новой, правка на месте.
import AppKit

/// Значения по формуле диаграммы: прямо из ячеек, скрытые строки пропускаются
struct ChartFeed {
    let book: Book, sheet: Sheet
    /// Готовые значения вместо ячеек: по ним рисуются образцы, для которых в книге ничего не создаётся
    var extra: [String: [(v: Value, s: Int)]] = [:]
    static let most = 32_000
    func cells(_ f: String) -> [(v: Value, s: Int)]? {
        if let l = extra[f] { return l }
        if f.isEmpty { return nil }
        guard let g = try? Formula.read(f, Pos(0, 0), loc: false) else { return nil }
        let src = book.engine.sources(g, sheet, Pos(0, 0))
        guard !src.isEmpty else { return nil }
        var l: [(v: Value, s: Int)] = []
        for x in src {
            let d = x.sheet.d, cols = (x.area.c0...x.area.c1).filter { d.col($0)?.hidden != true }, end = x.area.wholeCols ? min(x.area.r1, max(x.area.r0, d.rows.count - 1)) : x.area.r1
            for r in x.area.r0...end {
                if r < d.rows.count, d.rows[r].hidden { continue }
                for c in cols { let q = d.cell(r, c); l.append((v: q?.v ?? .empty, s: Int(q?.s ?? 0))) }
                if l.count >= ChartFeed.most { return l }
            }
        }
        return l
    }
    func words(_ f: String) -> [String]? { cells(f)?.map { x in x.v.isEmpty ? "" : NumFmt.of(book.styles.look(x.s).code).show(x.v).text.trimmingCharacters(in: .whitespaces) } }
    func nums(_ f: String) -> [Double?]? { cells(f)?.map { $0.v.number } }
    func code(_ f: String) -> String? { cells(f)?.first { $0.v.number != nil }.map { book.styles.look($0.s).code } }
    /// Запомненное в файле — на случай, если адрес ведёт в другую книгу
    static func cache(_ n: XNode?) -> [Int: String] {
        guard let c = n?.descend("numCache") ?? n?.descend("strCache") ?? n?.descend("numLit") ?? n?.descend("strLit") else { return [:] }
        let f = NumFmt.of(c.first("formatCode")?.innerText ?? "General")
        var r: [Int: String] = [:]
        for p in c.all("pt") { if let i = p.int("idx"), let v = p.first("v")?.innerText { if f.isDate, let x = Double(v) { r[i] = f.show(.num(x)).text } else { r[i] = v } } }
        return r
    }
    static func size(_ n: XNode?) -> Int { n?.descend("ptCount")?.int("val") ?? 0 }
    func words(_ n: XNode?) -> [String] {
        if let f = n?.descend("f")?.innerText, let l = words(f) { return l }
        let c = ChartFeed.cache(n)
        return (0..<max(ChartFeed.size(n), (c.keys.max() ?? -1) + 1)).map { c[$0] ?? "" }
    }
    func nums(_ n: XNode?) -> [Double?] {
        if let f = n?.descend("f")?.innerText, let l = nums(f) { return l }
        let c = ChartFeed.cache(n)
        return (0..<max(ChartFeed.size(n), (c.keys.max() ?? -1) + 1)).map { c[$0].flatMap { Double($0) } }
    }
    func name(_ s: XNode) -> String { let t = s.first("tx"); return t?.first("v")?.innerText ?? words(t).filter { !$0.isEmpty }.joined(separator: " ") }
}

struct ChartSpec {
    struct Series {
        var name: String? = nil
        var text = ""
        var cats: String? = nil
        var vals: String
        var color: XNode? = nil
        var sizes: String? = nil, sizeName: String? = nil              // размер пузырьков
    }
    var totals: Set<Int> = [], bins: Int? = nil, step: Double? = nil, kind = ChartKind.column, list: [Series] = [], title = "", legend = "b", labels = false, grid = true
    static let plots: Set<String> = ["barChart", "bar3DChart", "lineChart", "line3DChart", "areaChart", "area3DChart", "pieChart", "pie3DChart", "ofPieChart", "doughnutChart", "scatterChart", "bubbleChart", "stockChart", "surfaceChart", "surface3DChart", "radarChart"]
    static func plotsOf(_ t: XNode?) -> [XNode] { t?.at("chart/plotArea")?.elements.filter { $0.local.hasSuffix("Chart") } ?? [] }

    /// simple — один вид на всю диаграмму: такую можно пересобрать с другими данными
    static func read(_ t: XNode) -> (spec: ChartSpec, simple: Bool) {
        if ChartX.own(t) { return readX(t) }
        var d = ChartSpec()
        let all = plotsOf(t), sers = all.flatMap { $0.all("ser") }
        d.kind = ChartKind.read(t, all)
        for s in sers {
            let p = s.first("spPr"), tx = s.first("tx")
            d.list.append(Series(name: tx?.descend("f")?.innerText, text: tx?.first("v")?.innerText ?? ChartFeed.cache(tx)[0] ?? "", cats: (s.first("cat") ?? s.first("xVal"))?.descend("f")?.innerText, vals: (s.first("val") ?? s.first("yVal"))?.descend("f")?.innerText ?? "",
                                 color: (p?.first("solidFill") ?? p?.at("ln/solidFill") ?? s.at("marker/spPr/solidFill"))?.elements.first, sizes: s.first("bubbleSize")?.descend("f")?.innerText))
        }
        var w = ""
        t.at("chart/title/tx")?.walk { if $0.local == "t" { w += $0.innerText } }
        d.title = w
        d.legend = t.at("chart/legend").map { $0.first("legendPos")?["val"] ?? "r" } ?? ""
        d.labels = all.contains { q in ([q.first("dLbls")] + q.all("ser").map { $0.first("dLbls") }).contains { $0?.first("showVal")?.flag("val") == true || $0?.first("showPercent")?.flag("val") == true } }
        d.grid = t.at("chart/plotArea")?.all("valAx").contains { $0.first("majorGridlines") != nil } ?? false
        return (d, !all.isEmpty && all.allSatisfy { plots.contains($0.local) } && !d.list.isEmpty && !d.list.contains { $0.vals.isEmpty })
    }

    // MARK: Разметка

    static func esc(_ s: String) -> String { var o = ""; XNode.escape(s, attr: true, &o); return o }
    private static let head = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
    private static let ink = "<a:solidFill><a:schemeClr val=\"tx1\"><a:lumMod val=\"65000\"/><a:lumOff val=\"35000\"/></a:schemeClr></a:solidFill>"
    private static let hair = "<a:ln w=\"9525\" cap=\"flat\" cmpd=\"sng\" algn=\"ctr\"><a:solidFill><a:schemeClr val=\"tx1\"><a:lumMod val=\"15000\"/><a:lumOff val=\"85000\"/></a:schemeClr></a:solidFill><a:round/></a:ln>"
    private static func txPr(_ z: Int) -> String { "<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"\(z)\">\(ink)</a:defRPr></a:pPr><a:endParaRPr lang=\"ru-RU\"/></a:p></c:txPr>" }
    private static func pts(_ l: [String]) -> String { "<c:ptCount val=\"\(l.count)\"/>" + l.enumerated().filter { !$0.element.isEmpty }.map { "<c:pt idx=\"\($0.offset)\"><c:v>\(esc($0.element))</c:v></c:pt>" }.joined() }
    static func labelNode(_ round: Bool) -> XNode {
        XNode.make("<c:dLbls \(head)><c:spPr><a:noFill/><a:ln><a:noFill/></a:ln></c:spPr>\(txPr(900))<c:showLegendKey val=\"0\"/><c:showVal val=\"\(round ? 0 : 1)\"/><c:showCatName val=\"0\"/><c:showSerName val=\"0\"/><c:showPercent val=\"\(round ? 1 : 0)\"/><c:showBubbleSize val=\"0\"/></c:dLbls>")
    }
    static func titleNode(_ s: String) -> XNode {
        XNode.make("<c:title \(head)><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"1400\" b=\"0\">\(ink)</a:defRPr></a:pPr><a:r><a:rPr lang=\"ru-RU\" sz=\"1400\" b=\"0\">\(ink)</a:rPr><a:t>\(esc(s))</a:t></a:r></a:p></c:rich></c:tx><c:overlay val=\"0\"/></c:title>")
    }
    static func legendNode(_ p: String) -> XNode { XNode.make("<c:legend \(head)><c:legendPos val=\"\(p)\"/><c:overlay val=\"0\"/>\(txPr(900))</c:legend>") }
    static func gridNode() -> XNode { XNode.make("<c:majorGridlines \(head)><c:spPr>\(hair)</c:spPr></c:majorGridlines>") }

    func build(_ feed: ChartFeed) -> XNode {
        if kind.ex { return buildX(feed) }
        func color(_ i: Int) -> String { var s = ""; if let k = list[i].color { k.write(&s); return s }; return "<a:schemeClr val=\"accent\(i % 6 + 1)\"/>" }
        func ref(_ tag: String, _ f: String, text: Bool) -> String {
            let cells = feed.cells(f) ?? []
            if text { return "<c:\(tag)><c:strRef><c:f>\(ChartSpec.esc(f))</c:f><c:strCache>\(ChartSpec.pts(feed.words(f) ?? []))</c:strCache></c:strRef></c:\(tag)>" }
            return "<c:\(tag)><c:numRef><c:f>\(ChartSpec.esc(f))</c:f><c:numCache><c:formatCode>\(ChartSpec.esc(feed.code(f) ?? "General"))</c:formatCode>\(ChartSpec.pts(cells.map { x in x.v.number.map { SheetWriter.num($0) } ?? "" }))</c:numCache></c:numRef></c:\(tag)>"
        }
        func numeric(_ f: String) -> Bool { let l = (feed.cells(f) ?? []).filter { !$0.v.isEmpty }; return !l.isEmpty && l.allSatisfy { $0.v.number != nil } }
        // Слои: у смешанных видов ряды лежат в разных частях, иногда на второй шкале
        struct Layer { var tag: String, rows: [Int], second = false }
        let n = list.count, every = Array(0..<n)
        var layers = [Layer(tag: kind.plot, rows: every)]
        switch kind {
        case .comboLine, .comboSecond: if n > 1 { layers = [Layer(tag: "barChart", rows: Array(0..<(n - 1))), Layer(tag: "lineChart", rows: [n - 1], second: kind == .comboSecond)] }
        case .comboArea: if n > 1 { let h = max(1, n / 2); layers = [Layer(tag: "areaChart", rows: Array(0..<h)), Layer(tag: "barChart", rows: Array(h..<n))] }
        case .stockVolume, .stockVolumeOpen: if n > 1 { layers = [Layer(tag: "barChart", rows: [0]), Layer(tag: "stockChart", rows: Array(1..<n), second: true)] }
        default: break
        }
        let gray = "<a:solidFill><a:schemeClr val=\"tx1\"><a:lumMod val=\"65000\"/><a:lumOff val=\"35000\"/></a:schemeClr></a:solidFill>"
        func shape(_ i: Int, _ tag: String) -> String {
            let fill = "<a:solidFill>\(color(i))</a:solidFill>", none = "<c:marker><c:symbol val=\"none\"/></c:marker>"
            func dot(_ z: Int) -> String { "<c:marker><c:symbol val=\"circle\"/><c:size val=\"\(z)\"/><c:spPr>\(fill)<a:ln w=\"9525\">\(fill)</a:ln></c:spPr></c:marker>" }
            func rope(_ w: Int) -> String { "<c:spPr><a:ln w=\"\(w)\" cap=\"rnd\">\(fill)<a:round/></a:ln></c:spPr>" }
            switch tag {
            case "barChart", "bar3DChart": return "<c:spPr>\(kind.stocks ? "<a:solidFill><a:schemeClr val=\"accent1\"><a:lumMod val=\"40000\"/><a:lumOff val=\"60000\"/></a:schemeClr></a:solidFill>" : fill)</c:spPr><c:invertIfNegative val=\"0\"/>"
            case "lineChart": return rope(28575) + (kind.dots ? dot(5) : none)
            case "line3DChart", "areaChart", "area3DChart", "surfaceChart", "surface3DChart": return "<c:spPr>\(fill)</c:spPr>"
            case "scatterChart": return (kind == .scatter ? "<c:spPr><a:ln w=\"19050\"><a:noFill/></a:ln></c:spPr>" : rope(22225)) + (kind.dots ? dot(6) : none)
            case "bubbleChart":
                let c = color(i), soft = c.hasSuffix("/>") ? String(c.dropLast(2)) + "><a:alpha val=\"75000\"/></" + String(c.dropFirst().prefix { $0 != " " }) + ">" : c
                return "<c:spPr><a:solidFill>\(soft)</a:solidFill></c:spPr><c:invertIfNegative val=\"0\"/>"
            case "radarChart": return kind == .radarFill ? "<c:spPr>\(fill)</c:spPr>" : rope(28575) + (kind.dots ? dot(5) : none)
            case "stockChart": return "<c:spPr><a:ln w=\"28575\" cap=\"rnd\"><a:noFill/></a:ln></c:spPr>" + (i == n - 1 && (kind == .stock || kind == .stockVolume) ? "<c:marker><c:symbol val=\"dash\"/><c:size val=\"8\"/><c:spPr>\(fill)<a:ln w=\"9525\">\(fill)</a:ln></c:spPr></c:marker>" : none)
            default: return (0..<min(200, (feed.cells(list[i].vals) ?? []).count)).map { k in "<c:dPt><c:idx val=\"\(k)\"/><c:bubble3D val=\"0\"/><c:spPr><a:solidFill><a:schemeClr val=\"accent\(k % 6 + 1)\"/></a:solidFill><a:ln w=\"19050\"><a:solidFill><a:schemeClr val=\"bg1\"/></a:solidFill></a:ln></c:spPr></c:dPt>" }.joined()
            }
        }
        var p = ""
        for y in layers {
            let tag = y.tag, group = tag == "lineChart" && kind.combo ? "standard" : (tag == "barChart" && kind.combo ? "clustered" : kind.grouping)
            p += "<c:\(tag)>"
            switch tag {
            case "barChart", "bar3DChart": p += "<c:barDir val=\"\(kind.flat ? "bar" : "col")\"/><c:grouping val=\"\(group)\"/>"
            case "lineChart", "line3DChart", "areaChart", "area3DChart": p += "<c:grouping val=\"\(group)\"/>"
            case "scatterChart": p += "<c:scatterStyle val=\"\(kind == .scatterSmooth || kind == .scatterSmoothDots ? "smoothMarker" : "lineMarker")\"/>"
            case "radarChart": p += "<c:radarStyle val=\"\(kind == .radarFill ? "filled" : "marker")\"/>"
            case "ofPieChart": p += "<c:ofPieType val=\"\(kind == .barOf ? "bar" : "pie")\"/>"
            case "surfaceChart", "surface3DChart": p += "<c:wireframe val=\"\(kind == .surfaceWire || kind == .contourWire ? 1 : 0)\"/>"
            default: break
            }
            if !["stockChart", "surfaceChart", "surface3DChart"].contains(tag) { p += "<c:varyColors val=\"\(kind.round ? 1 : 0)\"/>" }
            for i in y.rows {
                let x = list[i]
                p += "<c:ser><c:idx val=\"\(i)\"/><c:order val=\"\(i)\"/>"
                if let n = x.name { p += ref("tx", n, text: true) } else if !x.text.isEmpty { p += "<c:tx><c:v>\(ChartSpec.esc(x.text))</c:v></c:tx>" }
                p += shape(i, tag)
                if labels, !kind.sheetlike, tag != "stockChart" { var s = ""; ChartSpec.labelNode(kind.round).write(&s); p += s }
                if kind.xy {
                    if let c = x.cats, numeric(c) { p += ref("xVal", c, text: false) }
                    p += ref("yVal", x.vals, text: false)
                    if kind.bubbles { p += ref("bubbleSize", x.sizes ?? x.vals, text: false) + "<c:bubble3D val=\"\(kind == .bubble3 ? 1 : 0)\"/>" } else { p += "<c:smooth val=\"\(kind == .scatterSmooth || kind == .scatterSmoothDots ? 1 : 0)\"/>" }
                } else {
                    if let c = x.cats {
                        let lv = c.contains(":") ? feed.levels(c) : []
                        if lv.count > 1 { p += "<c:cat><c:multiLvlStrRef><c:f>\(ChartSpec.esc(c))</c:f><c:multiLvlStrCache><c:ptCount val=\"\(lv[0].count)\"/>" + lv.reversed().map { l in "<c:lvl>" + l.enumerated().filter { !$0.element.isEmpty }.map { "<c:pt idx=\"\($0.offset)\"><c:v>\(ChartSpec.esc($0.element))</c:v></c:pt>" }.joined() + "</c:lvl>" }.joined() + "</c:multiLvlStrCache></c:multiLvlStrRef></c:cat>" } else { p += ref("cat", c, text: !numeric(c)) }
                    }
                    p += ref("val", x.vals, text: false)
                    if tag == "lineChart" || tag == "line3DChart" || tag == "stockChart" { p += "<c:smooth val=\"0\"/>" }
                }
                p += "</c:ser>"
            }
            switch tag {
            case "barChart": p += "<c:gapWidth val=\"\(group == "clustered" ? 100 : 60)\"/><c:overlap val=\"\(group == "clustered" ? -10 : 100)\"/>"
            case "bar3DChart": p += "<c:gapWidth val=\"\(group == "clustered" ? 100 : 60)\"/><c:shape val=\"box\"/>"
            case "lineChart": p += "<c:marker val=\"1\"/>"
            case "pieChart": p += "<c:firstSliceAng val=\"0\"/>"
            case "ofPieChart": p += "<c:gapWidth val=\"100\"/><c:secondPieSize val=\"75\"/><c:serLines><c:spPr>\(ChartSpec.hair)</c:spPr></c:serLines>"
            case "doughnutChart": p += "<c:firstSliceAng val=\"0\"/><c:holeSize val=\"60\"/>"
            case "bubbleChart": p += "<c:bubbleScale val=\"100\"/><c:showNegBubbles val=\"0\"/>"
            case "stockChart":
                p += "<c:hiLowLines><c:spPr><a:ln w=\"12700\">\(gray)</a:ln></c:spPr></c:hiLowLines>"
                if kind == .stockOpen || kind == .stockVolumeOpen {
                    func side(_ k: String, _ h: String) -> String { "<c:\(k)><c:spPr><a:solidFill><a:srgbClr val=\"\(h)\"/></a:solidFill><a:ln w=\"9525\">\(gray)</a:ln></c:spPr></c:\(k)>" }
                    p += "<c:upDownBars><c:gapWidth val=\"100\"/>" + side("upBars", "3FA652") + side("downBars", "E0524A") + "</c:upDownBars>"
                }
            default: break
            }
            if !kind.round {
                p += y.second ? "<c:axId val=\"333333333\"/><c:axId val=\"444444444\"/>" : "<c:axId val=\"111111111\"/><c:axId val=\"222222222\"/>"
                if kind.deep || kind.sheetlike { p += "<c:axId val=\"555555555\"/>" } else if tag == "bar3DChart" || tag == "area3DChart" { p += "<c:axId val=\"0\"/>" }
            }
            p += "</c:\(tag)>"
        }
        func axis(_ tag: String, _ id: Int, _ other: Int, _ pos: String, _ lines: Bool, _ code: String, _ linked: Bool, _ rest: String, down: Bool = false, cross: String = "autoZero", gone: Bool = false) -> String {
            "<c:\(tag)><c:axId val=\"\(id)\"/><c:scaling><c:orientation val=\"\(down ? "maxMin" : "minMax")\"/></c:scaling><c:delete val=\"\(gone ? 1 : 0)\"/><c:axPos val=\"\(pos)\"/>" + (lines ? "<c:majorGridlines><c:spPr>\(ChartSpec.hair)</c:spPr></c:majorGridlines>" : "")
                + "<c:numFmt formatCode=\"\(code)\" sourceLinked=\"\(linked ? 1 : 0)\"/><c:majorTickMark val=\"none\"/><c:minorTickMark val=\"none\"/><c:tickLblPos val=\"\(tag == "catAx" && kind.plot != "radarChart" ? "low" : "nextTo")\"/><c:spPr>\(lines ? "<a:ln><a:noFill/></a:ln>" : ChartSpec.hair)</c:spPr>\(ChartSpec.txPr(900))<c:crossAx val=\"\(other)\"/><c:crosses val=\"\(cross)\"/>\(rest)</c:\(tag)>"
        }
        let catTail = "<c:auto val=\"1\"/><c:lblAlgn val=\"ctr\"/><c:lblOffset val=\"100\"/><c:noMultiLvlLbl val=\"0\"/>"
        if kind.xy {
            p += axis("valAx", 111111111, 222222222, "b", false, "General", true, "<c:crossBetween val=\"midCat\"/>") + axis("valAx", 222222222, 111111111, "l", grid, "General", true, "<c:crossBetween val=\"midCat\"/>")
        } else if !kind.round {
            let mid = kind.plot == "areaChart" && !kind.combo || kind.plot == "area3DChart" || kind.sheetlike
            p += axis("catAx", 111111111, 222222222, kind.flat ? "l" : "b", kind.plot == "radarChart", "General", true, catTail, down: kind.flat)
            p += axis("valAx", 222222222, 111111111, kind.flat ? "b" : "l", grid, kind.full ? "0%" : "General", !kind.full, "<c:crossBetween val=\"\(mid ? "midCat" : "between")\"/>", cross: kind.flat ? "max" : "autoZero")
            if layers.contains(where: { $0.second }) {
                p += axis("valAx", 444444444, 333333333, "r", false, "General", true, "<c:crossBetween val=\"between\"/>", cross: "max")
                p += axis("catAx", 333333333, 444444444, "b", false, "General", true, catTail, gone: true)
            }
            if kind.deep || kind.sheetlike {
                p += "<c:serAx><c:axId val=\"555555555\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"b\"/><c:majorTickMark val=\"none\"/><c:minorTickMark val=\"none\"/><c:tickLblPos val=\"nextTo\"/><c:spPr>\(ChartSpec.hair)</c:spPr>\(ChartSpec.txPr(900))<c:crossAx val=\"111111111\"/><c:crosses val=\"autoZero\"/></c:serAx>"
            }
        }
        var view = ""
        if kind == .pie3 { view = "<c:view3D><c:rotX val=\"30\"/><c:rotY val=\"0\"/><c:rAngAx val=\"0\"/></c:view3D>" }
        else if kind == .contour || kind == .contourWire { view = "<c:view3D><c:rotX val=\"90\"/><c:rotY val=\"0\"/><c:rAngAx val=\"0\"/><c:perspective val=\"0\"/></c:view3D>" }
        else if kind.solid { view = "<c:view3D><c:rotX val=\"15\"/><c:rotY val=\"20\"/>" + (kind.deep || kind.sheetlike ? "<c:rAngAx val=\"0\"/><c:perspective val=\"30\"/>" : "<c:rAngAx val=\"1\"/>") + "</c:view3D>" }
        var t = "", l = ""
        if !title.isEmpty { ChartSpec.titleNode(title).write(&t) }
        if !legend.isEmpty { ChartSpec.legendNode(legend).write(&l) }
        return XNode.make("<c:chartSpace \(ChartSpec.head)><c:date1904 val=\"\(Days.shift == 0 ? 0 : 1)\"/><c:roundedCorners val=\"0\"/><c:chart>\(t)<c:autoTitleDeleted val=\"\(title.isEmpty ? 1 : 0)\"/>\(view)<c:plotArea><c:layout/>\(p)</c:plotArea>\(l)<c:plotVisOnly val=\"1\"/><c:dispBlanksAs val=\"gap\"/></c:chart>"
            + "<c:spPr><a:solidFill><a:schemeClr val=\"bg1\"/></a:solidFill>\(ChartSpec.hair)</c:spPr><c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr/></a:pPr><a:endParaRPr lang=\"ru-RU\"/></a:p></c:txPr></c:chartSpace>")
    }

    // MARK: Ряды из ячеек

    static func address(_ s: Sheet, _ a: Area) -> String {
        let o = Pos(0, 0), x = Ref.make(a.start, true, true, o)
        return Formula.of([a.one ? .ref(s.name, x) : .area(s.name, x, Ref.make(Pos(a.r1, a.c1), true, true, o), 0)]).text(o, .file)
    }
    /// Первая строка — имена рядов, первый столбец — подписи, если там не числа. across: ряд — это строка; nil — решить по форме
    static func rows(_ s: Sheet, _ b: Book, _ a: Area, across: Bool?, kind: ChartKind) -> (list: [Series], across: Bool) {
        func text(_ r: Int, _ c: Int) -> Bool { let v = s.d.cell(r, c)?.v; return v?.string != nil }
        func dated(_ r: Int, _ c: Int) -> Bool { guard let x = s.d.cell(r, c), x.v.number != nil else { return false }; return NumFmt.of(b.styles.look(Int(x.s)).code).isDate }
        /// Годы в первом столбце или строке — подписи, а не ряд
        func years(_ l: [Pos]) -> Bool { let v = l.compactMap { s.d.cell($0.r, $0.c)?.v.number }; return v.count == l.count && v.count > 1 && v.allSatisfy { $0 == $0.rounded() && $0 > 1900 && $0 < 2100 } }
        let end = min(a.r1, max(a.r0, s.d.rows.count - 1)), body = a.high > 1 ? a.r0 + 1 : a.r0, side = a.wide > 1 ? a.c0 + 1 : a.c0
        let head: [Pos] = (side...a.c1).map { Pos(a.r0, $0) }, edge: [Pos] = (body...max(body, min(end, body + 200))).map { Pos($0, a.c0) }
        let corner = s.d.cell(a.r0, a.c0)?.v.isEmpty ?? true
        var top = head.contains { text($0.r, $0.c) || dated($0.r, $0.c) }, left = edge.contains { text($0.r, $0.c) || dated($0.r, $0.c) }
        if !top, a.wide > 2, corner { top = years(head) }
        if !left, a.high > 2 { left = years(edge) || kind.xy }
        top = top && a.high > 1; left = left && a.wide > 1
        let r0 = top ? a.r0 + 1 : a.r0, c0 = left ? a.c0 + 1 : a.c0
        let flip = across ?? (a.c1 - c0 > a.r1 - r0)
        var l: [Series] = []
        if flip {
            for r in r0...a.r1 where l.count < 60 { l.append(Series(name: left ? address(s, Area(Pos(r, a.c0))) : nil, cats: top ? address(s, Area(a.r0, c0, a.r0, a.c1)) : nil, vals: address(s, Area(r, c0, r, a.c1)), color: nil)) }
        } else {
            for c in c0...a.c1 where l.count < 60 { l.append(Series(name: top ? address(s, Area(Pos(a.r0, c))) : nil, cats: left ? address(s, Area(r0, a.c0, a.r1, a.c0)) : nil, vals: address(s, Area(r0, c, a.r1, c)), color: nil)) }
        }
        if kind.round { l = Array(l.prefix(1)) }
        return (l, flip)
    }
}

extension Editor {
    /// Ячейки для новой диаграммы: выделенные или вся таблица вокруг курсора
    var chartAreas: [Area]? {
        let s = sheet
        var l = area.one && sel.count == 1 || s.d.merge(active.r, active.c) == area ? [block(active)] : sel
        if let u = s.d.used { l = l.compactMap { $0.cut(u) } }
        guard s.d.used != nil, let first = l.first, !(l.count == 1 && first.one) else { return nil }
        return l
    }
    /// Заголовок, легенда и подписи, уместные для вида
    func dressChart(_ x: inout ChartSpec, _ feed: ChartFeed) {
        let k = x.kind
        x.title = ""; x.legend = "b"; x.labels = false
        if x.list.count == 1 || k.single { x.title = x.list.first?.name.flatMap { feed.words($0)?.first } ?? x.list.first?.text ?? "" }
        if x.list.count == 1, !k.round { x.legend = "" }
        if k.stocks { x.legend = "" }
        if k.sheetlike { x.legend = "r" }
        if k.round { x.labels = true; x.legend = "r" }
        if k.ex { x.legend = k == .waterfall ? "t" : (k == .box && x.list.count > 1 ? "b" : ""); x.labels = ![.histogram, .pareto, .box, .map].contains(k) }
        if k == .waterfall { x.totals = ChartSpec.guessTotals(x.list.first?.cats.flatMap { feed.words($0) } ?? []) }
    }
    func insertChart(_ k: ChartKind) {
        let s = sheet
        guard let l = chartAreas, let r = grid?.room(for: l.dropFirst().reduce(l[0]) { $0.union($1) }) else { note = T("Выделите ячейки с данными"); NSSound.beep(); return }
        var made: Art?, short = false
        edit("Вставка диаграммы") {
            var x = ChartSpec()
            x.kind = k
            let feed = ChartFeed(book: book, sheet: s), raw = chartRows(s, l, across: nil, kind: k, group: k.folds)
            guard raw.contains(where: { (feed.nums($0.vals) ?? []).contains { $0 != nil } }) else { return }
            guard let fit = ChartSpec.fitted(raw, k, feed) else { short = true; return }
            x.list = fit
            dressChart(&x, feed)
            let n = k.ex ? book.addChartX(s, x.build(feed), r.from, r.to) : book.addChart(s, x.build(feed), r.from, r.to)
            s.d.arts.append(n); s.d.touchArts()
            made = n
        }
        if made == nil { stepBack(); note = T(short ? k.needs ?? "В выделенном нет чисел" : "В выделенном нет чисел"); NSSound.beep(); return }
        pickArt(made?.id)
        if k == .map { Atlas.shared.ask() }
        if let f = chartFold?.fold { note = Tf("Одинаковые сложены: %@", f.title.isEmpty ? f.cats.text : f.title) }
    }
    /// Правка диаграммы: f получает её копию
    func editChart(_ name: String, _ f: (XNode) -> XNode?) {
        let s = sheet
        guard let k = s.d.arts.firstIndex(where: { $0.id == artID }), let t = s.d.arts[k].tree, let n = f(t.copy()) else { return }
        // Файл мог обойтись без приставок, а новые части написаны с ними
        for (q, u) in [("xmlns:c", "http://schemas.openxmlformats.org/drawingml/2006/chart"), ("xmlns:a", "http://schemas.openxmlformats.org/drawingml/2006/main")] where n[q] == nil { n[q] = u }
        edit(name) { s.d.arts[k].tree = n; s.d.touchArts() }
    }
    var chartSpec: (spec: ChartSpec, simple: Bool)? { art?.tree.map { ChartSpec.read($0) } }
    func setChartKind(_ k: ChartKind) {
        guard var x = chartSpec, x.simple, x.spec.kind != k else { return }
        let feed = ChartFeed(book: book, sheet: sheet)
        guard let fit = ChartSpec.fitted(x.spec.list, k, feed) else { note = T(k.needs ?? ""); NSSound.beep(); return }
        if chartPivot != nil {
            if k.ex || k.xy || k.stocks { note = T("Сводная диаграмма такого вида не бывает: выберите столбцы, линии, области или круговую"); NSSound.beep(); return }
            x.spec.list = chartPivot.map { book.pivotRows($0.pivot, $0.sheet) } ?? x.spec.list
            if k.round { x.spec.list = Array(x.spec.list.prefix(1)) }
        }
        if k.ex || x.spec.kind.ex { crossKind(k, x.spec); return }
        x.spec.kind = k; x.spec.list = fit
        if k.round || k.sheetlike, x.spec.legend.isEmpty { x.spec.legend = "r" }
        if k.round != ChartSpec.isRound(ChartSpec.plotsOf(art?.tree).first?.local ?? "") { x.spec.labels = k.round }
        editChart("Вид диаграммы") { old in ChartSpec.kept(old, x.spec.build(ChartFeed(book: book, sheet: sheet))) }
    }
    /// Обычная диаграмма и диаграмма нового образца лежат в разных частях файла: место на листе остаётся, начинка новая
    private func crossKind(_ k: ChartKind, _ old: ChartSpec) {
        let s = sheet
        guard let i = s.d.arts.firstIndex(where: { $0.id == artID }) else { return }
        let was = s.d.arts[i], src = chartSource
        var short = false
        edit("Вид диаграммы") {
            let feed = ChartFeed(book: book, sheet: s)
            var x = old
            x.kind = k
            // Данным нужен другой порядок: ряды собираются заново по исходным ячейкам
            let raw = src.map { chartRows($0.sheet, $0.areas, across: $0.across ? true : nil, kind: k, group: k.folds) } ?? old.list
            guard let fit = ChartSpec.fitted(raw.isEmpty ? old.list : raw, k, feed), !fit.isEmpty else { short = true; return }
            x.list = fit
            dressChart(&x, feed)
            if !old.title.isEmpty { x.title = old.title }
            let t = x.build(feed)
            var a = k.ex ? book.addChartX(s, t, was.from, was.to ?? was.from) : book.addChart(s, t, was.from, was.to ?? was.from)
            if was.to == nil { a.to = grid?.corner(was) }
            a.id = was.id
            s.d.arts[i] = a; s.d.touchArts()
            book.sweepFolds()
        }
        if short { stepBack(); note = T(k.needs ?? "В выделенном нет чисел"); NSSound.beep() } else if k == .map { Atlas.shared.ask() }
    }
    func setChartTitle(_ s: String) {
        if editX("Заголовок диаграммы", { _, c in c.remove("title"); if !s.isEmpty { c.kids.insert(ChartSpec.titleX(s), at: 0) } }) { return }
        editChart("Заголовок диаграммы") { t in
            guard let c = t.first("chart") else { return nil }
            // Место, цвет и размер прежнего заголовка остаются
            let old = c.first("title")
            c.remove("title")
            if !s.isEmpty {
                let n = ChartSpec.titleNode(s)
                if let o = old {
                    if let q = o.first("layout")?.copy() { n.insert(q, before: ["overlay", "spPr", "txPr", "extLst"]) }
                    if o.descend("rPr") ?? o.descend("defRPr") != nil { n.remove("tx"); n.kids.insert(ChartSpec.rich(s, like: o), at: 0) }
                }
                c.kids.insert(n, at: 0)
            }
            c.ensure("c:autoTitleDeleted", before: ["pivotFmts", "view3D", "floor", "sideWall", "backWall", "plotArea"])["val"] = s.isEmpty ? "1" : "0"
            return t
        }
    }
    func setChartLegend(_ p: String) {
        if editX("Легенда", { _, c in c.remove("legend"); if !p.isEmpty { c.insert(XNode("cx:legend", [(k: "pos", v: p), (k: "align", v: "ctr"), (k: "overlay", v: "0")]), before: ["extLst"]) } }) { return }
        editChart("Легенда") { t in
            guard let c = t.first("chart") else { return nil }
            if p.isEmpty { c.remove("legend") } else if let l = c.first("legend") { l.ensure("c:legendPos", before: ["legendEntry", "layout", "overlay", "spPr", "txPr", "extLst"])["val"] = p; l.remove("layout") } else { c.insert(ChartSpec.legendNode(p), before: ["plotVisOnly", "dispBlanksAs", "extLst"]) }
            return t
        }
    }
    func setChartLabels(_ on: Bool) {
        if editX("Подписи значений", { t, _ in
            for s in ChartX.series(t) where s["layoutId"] != "paretoLine" { s.remove("dataLabels"); if on { s.insert(ChartSpec.labelX(ChartX.kind(t) ?? .waterfall), before: ["dataId", "layoutPr", "axisId", "extLst"]) } }
        }) { return }
        editChart("Подписи значений") { t in
            for p in ChartSpec.plotsOf(t) where !p.local.hasPrefix("surface") && p.local != "stockChart" {
                p.remove("dLbls")
                for s in p.all("ser") {
                    s.remove("dLbls")
                    if on { s.insert(ChartSpec.labelNode(ChartSpec.isRound(p.local)), before: ["trendline", "errBars", "cat", "val", "xVal", "yVal", "bubbleSize", "smooth", "shape", "extLst"]) }
                }
            }
            return t
        }
    }
    func setChartGrid(_ on: Bool) {
        if editX("Линии сетки", { t, _ in
            for a in t.at("chart/plotArea")?.all("axis") ?? [] { a.remove("majorGridlines"); if on, a.first("valScaling") != nil, a["id"] != "2" { a.insert(XNode("cx:majorGridlines"), before: ["minorGridlines", "majorTickMarks", "minorTickMarks", "tickLabels", "numFmt", "spPr", "txPr", "extLst"]) } }
        }) { return }
        editChart("Линии сетки") { t in
            let l = t.at("chart/plotArea")?.all("valAx") ?? []
            for a in l { a.remove("majorGridlines") }
            if on, let a = l.last { a.insert(ChartSpec.gridNode(), before: ["minorGridlines", "title", "numFmt", "majorTickMark", "minorTickMark", "tickLblPos", "spPr", "txPr", "crossAx"]) }
            return t
        }
    }
    /// Цвета рядов (у круговой — долей) по порядку
    func setChartColors(_ l: [ColorSpec]) {
        var ready: ((Int) -> XNode)?
        defer { if let f = ready { colorsX(f) } }
        editChart("Цвета диаграммы") { t in
            func node(_ i: Int) -> XNode {
                switch l[i % l.count] {
                case .rgb(let h): return XNode("a:srgbClr", [(k: "val", v: h)])
                case .theme(let n, let m, let o): 
                    let x = XNode("a:schemeClr", [(k: "val", v: n)])
                    if m != 100 { x.kids.append(XNode("a:lumMod", [(k: "val", v: String(m * 1000))])) }
                    if o != 0 { x.kids.append(XNode("a:lumOff", [(k: "val", v: String(o * 1000))])) }
                    return x
                }
            }
            if ChartX.own(t) { ready = node; return nil }
            /// Меняется цвет, толщина линий и прочее остаются
            func paint(_ p: XNode?, _ i: Int) { p?.walk { if $0.local == "solidFill" { let a = $0.elements.first?.first("alpha")?.copy(), n = node(i); if let q = a { n.kids.append(q) }; $0.kids = [n] } } }
            var i = 0
            for p in ChartSpec.plotsOf(t) {
                let round = ChartSpec.isRound(p.local)
                for s in p.all("ser") {
                    if round { for d in s.all("dPt") { if let q = d.first("spPr"), let f = q.first("solidFill") { f.kids = [node(d.first("idx")?.int("val") ?? 0)] } }; continue }
                    let line = p.local == "lineChart" || p.local == "scatterChart" || (p.local == "radarChart" && p.first("radarStyle")?["val"] != "filled")
                    if p.local == "stockChart" { i += 1; continue }
                    if s.first("spPr") == nil { s.insert(XNode.make("<c:spPr xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">" + (line ? "<a:ln w=\"28575\"><a:solidFill/></a:ln>" : "<a:solidFill/>") + "</c:spPr>"), before: ["invertIfNegative", "pictureOptions", "marker", "dPt", "dLbls", "trendline", "errBars", "cat", "val", "xVal", "yVal", "bubbleSize", "smooth", "shape", "extLst"]) }
                    paint(s.first("spPr"), i); paint(s.first("marker")?.first("spPr"), i)
                    if !line { s.remove("dPt") }
                    i += 1
                }
            }
            return t
        }
    }
}
