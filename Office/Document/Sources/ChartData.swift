// Данные диаграммы: чтение, запись в файл и вложенная книга Excel, которую открывает «Изменить данные» в Word.
import Foundation

/// Текст внутри разметки
enum Snip { static func esc(_ s: String) -> String { var o = ""; XNode.escape(s, attr: false, &o); return o } }

enum ChartKind: String, CaseIterable {
    case column, columnStack, columnFull, bar, barStack, line, lineMark, area, areaStack, pie, doughnut
    var title: String {
        switch self {
        case .column: return "Столбцы"
        case .columnStack: return "Столбцы с накоплением"
        case .columnFull: return "Столбцы, доли от 100%"
        case .bar: return "Полосы"
        case .barStack: return "Полосы с накоплением"
        case .line: return "Линии"
        case .lineMark: return "Линии с точками"
        case .area: return "Области"
        case .areaStack: return "Области с накоплением"
        case .pie: return "Круговая"
        case .doughnut: return "Кольцевая"
        }
    }
    var round: Bool { self == .pie || self == .doughnut }
    var plot: String {
        switch self {
        case .column, .columnStack, .columnFull, .bar, .barStack: return "barChart"
        case .line, .lineMark: return "lineChart"
        case .area, .areaStack: return "areaChart"
        case .pie: return "pieChart"
        case .doughnut: return "doughnutChart"
        }
    }
    var flat: Bool { self == .bar || self == .barStack }
    var grouping: String {
        switch self {
        case .column, .bar: return "clustered"
        case .columnStack, .barStack, .areaStack: return "stacked"
        case .columnFull: return "percentStacked"
        default: return "standard"
        }
    }
}

struct ChartData: Equatable {
    var kind = ChartKind.column
    var cats: [String] = [], names: [String] = [], vals: [[Double?]] = []      // vals — по рядам
    var src: [Int?] = []                    // каким по счёту ряд был в файле; nil — новый
    var title = "", legend = "b", labels = false, grid = true, percent = false

    static var sample: ChartData {
        var d = ChartData()
        d.cats = (1...4).map { Tf("Квартал %@", String($0)) }
        d.names = (1...3).map { Tf("Ряд %@", String($0)) }
        d.vals = [[4.3, 2.5, 3.5, 4.5], [2.4, 4.4, 1.8, 2.8], [2, 2, 3, 5]]
        d.src = [nil, nil, nil]
        return d
    }

    // MARK: Чтение

    static let plots: Set<String> = ["barChart", "bar3DChart", "lineChart", "line3DChart", "areaChart", "area3DChart", "pieChart", "pie3DChart", "doughnutChart"]
    static func series(_ space: XNode?) -> [XNode] { (space?.at("chart/plotArea")?.elements.filter { plots.contains($0.local) } ?? []).flatMap { $0.all("ser") } }

    /// Подпись с датой хранится числом дней: показывается датой
    static func words(_ n: XNode?) -> [Int: String] {
        guard let c = n?.descend("numCache") ?? n?.descend("strCache") ?? n?.descend("numLit") ?? n?.descend("strLit") else { return [:] }
        let f = (c.first("formatCode")?.innerText ?? "").lowercased().replacingOccurrences(of: "\"[^\"]*\"", with: "", options: .regularExpression), dated = f.contains("yy") || (f.contains("d") && f.contains("m") && !f.contains("red"))
        var r: [Int: String] = [:]
        for p in c.all("pt") {
            guard let i = p.int("idx"), let v = p.first("v")?.innerText else { continue }
            if dated, c.local.hasPrefix("num"), let x = Double(v) {
                let d = DateFormatter()
                d.timeZone = TimeZone(identifier: "UTC"); d.locale = Locale(identifier: Loc.english ? "en_US" : "ru_RU")
                d.dateFormat = f.contains("d") ? "dd.MM.yyyy" : "LLL yyyy"
                r[i] = d.string(from: Date(timeIntervalSince1970: (x - 25569) * 86400))
            } else { r[i] = v }
        }
        return r
    }
    static func count(_ n: XNode?) -> Int { n?.descend("ptCount")?.int("val") ?? 0 }

    /// nil — такую диаграмму здесь не править
    static func read(_ space: XNode?) -> ChartData? {
        guard let plot = space?.at("chart/plotArea") else { return nil }
        let all = plot.elements.filter { $0.local.hasSuffix("Chart") }
        guard let p = all.first, all.allSatisfy({ plots.contains($0.local) }) else { return nil }
        let sers = series(space)
        guard !sers.isEmpty, !sers.contains(where: { $0.first("cat")?.first("multiLvlStrRef") != nil }) else { return nil }
        var d = ChartData()
        let g = p.first("grouping")?["val"] ?? "standard", flat = p.first("barDir")?["val"] == "bar"
        switch p.local {
        case "lineChart", "line3DChart": d.kind = sers.contains { ($0.at("marker/symbol")?["val"] ?? "auto") != "none" } && p.first("marker")?.flag("val") != false ? .lineMark : .line
        case "areaChart", "area3DChart": d.kind = g == "standard" ? .area : .areaStack
        case "pieChart", "pie3DChart": d.kind = .pie
        case "doughnutChart": d.kind = .doughnut
        default: d.kind = flat ? (g == "clustered" || g == "standard" ? .bar : .barStack) : (g == "percentStacked" ? .columnFull : (g == "stacked" ? .columnStack : .column))
        }
        let c = words(sers.first { $0.first("cat") != nil }?.first("cat"))
        let n = sers.map { max(count($0.first("val")), count($0.first("cat"))) }.max() ?? 0
        guard n > 0, n <= 2000 else { return nil }
        d.cats = (0..<n).map { c[$0] ?? "" }
        for (i, s) in sers.enumerated() {
            let v = words(s.first("val"))
            d.names.append(words(s.first("tx"))[0] ?? s.at("tx/v")?.innerText ?? Tf("Ряд %@", String(i + 1)))
            d.vals.append((0..<n).map { v[$0].flatMap { Double($0) } })
            d.src.append(i)
        }
        d.percent = sers.contains { ($0.first("val")?.descend("formatCode")?.innerText ?? "").contains("%") }
        var t = ""
        space?.at("chart/title/tx")?.walk { if $0.local == "t" { t += $0.innerText } }
        d.title = t
        d.legend = space?.at("chart/legend").map { $0.first("legendPos")?["val"] ?? "r" } ?? ""
        d.labels = all.contains { q in ([q.first("dLbls")] + q.all("ser").map { $0.first("dLbls") }).contains { $0?.first("showVal")?.flag("val") == true || $0?.first("showPercent")?.flag("val") == true } }
        d.grid = plot.all("valAx").contains { $0.first("majorGridlines") != nil }
        return d
    }

    // MARK: Разметка

    private static let ink = "<a:solidFill><a:schemeClr val=\"tx1\"><a:lumMod val=\"65000\"/><a:lumOff val=\"35000\"/></a:schemeClr></a:solidFill>"
    private static let hair = "<a:ln w=\"9525\" cap=\"flat\" cmpd=\"sng\" algn=\"ctr\"><a:solidFill><a:schemeClr val=\"tx1\"><a:lumMod val=\"15000\"/><a:lumOff val=\"85000\"/></a:schemeClr></a:solidFill><a:round/></a:ln>"
    private static func txPr(_ sz: Int) -> String { "<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"\(sz)\">\(ink)</a:defRPr></a:pPr><a:endParaRPr lang=\"ru-RU\"/></a:p></c:txPr>" }
    static func letter(_ i: Int) -> String { var n = i + 1, s = ""; while n > 0 { n -= 1; s = String(UnicodeScalar(UInt8(65 + n % 26))) + s; n /= 26 }; return s }
    static func number(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v) }

    static func names(_ s: String, _ f: String) -> XNode { XNode.make("<c:tx><c:strRef><c:f>\(Snip.esc(f))</c:f><c:strCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>\(Snip.esc(s))</c:v></c:pt></c:strCache></c:strRef></c:tx>") }
    static func cats(_ l: [String], _ f: String) -> XNode {
        XNode.make("<c:cat><c:strRef><c:f>\(Snip.esc(f))</c:f><c:strCache><c:ptCount val=\"\(l.count)\"/>" + l.enumerated().map { "<c:pt idx=\"\($0.offset)\"><c:v>\(Snip.esc($0.element))</c:v></c:pt>" }.joined() + "</c:strCache></c:strRef></c:cat>")
    }
    static func vals(_ l: [Double?], _ f: String, _ format: String) -> XNode {
        let pts = l.enumerated().compactMap { x in x.element.map { "<c:pt idx=\"\(x.offset)\"><c:v>\(number($0))</c:v></c:pt>" } }.joined()
        return XNode.make("<c:val><c:numRef><c:f>\(Snip.esc(f))</c:f><c:numCache><c:formatCode>\(Snip.esc(format))</c:formatCode><c:ptCount val=\"\(l.count)\"/>\(pts)</c:numCache></c:numRef></c:val>")
    }
    var format: String { percent ? "0%" : "General" }
    static func labelNode(_ round: Bool) -> XNode {
        XNode.make("<c:dLbls><c:spPr><a:noFill/><a:ln><a:noFill/></a:ln></c:spPr>\(txPr(1200))<c:showLegendKey val=\"0\"/><c:showVal val=\"\(round ? 0 : 1)\"/><c:showCatName val=\"0\"/><c:showSerName val=\"0\"/><c:showPercent val=\"\(round ? 1 : 0)\"/><c:showBubbleSize val=\"0\"/></c:dLbls>")
    }
    static func titleNode(_ s: String) -> XNode {
        XNode.make("<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"1860\" b=\"0\">\(ink)</a:defRPr></a:pPr><a:r><a:rPr lang=\"ru-RU\" sz=\"1860\" b=\"0\">\(ink)</a:rPr><a:t>\(Snip.esc(s))</a:t></a:r></a:p></c:rich></c:tx><c:overlay val=\"0\"/></c:title>")
    }
    static func legendNode(_ p: String) -> XNode { XNode.make("<c:legend><c:legendPos val=\"\(p)\"/><c:overlay val=\"0\"/>\(txPr(1200))</c:legend>") }
    static func gridNode() -> XNode { XNode.make("<c:majorGridlines><c:spPr>\(hair)</c:spPr></c:majorGridlines>") }

    /// Диаграмма целиком. colors — свои цвета рядов из прежней диаграммы
    func space(_ rid: String, colors: [XNode?] = []) -> XNode {
        let n = cats.count, catF = "Sheet1!$A$2:$A$\(n + 1)"
        func color(_ i: Int) -> String { let c = i < colors.count ? colors[i] : nil; var s = ""; if let k = c { k.write(&s); return s }; return "<a:schemeClr val=\"accent\(i % 6 + 1)\"/>" }
        let plot = XNode("c:" + kind.plot)
        func add(_ xml: String) { plot.kids.append(XNode.make(xml)) }
        if kind.plot == "barChart" { add("<c:barDir val=\"\(kind.flat ? "bar" : "col")\"/>") }
        if !kind.round { add("<c:grouping val=\"\(kind.grouping)\"/>") }
        add("<c:varyColors val=\"\(kind.round ? 1 : 0)\"/>")
        for i in names.indices {
            let s = XNode("c:ser"), l = ChartData.letter(i + 1), fill = "<a:solidFill>\(color(i))</a:solidFill>"
            s.kids = [XNode("c:idx", [(k: "val", v: String(i))]), XNode("c:order", [(k: "val", v: String(i))]), ChartData.names(names[i], "Sheet1!$\(l)$1")]
            switch kind.plot {
            case "barChart": s.kids.append(XNode.make("<c:spPr>\(fill)</c:spPr>")); s.kids.append(XNode("c:invertIfNegative", [(k: "val", v: "0")]))
            case "lineChart":
                s.kids.append(XNode.make("<c:spPr><a:ln w=\"28575\" cap=\"rnd\">\(fill)<a:round/></a:ln></c:spPr>"))
                s.kids.append(XNode.make(kind == .line ? "<c:marker><c:symbol val=\"none\"/></c:marker>" : "<c:marker><c:symbol val=\"circle\"/><c:size val=\"7\"/><c:spPr>\(fill)<a:ln w=\"9525\">\(fill)</a:ln></c:spPr></c:marker>"))
            case "areaChart": s.kids.append(XNode.make("<c:spPr>\(fill)</c:spPr>"))
            default:
                for k in 0..<n { s.kids.append(XNode.make("<c:dPt><c:idx val=\"\(k)\"/><c:bubble3D val=\"0\"/><c:spPr><a:solidFill><a:schemeClr val=\"accent\(k % 6 + 1)\"/></a:solidFill><a:ln w=\"19050\"><a:solidFill><a:schemeClr val=\"bg1\"/></a:solidFill></a:ln></c:spPr></c:dPt>")) }
            }
            if labels { s.kids.append(ChartData.labelNode(kind.round)) }
            s.kids.append(ChartData.cats(cats, catF))
            s.kids.append(ChartData.vals(vals[i], "Sheet1!$\(l)$2:$\(l)$\(n + 1)", format))
            if kind.plot == "lineChart" { s.kids.append(XNode("c:smooth", [(k: "val", v: "0")])) }
            plot.kids.append(s)
        }
        switch kind.plot {
        case "barChart": add("<c:gapWidth val=\"\(kind.grouping == "clustered" ? 100 : 60)\"/>"); add("<c:overlap val=\"\(kind.grouping == "clustered" ? -10 : 100)\"/>")
        case "lineChart": add("<c:marker val=\"1\"/>")
        case "pieChart": add("<c:firstSliceAng val=\"0\"/>")
        case "doughnutChart": add("<c:firstSliceAng val=\"0\"/>"); add("<c:holeSize val=\"62\"/>")
        default: break
        }
        let area = XNode("c:plotArea", [], [XNode("c:layout"), plot])
        if !kind.round {
            add("<c:axId val=\"111111111\"/>"); add("<c:axId val=\"222222222\"/>")
            let fmt = kind == .columnFull ? "0%" : format
            area.kids.append(XNode.make("<c:catAx><c:axId val=\"111111111\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"\(kind.flat ? "l" : "b")\"/><c:numFmt formatCode=\"General\" sourceLinked=\"1\"/><c:majorTickMark val=\"none\"/><c:minorTickMark val=\"none\"/><c:tickLblPos val=\"nextTo\"/><c:spPr>\(ChartData.hair)</c:spPr>\(ChartData.txPr(1200))<c:crossAx val=\"222222222\"/><c:crosses val=\"autoZero\"/><c:auto val=\"1\"/><c:lblAlgn val=\"ctr\"/><c:lblOffset val=\"100\"/><c:noMultiLvlLbl val=\"0\"/></c:catAx>"))
            let v = XNode.make("<c:valAx><c:axId val=\"222222222\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"\(kind.flat ? "b" : "l")\"/><c:numFmt formatCode=\"\(fmt)\" sourceLinked=\"\(kind == .columnFull ? 0 : 1)\"/><c:majorTickMark val=\"none\"/><c:minorTickMark val=\"none\"/><c:tickLblPos val=\"nextTo\"/><c:spPr><a:ln><a:noFill/></a:ln></c:spPr>\(ChartData.txPr(1200))<c:crossAx val=\"111111111\"/><c:crosses val=\"autoZero\"/><c:crossBetween val=\"\(kind.plot == "areaChart" ? "midCat" : "between")\"/></c:valAx>")
            if grid { v.insert(ChartData.gridNode(), before: ["numFmt"]) }
            area.kids.append(v)
        }
        let chart = XNode("c:chart")
        if !title.isEmpty { chart.kids.append(ChartData.titleNode(title)) }
        chart.kids.append(XNode("c:autoTitleDeleted", [(k: "val", v: title.isEmpty ? "1" : "0")]))
        chart.kids.append(area)
        if !legend.isEmpty { chart.kids.append(ChartData.legendNode(legend)) }
        chart.kids.append(XNode("c:plotVisOnly", [(k: "val", v: "1")]))
        chart.kids.append(XNode("c:dispBlanksAs", [(k: "val", v: "gap")]))
        let root = XNode("c:chartSpace", [(k: "xmlns:c", v: "http://schemas.openxmlformats.org/drawingml/2006/chart"), (k: "xmlns:a", v: "http://schemas.openxmlformats.org/drawingml/2006/main"), (k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships")])
        root.kids = [XNode("c:date1904", [(k: "val", v: "0")]), XNode("c:roundedCorners", [(k: "val", v: "0")]), chart,
                     XNode.make("<c:spPr><a:noFill/><a:ln><a:noFill/></a:ln></c:spPr>"), XNode.make("<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr/></a:pPr><a:endParaRPr lang=\"ru-RU\"/></a:p></c:txPr>"),
                     XNode("c:externalData", [(k: "r:id", v: rid)], [XNode("c:autoUpdate", [(k: "val", v: "0")])])]
        return root
    }
}

// MARK: - Книга Excel внутри документа

struct XLBook {
    static let type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    private var order: [String], blobs: [String: Blob]

    init?(_ d: Data) {
        guard let z = try? Zip.read(d), z.blobs["xl/workbook.xml"]?.tree != nil else { return nil }
        order = z.order; blobs = z.blobs
    }
    var data: Data { Zip.write(order.compactMap { n in blobs[n].map { (n, $0) } }) }

    private func sheet(_ name: String) -> String? {
        guard let s = blobs["xl/workbook.xml"]?.tree?.first("sheets")?.all("sheet").first(where: { $0["name"] == name }), let id = s.rAttr("id"),
              let t = blobs["xl/_rels/workbook.xml.rels"]?.tree?.all("Relationship").first(where: { $0["Id"] == id })?["Target"] else { return nil }
        let p = Pack.resolve("xl/workbook.xml", t)
        return blobs[p] != nil ? p : nil
    }
    /// Есть ли в книге что-то, кроме данных диаграммы: другие листы, формулы, лишние ячейки
    func isRich(_ cells: Int) -> Bool {
        let l = order.filter { $0.hasPrefix("xl/worksheets/sheet") }
        if l.count > 1 { return true }
        var full = 0, f = false
        l.first.flatMap { blobs[$0]?.tree }?.first("sheetData")?.walk { if $0.local == "c", !$0.kids.isEmpty { full += 1 }; if $0.local == "f" { f = true } }
        return f || full > cells
    }

    enum Cell { case text(String), number(Double), empty }
    struct Place { let sheet: String, col: Int, row: Int, wide: Int, high: Int }
    static func place(_ f: String) -> Place? {
        let re = try! NSRegularExpression(pattern: "^(?:'((?:[^']|'')+)'|([^!'(),]+))!\\$?([A-Z]{1,3})\\$?(\\d+)(?::\\$?([A-Z]{1,3})\\$?(\\d+))?$")
        let ns = f as NSString
        guard let m = re.firstMatch(in: f, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func g(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        func col(_ s: String) -> Int { s.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1 }
        guard let a = g(3), let b = g(4).flatMap({ Int($0) }) else { return nil }
        let c = col(a), c2 = g(5).map { col($0) } ?? c, b2 = g(6).flatMap { Int($0) } ?? b
        guard c2 >= c, b2 >= b, c2 == c || b2 == b else { return nil }
        return Place(sheet: g(1)?.replacingOccurrences(of: "''", with: "'") ?? g(2) ?? "", col: c, row: b, wide: c2 - c + 1, high: b2 - b + 1)
    }

    /// Меняет ячейки на своих местах. false — книга устроена сложнее, и её надёжнее не трогать
    mutating func set(_ name: String, _ list: [(col: Int, row: Int, v: Cell)]) -> Bool {
        guard let part = sheet(name), let t = blobs[part]?.tree?.copy(), let sd = t.first("sheetData") else { return false }
        let pre = sd.name.contains(":") ? String(sd.name.prefix(while: { $0 != ":" })) + ":" : ""
        var dropped = false
        for x in list {
            let ref = ChartData.letter(x.col) + String(x.row)
            let row: XNode
            if let r = sd.all("row").first(where: { $0.int("r") == x.row }) { row = r } else {
                row = XNode(pre + "row", [(k: "r", v: String(x.row))])
                sd.kids.insert(row, at: sd.kids.firstIndex { ($0.int("r") ?? 0) > x.row } ?? sd.kids.count)
            }
            let c: XNode
            func order(_ s: String) -> Int { XLBook.place("s!" + s)?.col ?? 0 }
            if let o = row.all("c").first(where: { $0["r"] == ref }) { c = o } else {
                c = XNode(pre + "c", [(k: "r", v: ref)])
                row.kids.insert(c, at: row.kids.firstIndex { order($0["r"] ?? "") > x.col } ?? row.kids.count)
            }
            if let f = c.first("f") { if f["t"] != nil, f["t"] != "normal" { return false }; dropped = true }
            c.kids = []; c["t"] = nil
            switch x.v {
            case .empty: break
            case .number(let v): c.kids = [XNode(pre + "v", [], [.textNode(ChartData.number(v))])]
            case .text(let s):
                c["t"] = "inlineStr"
                c.kids = [XNode(pre + "is", [], [XNode(pre + "t", [(k: "xml:space", v: "preserve")], [.textNode(s)])])]
            }
        }
        // Заголовок столбца умной таблицы обязан совпадать с ячейкой
        for r in blobs[Pack.relsPart(part)]?.tree?.all("Relationship") ?? [] where (r["Type"] ?? "").hasSuffix("/table") {
            let p = Pack.resolve(part, r["Target"] ?? "")
            guard let tb = blobs[p]?.tree?.copy(), let a = XLBook.place("s!" + (tb["ref"] ?? "")) ?? XLBook.corner(tb["ref"]), tb["headerRowCount"] != "0" else { continue }
            let cols = tb.first("tableColumns")?.all("tableColumn") ?? []
            for x in list where x.row == a.row && x.col >= a.col && x.col - a.col < cols.count {
                let s: String
                switch x.v { case .text(let v): s = v; case .number(let v): s = ChartData.number(v); case .empty: s = "" }
                if s.isEmpty || cols.enumerated().contains(where: { $0.offset != x.col - a.col && $0.element["name"]?.lowercased() == s.lowercased() }) { return false }
                cols[x.col - a.col]["name"] = s
            }
            blobs[p] = Blob(tb.document())
        }
        blobs[part] = Blob(t.document())
        if dropped, blobs["xl/calcChain.xml"] != nil {
            blobs["xl/calcChain.xml"] = nil; order.removeAll { $0 == "xl/calcChain.xml" }
            if let c = blobs["[Content_Types].xml"]?.tree?.copy() { c.kids.removeAll { $0["PartName"] == "/xl/calcChain.xml" }; blobs["[Content_Types].xml"] = Blob(c.document()) }
            if let c = blobs["xl/_rels/workbook.xml.rels"]?.tree?.copy() { c.kids.removeAll { ($0["Type"] ?? "").hasSuffix("/calcChain") }; blobs["xl/_rels/workbook.xml.rels"] = Blob(c.document()) }
        }
        return true
    }
    private static func corner(_ ref: String?) -> Place? { ref?.components(separatedBy: ":").first.flatMap { place("s!" + $0) } }

    /// Новая книга с одним листом: подписи в первом столбце, ряды дальше
    static func make(_ d: ChartData) -> Data {
        func cell(_ ref: String, _ s: String) -> String { s.isEmpty ? "" : "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(Snip.esc(s))</t></is></c>" }
        var rows = "<row r=\"1\">" + d.names.enumerated().map { cell(ChartData.letter($0.offset + 1) + "1", $0.element) }.joined() + "</row>"
        for i in d.cats.indices {
            rows += "<row r=\"\(i + 2)\">" + cell("A\(i + 2)", d.cats[i])
            for (k, v) in d.vals.enumerated() { if let x = v[i] { rows += "<c r=\"\(ChartData.letter(k + 1))\(i + 2)\"\(d.percent ? " s=\"1\"" : "")><v>\(ChartData.number(x))</v></c>" } }
            rows += "</row>"
        }
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main", rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", pack = "http://schemas.openxmlformats.org/package/2006/", ss = "application/vnd.openxmlformats-officedocument.spreadsheetml."
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n"
        let parts: [(String, String)] = [
            ("[Content_Types].xml", "<Types xmlns=\"\(pack)content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(ss)sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"\(ss)worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"\(ss)styles+xml\"/></Types>"),
            ("_rels/.rels", "<Relationships xmlns=\"\(pack)relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", "<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"\(pack)relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"\(rel)/styles\" Target=\"styles.xml\"/></Relationships>"),
            ("xl/worksheets/sheet1.xml", "<worksheet xmlns=\"\(main)\"><cols><col min=\"1\" max=\"1\" width=\"18\" customWidth=\"1\"/></cols><sheetData>\(rows)</sheetData></worksheet>"),
            ("xl/styles.xml", "<styleSheet xmlns=\"\(main)\"><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"9\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/></cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>")
        ]
        return Zip.write(parts.map { ($0.0, Blob(Data((head + $0.1).utf8))) })
    }
}

// MARK: - Правка в файле

extension ChartData {
    /// То же дерево диаграммы с новыми данными. fresh — книга собрана заново, адреса ячеек обычные
    static func apply(_ was: XNode, _ old: ChartData, _ new: ChartData, rid: String, fresh: Bool) -> XNode {
        let numbers = old.cats != new.cats || old.names != new.names || old.vals != new.vals || old.src != new.src
        let sers = ChartData.series(was)
        if new.kind != old.kind {
            // Вид другой: диаграмма собирается заново, цвета рядов переходят
            let colors = new.src.map { i -> XNode? in
                guard let k = i, k < sers.count, let p = sers[k].first("spPr") else { return nil }
                return (p.first("solidFill") ?? p.at("ln/solidFill"))?.elements.first?.copy()
            }
            let t = new.space(rid, colors: colors)
            // Книга осталась прежней — остаются и адреса ячеек
            if !fresh {
                for (j, s) in ChartData.series(t).enumerated() {
                    guard let i = new.src[j], i < sers.count else { continue }
                    for k in ["tx", "cat", "val"] { if let a = s.first(k)?.descend("f"), let b = sers[i].first(k)?.descend("f") { a.kids = [.textNode(b.innerText)] } }
                }
            }
            return t
        }
        let t = was.copy(), list = ChartData.series(t)
        guard let chart = t.first("chart"), let area = chart.first("plotArea"), let last = list.last else { return t }
        if !rid.isEmpty, t.first("externalData") == nil { t.insert(XNode("c:externalData", [], [XNode("c:autoUpdate", [(k: "val", v: "0")])]), before: ["printSettings", "userShapes", "extLst"]) }
        if !rid.isEmpty, let x = t.first("externalData") { x.attrs = [(k: "r:id", v: rid)] }
        if numbers {
            var top = list.compactMap { $0.first("idx")?.int("val") }.max() ?? -1, now: [XNode] = []
            for s in new.src {
                if let i = s, i < list.count { now.append(list[i]); continue }
                // Новый ряд выглядит как последний, но своим цветом темы
                let c = last.copy()
                top += 1
                c.first("idx")?["val"] = String(top); c.first("order")?["val"] = String(top)
                c.kids.removeAll { ["dPt", "extLst", "trendline", "errBars"].contains($0.local) }
                for k in [c.first("spPr"), c.first("marker")] {
                    k?.walk { q in for (i, f) in q.kids.enumerated() where ["schemeClr", "srgbClr", "sysClr"].contains(f.local) && ["solidFill", "gs"].contains(q.local) { q.kids[i] = XNode("a:schemeClr", [(k: "val", v: "accent\(top % 6 + 1)")]) } }
                }
                if let p = area.elements.last(where: { $0.all("ser").contains { $0 === last } }), let at = p.kids.lastIndex(where: { $0.local == "ser" }) { p.kids.insert(c, at: at + 1) }
                now.append(c)
            }
            for p in area.elements where ChartData.plots.contains(p.local) { p.kids.removeAll { k in k.local == "ser" && !now.contains { $0 === k } } }
            let empty = area.elements.filter { ChartData.plots.contains($0.local) && $0.first("ser") == nil }
            if !empty.isEmpty, empty.count < area.elements.filter({ ChartData.plots.contains($0.local) }).count {
                area.kids.removeAll { k in empty.contains { $0 === k } }
                var used = Set<String>()
                for p in area.elements where ChartData.plots.contains(p.local) { for a in p.all("axId") { used.insert(a["val"] ?? "") } }
                area.kids.removeAll { $0.local.hasSuffix("Ax") && !used.contains($0.first("axId")?["val"] ?? "") }
            }
            let n = new.cats.count
            for (j, s) in now.enumerated() {
                let l = ChartData.letter(j + 1)
                func swap(_ k: String, _ node: XNode, _ before: [String]) { if let i = s.kids.firstIndex(where: { $0.local == k }) { s.kids[i] = node } else { s.insert(node, before: before) } }
                func ref(_ k: String, _ own: String) -> String { fresh ? own : (s.first(k)?.descend("f")?.innerText ?? own) }
                let i = new.src[j]
                if fresh || i.map({ old.names[$0] != new.names[j] }) ?? true { swap("tx", ChartData.names(new.names[j], ref("tx", "Sheet1!$\(l)$1")), ["spPr", "invertIfNegative", "marker", "dPt", "dLbls", "cat", "val"]) }
                if fresh || old.cats != new.cats { swap("cat", ChartData.cats(new.cats, ref("cat", "Sheet1!$A$2:$A$\(n + 1)")), ["val"]) }
                if fresh || i.map({ old.vals[$0] != new.vals[j] }) ?? true {
                    let f = new.percent == old.percent ? s.first("val")?.descend("formatCode")?.innerText ?? new.format : new.format
                    swap("val", ChartData.vals(new.vals[j], ref("val", "Sheet1!$\(l)$2:$\(l)$\(n + 1)"), f), ["shape", "smooth", "extLst"])
                }
                if fresh { s.remove("extLst") }
                // Цвета долек: лишние уходят, новым достаются цвета темы
                let pts = s.all("dPt")
                s.kids.removeAll { $0.local == "dPt" && ($0.first("idx")?.int("val") ?? 0) >= n }
                if pts.count >= old.cats.count, n > old.cats.count, let p = pts.last {
                    for k in old.cats.count..<n {
                        let c = p.copy()
                        c.first("idx")?["val"] = String(k); c.remove("extLst")
                        c.first("spPr")?.first("solidFill")?.kids = [XNode("a:schemeClr", [(k: "val", v: "accent\(k % 6 + 1)")])]
                        if let at = s.kids.lastIndex(where: { $0.local == "dPt" }) { s.kids.insert(c, at: at + 1) }
                    }
                }
            }
            // Ось дат с обычными подписями не работает
            if old.cats != new.cats || fresh {
                for a in area.elements where a.local == "dateAx" { a.name = "c:catAx"; a.kids.removeAll { ["baseTimeUnit", "majorUnit", "majorTimeUnit", "minorUnit", "minorTimeUnit"].contains($0.local) } }
            }
        }
        if new.title != old.title {
            chart.remove("title")
            if !new.title.isEmpty { chart.kids.insert(ChartData.titleNode(new.title), at: 0) }
            let a = chart.ensure("c:autoTitleDeleted", before: ["pivotFmts", "view3D", "floor", "sideWall", "backWall", "plotArea"])
            a["val"] = new.title.isEmpty ? "1" : "0"
        }
        if new.legend != old.legend {
            if new.legend.isEmpty { chart.remove("legend") } else if let l = chart.first("legend") { l.ensure("c:legendPos", before: ["legendEntry", "layout", "overlay", "spPr", "txPr", "extLst"])["val"] = new.legend; l.remove("layout") }
            else { chart.insert(ChartData.legendNode(new.legend), before: ["plotVisOnly", "dispBlanksAs", "extLst"]) }
        }
        if new.labels != old.labels || (numbers && new.labels) {
            for p in area.elements where ChartData.plots.contains(p.local) {
                if !new.labels { p.remove("dLbls") }
                for s in p.all("ser") {
                    if !new.labels { s.remove("dLbls") } else if s.first("dLbls") == nil { s.insert(ChartData.labelNode(new.kind.round), before: ["trendline", "errBars", "cat", "val", "smooth", "shape", "extLst"]) }
                }
            }
        }
        if new.grid != old.grid {
            for a in area.all("valAx") {
                a.remove("majorGridlines")
                if new.grid { a.insert(ChartData.gridNode(), before: ["minorGridlines", "title", "numFmt", "majorTickMark", "minorTickMark", "tickLblPos", "spPr", "txPr", "crossAx"]) }
            }
        }
        return t
    }
}

extension Pack {
    static let chartType = "application/vnd.openxmlformats-officedocument.drawingml.chart+xml"

    private func freshChart(_ t: XNode, _ dir: String = "word/charts/") -> String {
        let p = free(dir + "chart", "xml")
        put(p, t, type: Pack.chartType); loosen(p)
        return p
    }
    /// Новая диаграмма со своей книгой Excel
    func addChart(_ d: ChartData) -> String {
        let p = freshChart(XNode("c:chartSpace"))
        put(p, d.space(embed(XLBook.make(d), p)))
        return p
    }
    private func embed(_ b: Data, _ part: String) -> String { addRel(part, kind: "package", target: addPart(b, "word/embeddings/Microsoft_Excel_Sheet", "xlsx", XLBook.type)) }
    func chartBook(_ part: String) -> (part: String, book: XLBook)? {
        guard let r = rel(part, tree(part)?.first("externalData")?.rAttr("id")), !r.external, let d = try? blob(r.target)?.bytes(), let b = XLBook(d) else { return nil }
        return (part: r.target, book: b)
    }
    /// Нужно ли предупредить: книгу придётся собрать заново, а в ней есть что терять
    func chartLoses(_ part: String, _ old: ChartData, _ new: ChartData) -> Bool {
        guard let b = chartBook(part)?.book, b.isRich((old.names.count + 1) * (old.cats.count + 1)) else { return false }
        return patched(part, old, new) == nil
    }
    /// Та же книга с новыми числами; nil — таблица другой величины или ссылки сложнее обычных
    private func patched(_ part: String, _ old: ChartData, _ new: ChartData) -> (part: String, data: Data)? {
        guard old.cats.count == new.cats.count, new.src == old.names.indices.map({ Optional($0) }), var x = chartBook(part) else { return nil }
        let sers = ChartData.series(tree(part))
        var edits: [String: [(col: Int, row: Int, v: XLBook.Cell)]] = [:]
        func cell(_ v: Double?) -> XLBook.Cell { if let x = v { return .number(x) }; return .empty }
        func cell(_ s: String) -> XLBook.Cell { s.isEmpty ? .empty : .text(s) }
        func run(_ f: XNode?, _ list: [XLBook.Cell]) -> Bool {
            guard let p = (f?.descend("f")?.innerText).flatMap({ XLBook.place($0) }), p.wide * p.high == list.count else { return false }
            for (i, v) in list.enumerated() { edits[p.sheet, default: []].append((col: p.col + (p.high == 1 ? i : 0), row: p.row + (p.high == 1 ? 0 : i), v: v)) }
            return true
        }
        for (i, s) in sers.enumerated() {
            if old.vals[i] != new.vals[i], !run(s.first("val"), new.vals[i].map { cell($0) }) { return nil }
            if old.names[i] != new.names[i], !run(s.first("tx"), [.text(new.names[i])]) { return nil }
        }
        if old.cats != new.cats, !run(sers.first { $0.first("cat") != nil }?.first("cat"), new.cats.map { cell($0) }) { return nil }
        for (k, l) in edits { if !x.book.set(k, l) { return nil } }
        return (x.part, x.book.data)
    }

    /// Диаграмма с новыми данными — всегда новая часть. Прежняя остаётся в памяти: к ней вернёт отмена
    func newChart(_ part: String, _ old: ChartData, _ new: ChartData) -> String? {
        guard let was = tree(part) else { return nil }
        let numbers = old.cats != new.cats || old.names != new.names || old.vals != new.vals || old.src != new.src
        let kept = numbers ? patched(part, old, new) : nil
        let fresh = (numbers && kept == nil) || chartBook(part) == nil || ChartData.series(was).contains { $0.first("val")?.descend("f") == nil }
        let p = freshChart(was, Pack.dir(part))
        // Связи те же: оформление диаграммы Word хранит в соседних частях
        if let r = tree(Pack.relsPart(part)) { put(Pack.relsPart(p), r.copy()) }
        loosen(part)
        if let b = chartBook(part) { loosen(b.part) }
        var rid = was.first("externalData")?.rAttr("id") ?? ""
        if fresh { rid = embed(XLBook.make(new), p) } else if let k = kept { rid = embed(k.data, p) }
        put(p, ChartData.apply(was, old, new, rid: rid, fresh: fresh))
        return p
    }
    /// Диаграмма из другого документа вместе со своей книгой
    func takeChart(_ from: Pack, _ part: String) -> String? {
        guard let t = from.tree(part)?.copy() else { return nil }
        let p = freshChart(t)
        if let r = from.rel(part, t.first("externalData")?.rAttr("id")), !r.external, let d = try? from.blob(r.target)?.bytes() {
            let id = embed(d, p)
            t.first("externalData")?.attrs = [(k: "r:id", v: id)]
        } else { t.remove("externalData") }
        t.remove("userShapes")
        return p
    }
}
