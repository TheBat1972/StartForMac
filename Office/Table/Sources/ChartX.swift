// Диаграммы нового образца (Excel 2016): каскадная, воронка, дерево, солнечные лучи, статистические, карта. В файле это отдельная разметка cx.
import AppKit

struct ChartX {
    var kind = ChartKind.waterfall, levels: [[String]] = [], rows: [ChartArt.Row] = []
    var totals: Set<Int> = [], bins: Int? = nil, step: Double? = nil, area = ""
    static let ns = "xmlns:cx=\"http://schemas.microsoft.com/office/drawing/2014/chartex\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
    static func own(_ t: XNode?) -> Bool { t?.first("chartData") != nil }
    static func series(_ t: XNode) -> [XNode] { t.at("chart/plotArea/plotAreaRegion")?.all("series") ?? [] }
    static func kind(_ t: XNode) -> ChartKind? {
        let l = series(t)
        guard let s = l.first else { return nil }
        if l.contains(where: { $0["layoutId"] == "paretoLine" }) { return .pareto }
        switch s["layoutId"] ?? "" {
        case "waterfall": return .waterfall
        case "funnel": return .funnel
        case "treemap": return .treemap
        case "sunburst": return .sunburst
        case "boxWhisker": return .box
        case "clusteredColumn": return .histogram
        case "regionMap": return .map
        default: return nil
        }
    }
    static func data(_ t: XNode, _ s: XNode) -> XNode? { let id = s.first("dataId")?["val"] ?? "0"; return t.first("chartData")?.all("data").first { $0["id"] == id } }
    static func text(_ n: XNode?) -> String {
        guard let x = n else { return "" }
        if let v = x.descend("v")?.innerText, !v.isEmpty { return v }
        var s = ""; x.walk { if $0.local == "t" { s += $0.innerText } }
        return s
    }
}

extension ChartFeed {
    /// Подписи по столбцам: у дерева их несколько, от крупного деления к мелкому
    func levels(_ f: String) -> [[String]] {
        if extra[f] != nil { return [words(f) ?? []] }
        guard let g = try? Formula.read(f, Pos(0, 0), loc: false), let src = Optional(book.engine.sources(g, sheet, Pos(0, 0))), let one = src.first else { return [] }
        if src.count > 1 {
            // Область из кусков: столбцы складываются друг под другом
            let parts = src.map { q in levels(ChartSpec.address(q.sheet, q.area)) }
            return (0..<(parts.first?.count ?? 0)).map { k in parts.flatMap { k < $0.count ? $0[k] : [] } }
        }
        let x = one, d = x.sheet.d, end = x.area.wholeCols ? min(x.area.r1, max(x.area.r0, d.rows.count - 1)) : x.area.r1
        if x.area.high == 1, x.area.wide > 1 { return [words(f) ?? []] }
        return (x.area.c0...x.area.c1).filter { d.col($0)?.hidden != true }.map { c in
            var l: [String] = []
            for r in x.area.r0...end where !(r < d.rows.count && d.rows[r].hidden) && l.count < ChartFeed.most {
                let q = d.cell(r, c)
                l.append(q.map { $0.v.isEmpty ? "" : NumFmt.of(book.styles.look(Int($0.s)).code).show($0.v).text.trimmingCharacters(in: .whitespaces) } ?? "")
            }
            return l
        }
    }
    func flat(_ f: String) -> Bool {
        guard extra[f] == nil, let g = try? Formula.read(f, Pos(0, 0), loc: false), let x = book.engine.sources(g, sheet, Pos(0, 0)).first else { return false }
        return x.area.high == 1 && x.area.wide > 1
    }
}

extension ChartSpec {
    static func readX(_ t: XNode) -> (spec: ChartSpec, simple: Bool) {
        var d = ChartSpec()
        guard let k = ChartX.kind(t) else { return (d, false) }
        d.kind = k
        for s in ChartX.series(t) where s["layoutId"] != "paretoLine" {
            guard let q = ChartX.data(t, s) else { continue }
            let c = q.first("strDim")?.first("f")?.innerText, v = q.first("numDim")?.first("f")?.innerText ?? "", tx = s.at("tx/txData")
            d.list.append(Series(name: tx?.first("f")?.innerText, text: tx?.first("v")?.innerText ?? "", cats: c, vals: v, color: s.at("spPr/solidFill")?.elements.first))
            for i in s.at("layoutPr/subtotals")?.all("idx") ?? [] { if let n = i.int("val") { d.totals.insert(n) } }
            if let b = s.at("layoutPr/binning") { d.bins = b.first("binCount").flatMap { $0.int("val") ?? Int($0.innerText) }; d.step = b.first("binSize").flatMap { $0.dbl("val") ?? Double($0.innerText) } }
        }
        d.title = ChartX.text(t.at("chart/title/tx"))
        d.legend = t.at("chart/legend").map { $0["pos"] ?? "r" } ?? ""
        d.labels = ChartX.series(t).contains { $0.first("dataLabels") != nil }
        d.grid = t.at("chart/plotArea")?.all("axis").contains { $0.first("majorGridlines") != nil } ?? false
        return (d, !d.list.isEmpty && !d.list.contains { $0.vals.isEmpty })
    }
    static func titleX(_ s: String) -> XNode {
        XNode.make("<cx:title \(ChartX.ns) pos=\"t\" align=\"ctr\" overlay=\"0\"><cx:tx><cx:txData><cx:v>\(esc(s))</cx:v></cx:txData></cx:tx><cx:txPr><a:bodyPr spcFirstLastPara=\"1\" vertOverflow=\"ellipsis\" horzOverflow=\"overflow\" wrap=\"square\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"ctr\" anchorCtr=\"1\"/><a:lstStyle/><a:p><a:pPr algn=\"ctr\" rtl=\"0\"><a:defRPr/></a:pPr><a:r><a:rPr lang=\"ru-RU\" sz=\"1400\" b=\"0\"/><a:t>\(esc(s))</a:t></a:r></a:p></cx:txPr></cx:title>")
    }
    static func labelX(_ k: ChartKind) -> XNode {
        let name = k == .treemap || k == .sunburst, pos = ["waterfall": "outEnd", "histogram": "outEnd", "pareto": "outEnd", "treemap": "inEnd", "sunburst": "ctr"][k.rawValue]
        return XNode.make("<cx:dataLabels \(ChartX.ns)\(pos.map { " pos=\"\($0)\"" } ?? "")><cx:visibility seriesName=\"0\" categoryName=\"\(name ? 1 : 0)\" value=\"\(name ? 0 : 1)\"/></cx:dataLabels>")
    }
    func buildX(_ feed: ChartFeed) -> XNode {
        func pts(_ l: [String]) -> String { l.enumerated().filter { !$0.element.isEmpty }.map { "<cx:pt idx=\"\($0.offset)\">\(ChartSpec.esc($0.element))</cx:pt>" }.joined() }
        func at(_ f: String) -> String { "<cx:f\(feed.flat(f) ? " dir=\"row\"" : "")>\(ChartSpec.esc(f))</cx:f>" }
        let sized = kind == .treemap || kind == .sunburst, first = kind == .box ? list : Array(list.prefix(1))
        var data = "", body = ""
        for (i, x) in first.enumerated() {
            data += "<cx:data id=\"\(i)\">"
            if let c = x.cats, kind != .histogram {
                // Первым идёт самый мелкий уровень
                data += "<cx:strDim type=\"cat\">" + at(c) + feed.levels(c).reversed().map { "<cx:lvl ptCount=\"\($0.count)\">\(pts($0))</cx:lvl>" }.joined() + "</cx:strDim>"
            }
            let v = (feed.nums(x.vals) ?? []).map { $0.map { SheetWriter.num($0) } ?? "" }, code = feed.code(x.vals) ?? "General"
            data += "<cx:numDim type=\"\(sized ? "size" : (kind == .map ? "colorVal" : "val"))\">" + at(x.vals) + "<cx:lvl ptCount=\"\(v.count)\" formatCode=\"\(ChartSpec.esc(code))\">\(pts(v))</cx:lvl></cx:numDim></cx:data>"
            var tx = ""
            if let n = x.name { tx = "<cx:tx><cx:txData>\(at(n))<cx:v>\(ChartSpec.esc(feed.words(n)?.first ?? ""))</cx:v></cx:txData></cx:tx>" } else if !x.text.isEmpty { tx = "<cx:tx><cx:txData><cx:v>\(ChartSpec.esc(x.text))</cx:v></cx:txData></cx:tx>" }
            var lab = "", fill = "", lay = "", id = ""
            if labels { ChartSpec.labelX(kind).write(&lab) }
            if let c = x.color { var s = ""; c.write(&s); fill = "<cx:spPr><a:solidFill>\(s)</a:solidFill></cx:spPr>" }
            switch kind {
            case .waterfall: id = "waterfall"; lay = "<cx:layoutPr><cx:subtotals>" + totals.sorted().map { "<cx:idx val=\"\($0)\"/>" }.joined() + "</cx:subtotals></cx:layoutPr>"
            case .funnel: id = "funnel"
            case .treemap: id = "treemap"; lay = "<cx:layoutPr><cx:parentLabelLayout val=\"banner\"/></cx:layoutPr>"
            case .sunburst: id = "sunburst"
            case .histogram:
                id = "clusteredColumn"
                let b = bins.map { "<cx:binCount val=\"\($0)\"/>" } ?? step.map { "<cx:binSize val=\"\(SheetWriter.num($0))\"/>" } ?? ""
                lay = "<cx:layoutPr><cx:binning intervalClosed=\"r\"" + (b.isEmpty ? "/>" : ">\(b)</cx:binning>") + "</cx:layoutPr>"
            case .pareto: id = "clusteredColumn"; lay = "<cx:layoutPr><cx:aggregation/></cx:layoutPr>"
            case .map: id = "regionMap"; lay = "<cx:layoutPr><cx:geography cultureLanguage=\"ru-RU\" cultureRegion=\"RU\" attribution=\"\"/></cx:layoutPr>"
            default: id = "boxWhisker"; lay = "<cx:layoutPr><cx:visibility meanLine=\"0\" meanMarker=\"1\" nonoutliers=\"0\" outliers=\"1\"/><cx:statistics quartileMethod=\"exclusive\"/></cx:layoutPr>"
            }
            body += "<cx:series layoutId=\"\(id)\" uniqueId=\"{\(UUID().uuidString)}\"\(kind == .pareto || kind == .box ? " formatIdx=\"\(i)\"" : "")>\(tx)\(fill)\(lab)<cx:dataId val=\"\(i)\"/>\(lay)\(kind == .pareto ? "<cx:axisId val=\"1\"/>" : "")</cx:series>"
            if kind == .pareto { body += "<cx:series layoutId=\"paretoLine\" ownerIdx=\"0\" uniqueId=\"{\(UUID().uuidString)}\" formatIdx=\"1\"><cx:axisId val=\"2\"/></cx:series>" }
        }
        let lines = grid ? "<cx:majorGridlines/>" : ""
        var axes = ""
        switch kind {
        case .waterfall: axes = "<cx:axis id=\"0\"><cx:catScaling gapWidth=\"0.5\"/><cx:tickLabels/></cx:axis><cx:axis id=\"1\"><cx:valScaling/>\(lines)<cx:tickLabels/></cx:axis>"
        case .funnel: axes = "<cx:axis id=\"1\"><cx:catScaling gapWidth=\"0.06\"/><cx:tickLabels/></cx:axis>"
        case .histogram, .pareto: axes = "<cx:axis id=\"0\"><cx:catScaling gapWidth=\"0\"/><cx:tickLabels/></cx:axis><cx:axis id=\"1\"><cx:valScaling/>\(lines)<cx:tickLabels/></cx:axis>" + (kind == .pareto ? "<cx:axis id=\"2\"><cx:valScaling max=\"1\" min=\"0\"/><cx:units unit=\"percentage\"/><cx:tickLabels/></cx:axis>" : "")
        case .box: axes = "<cx:axis id=\"0\"><cx:catScaling gapWidth=\"1\"/><cx:tickLabels/></cx:axis><cx:axis id=\"1\"><cx:valScaling/>\(lines)<cx:tickLabels/></cx:axis>"
        default: break
        }
        var t = ""
        if !title.isEmpty { ChartSpec.titleX(title).write(&t) }
        return XNode.make("<cx:chartSpace \(ChartX.ns)><cx:chartData>\(data)</cx:chartData><cx:chart>\(t)<cx:plotArea><cx:plotAreaRegion>\(body)</cx:plotAreaRegion>\(axes)</cx:plotArea>\(legend.isEmpty ? "" : "<cx:legend pos=\"\(legend)\" align=\"ctr\" overlay=\"0\"/>")</cx:chart></cx:chartSpace>")
    }
    /// Строки, которые в каскаде показывают итог, а не изменение
    static func guessTotals(_ l: [String]) -> Set<Int> {
        Set(l.indices.filter { i in let t = l[i].lowercased(); return ["итог", "всего", "остаток", "баланс", "total", "balance"].contains { t.contains($0) } })
    }
}

extension Editor {
    var chartIsX: Bool { ChartX.own(art?.tree) }
    /// Заголовок, легенда, подписи и сетка у нового образца записаны иначе. false — диаграмма обычная
    func editX(_ name: String, _ f: (XNode, XNode) -> Void) -> Bool {
        guard chartIsX else { return false }
        editChart(name) { t in guard let c = t.first("chart") else { return nil }; f(t, c); return t }
        return true
    }
    /// Несколько уровней подписей и числа рядом с ними
    func treeRows(_ s: Sheet, _ cols: [Int], _ r0: Int, _ r1: Int) -> [ChartSpec.Series] {
        let d = s.d
        func words(_ c: Int) -> Int { var n = 0; d.each(Area(min(r0 + 1, r1), c, r1, c)) { _, x in if x.v.number == nil, !x.v.isEmpty { n += 1 } }; return n }
        func nums(_ c: Int) -> Int { var n = 0; d.each(Area(min(r0 + 1, r1), c, r1, c)) { _, x in if x.v.number != nil { n += 1 } }; return n }
        guard let v = cols.last(where: { nums($0) > words($0) }) else { return [] }
        let head = r1 > r0 && d.cell(r0, v)?.v.number == nil, a = head ? r0 + 1 : r0
        var l: [Int] = []
        for c in cols where c != v { if words(c) > 0, words(c) >= nums(c) { if let e = l.last, c != e + 1 { break }; l.append(c) } else if !l.isEmpty { break } }
        if l.isEmpty, let c = cols.first(where: { $0 != v }) { l = [c] }
        return [ChartSpec.Series(name: head && !(d.cell(r0, v)?.v.isEmpty ?? true) ? ChartSpec.address(s, Area(Pos(r0, v))) : nil, cats: l.isEmpty ? nil : ChartSpec.address(s, Area(a, l[0], r1, l[l.count - 1])), vals: ChartSpec.address(s, Area(a, v, r1, v)))]
    }
    func setTotals(_ i: Int, _ on: Bool) {
        _ = editX("Итоги каскада") { t, _ in
            guard let s = ChartX.series(t).first else { return }
            let q = s.ensure("cx:layoutPr", before: ["axisId", "extLst"]).ensure("cx:subtotals")
            q.kids.removeAll { $0.int("val") == i }
            if on { q.kids.append(XNode("cx:idx", [(k: "val", v: String(i))])) }
            q.kids.sort { ($0.int("val") ?? 0) < ($1.int("val") ?? 0) }
        }
    }
    func setBins(count: Int?, size: Double?) {
        _ = editX("Интервалы") { t, _ in
            guard let b = ChartX.series(t).first?.at("layoutPr/binning") else { return }
            b.kids = []
            if let n = count { b.kids = [XNode("cx:binCount", [(k: "val", v: String(max(1, min(200, n))))])] } else if let w = size, w > 0 { b.kids = [XNode("cx:binSize", [(k: "val", v: SheetWriter.num(w))])] }
        }
    }
    func colorsX(_ node: (Int) -> XNode) {
        _ = editX("Цвета диаграммы") { t, _ in
            func paint(_ i: Int) -> XNode { XNode("cx:spPr", [], [XNode("a:solidFill", [], [node(i)])]) }
            let k = ChartX.kind(t) ?? .waterfall
            for (i, s) in ChartX.series(t).enumerated() {
                s.remove("dataPt")
                let place = ["valueColors", "valueColorPositions", "dataPt", "dataLabels", "dataId", "layoutPr", "axisId", "extLst"]
                func dot(_ n: Int, _ c: Int) { s.insert(XNode("cx:dataPt", [(k: "idx", v: String(n))], [paint(c)]), before: ["dataLabels", "dataId", "layoutPr", "axisId", "extLst"]) }
                switch k {
                case .waterfall:
                    let feed = ChartFeed(book: book, sheet: sheet), v = feed.nums(ChartX.data(t, s)?.first("numDim")?.first("f")?.innerText ?? "") ?? [], sum = ChartSpec.readX(t).spec.totals
                    for (n, x) in v.enumerated() where n < 300 { dot(n, sum.contains(n) ? 2 : ((x ?? 0) < 0 ? 1 : 0)) }
                case .treemap, .sunburst: for n in 0..<8 { dot(n, n) }
                case .map:
                    s.remove("valueColors")
                    let c = node(0), pale = ChartArt.tone(DrawInk.color(XNode("a:solidFill", [], [c]), book.styles) ?? .black, 1.82).hex
                    s.insert(XNode("cx:valueColors", [], [XNode("cx:minColor", [], [XNode("a:srgbClr", [(k: "val", v: pale)])]), XNode("cx:maxColor", [], [c])]), before: ["valueColorPositions", "dataPt", "dataLabels", "dataId", "layoutPr", "axisId", "extLst"])
                default: s.remove("spPr"); s.insert(paint(i), before: place)
                }
            }
        }
    }
}

extension Book {
    static let exType = "application/vnd.ms-office.chartex+xml", exRel = "http://schemas.microsoft.com/office/2014/relationships/chartEx"
    /// Рамка на листе для диаграммы нового образца; старые программы увидят вместо неё надпись
    func addChartX(_ s: Sheet, _ t: XNode, _ from: Peg, _ to: Peg) -> Art {
        let home = drawingHome(s), part = pack.free("xl/charts/chartEx", "xml")
        pack.put(part, t, type: Book.exType)
        pack.loosen(part)
        let id = pack.addRel(home, kind: "chartEx", target: part, type: Book.exRel), n = 2 + s.d.arts.reduce(0) { max($0, $1.anchor.descend("cNvPr")?.int("id") ?? 0) }
        let k = ChartX.kind(t), need = k == .funnel ? ("cx2", "2015/10/21") : (k == .map ? ("cx4", "2016/5/10") : ("cx1", "2015/9/8"))
        func peg(_ k: String, _ p: Peg) -> String { "<xdr:\(k)><xdr:col>\(p.c)</xdr:col><xdr:colOff>\(p.dx)</xdr:colOff><xdr:row>\(p.r)</xdr:row><xdr:rowOff>\(p.dy)</xdr:rowOff></xdr:\(k)>" }
        let x = XNode.make("<xdr:twoCellAnchor \(Book.drawNS)>" + peg("from", from) + peg("to", to)
            + "<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><mc:Choice xmlns:\(need.0)=\"http://schemas.microsoft.com/office/drawing/\(need.1)/chartex\" Requires=\"\(need.0)\">"
            + "<xdr:graphicFrame macro=\"\"><xdr:nvGraphicFramePr><xdr:cNvPr id=\"\(n)\" name=\"Chart \(n - 1)\"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr><xdr:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/></xdr:xfrm><a:graphic><a:graphicData uri=\"http://schemas.microsoft.com/office/drawing/2014/chartex\"><cx:chart xmlns:cx=\"http://schemas.microsoft.com/office/drawing/2014/chartex\" r:id=\"\(id)\"/></a:graphicData></a:graphic></xdr:graphicFrame></mc:Choice>"
            + "<mc:Fallback><xdr:sp macro=\"\" textlink=\"\"><xdr:nvSpPr><xdr:cNvPr id=\"0\" name=\"\"/><xdr:cNvSpPr><a:spLocks noTextEdit=\"1\"/></xdr:cNvSpPr></xdr:nvSpPr><xdr:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"4572000\" cy=\"2743200\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:prstClr val=\"white\"/></a:solidFill><a:ln w=\"1\"><a:solidFill><a:prstClr val=\"gray\"/></a:solidFill></a:ln></xdr:spPr><xdr:txBody><a:bodyPr vertOverflow=\"clip\" horzOverflow=\"clip\"/><a:lstStyle/><a:p><a:r><a:rPr lang=\"ru-RU\" sz=\"1100\"/><a:t>\(ChartSpec.esc(T("Эта диаграмма видна в Excel 2016 и новее")))</a:t></a:r></a:p></xdr:txBody></xdr:sp></mc:Fallback></mc:AlternateContent><xdr:clientData/></xdr:twoCellAnchor>")
        return Art(x, .chart, part, t)
    }
}
