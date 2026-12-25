// Настройка осей, рядов и вида диаграммы прямо в её разметке.
import AppKit

enum AxisSide { case value, second, base }

/// Что можно настроить у оси
struct AxisLook: Equatable {
    var shown = true, title = "", low: Double? = nil, high: Double? = nil, step: Double? = nil, unit = "", code = "", grid = false, reversed = false, numeric = true
    static let units: [(id: String, title: String, short: String, k: Double)] = [("", "Как есть", "", 1), ("thousands", "Тысячи", "тыс.", 1e3), ("millions", "Миллионы", "млн", 1e6), ("billions", "Миллиарды", "млрд", 1e9)]
    static let codes: [(id: String, title: String)] = [("", "Как в ячейках"), ("#,##0", "1 234"), ("#,##0.0", "1 234,5"), ("#,##0.00", "1 234,56"), ("0%", "12%"), ("0.0%", "12,3%"), ("#,##0\\ \"₽\"", "1 234 ₽")]
}
struct SeriesLook: Identifiable, Equatable { let id: Int; var name: String, color: String, plot: String, second: Bool, smooth: Bool, dots: Bool, line: Double }

extension ChartSpec {
    static let axisOrder = ["axId", "scaling", "delete", "axPos", "majorGridlines", "minorGridlines", "title", "numFmt", "majorTickMark", "minorTickMark", "tickLblPos", "spPr", "txPr", "crossAx", "crosses", "crossesAt", "crossBetween", "auto", "lblAlgn", "lblOffset", "tickLblSkip", "tickMarkSkip", "noMultiLvlLbl", "majorUnit", "minorUnit", "dispUnits", "extLst"]
    static func val(_ n: String, _ v: String) -> XNode { XNode("c:" + n, [(k: "val", v: v)]) }

    static func axis(_ t: XNode, _ side: AxisSide) -> XNode? {
        guard let a = t.at("chart/plotArea") else { return nil }
        let axes = a.elements.filter { $0.local.hasSuffix("Ax") }, plots = plotsOf(t)
        func ids(_ p: XNode) -> [String] { p.all("axId").compactMap { $0["val"] } }
        func own(_ p: XNode?) -> XNode? { guard let p = p else { return nil }; return axes.last { $0.local == "valAx" && ids(p).contains($0.first("axId")?["val"] ?? "") } }
        let main = own(plots.first)
        switch side {
        case .value: return main
        case .second: return plots.dropFirst().compactMap { own($0) }.first { $0 !== main }
        case .base:
            if plots.first?.local == "scatterChart" || plots.first?.local == "bubbleChart" { return axes.first { $0 !== main && $0.local == "valAx" } }
            return axes.first { $0.local == "catAx" || $0.local == "dateAx" }
        }
    }
    static func look(_ a: XNode) -> AxisLook {
        var l = AxisLook()
        l.shown = a.first("delete")?.flag("val") != true
        a.first("title")?.first("tx")?.walk { if $0.local == "t" { l.title += $0.innerText } }
        l.low = a.at("scaling/min")?.dbl("val"); l.high = a.at("scaling/max")?.dbl("val"); l.step = a.first("majorUnit")?.dbl("val")
        l.unit = a.at("dispUnits/builtInUnit")?["val"] ?? ""
        if let f = a.first("numFmt"), f.flag("sourceLinked") == false, f["formatCode"] != "General" { l.code = f["formatCode"] ?? "" }
        l.grid = a.first("majorGridlines") != nil; l.reversed = a.at("scaling/orientation")?["val"] == "maxMin"; l.numeric = a.local == "valAx"
        return l
    }
    static func apply(_ l: AxisLook, _ a: XNode) {
        let was = look(a)
        if l.shown != was.shown { a.set(val("delete", l.shown ? "0" : "1"), "delete", axisOrder) }
        if l.title != was.title {
            let turned = ["l", "r"].contains(a.first("axPos")?["val"] ?? "b"), n = l.title.isEmpty ? nil : titleNode(l.title)
            n?.walk { if $0["sz"] != nil { $0["sz"] = "1000" } }
            if turned, let b = n?.descend("bodyPr") { b["rot"] = "-5400000"; b["vert"] = "horz" }
            a.set(n, "title", axisOrder)
        }
        let s = a.first("scaling")?.copy() ?? XNode("c:scaling"), order = ["logBase", "orientation", "max", "min"]
        s.set(l.high.map { val("max", SheetWriter.num($0)) }, "max", order); s.set(l.low.map { val("min", SheetWriter.num($0)) }, "min", order)
        s.set(val("orientation", l.reversed ? "maxMin" : "minMax"), "orientation", order)
        a.set(s, "scaling", axisOrder)
        if l.numeric { a.set(l.step.map { val("majorUnit", SheetWriter.num($0)) }, "majorUnit", axisOrder) }
        if l.unit != was.unit { a.set(l.unit.isEmpty ? nil : XNode("c:dispUnits", [], [val("builtInUnit", l.unit), XNode("c:dispUnitsLbl")]), "dispUnits", axisOrder) }
        if l.code != was.code { a.set(XNode("c:numFmt", [(k: "formatCode", v: l.code.isEmpty ? "General" : l.code), (k: "sourceLinked", v: l.code.isEmpty ? "1" : "0")]), "numFmt", axisOrder) }
        if l.grid != was.grid { a.set(l.grid ? gridNode() : nil, "majorGridlines", axisOrder) }
    }
    /// Настройки осей переезжают в диаграмму другого вида
    static func kept(_ old: XNode, _ new: XNode) -> XNode {
        for side in [AxisSide.value, .base] {
            guard let a = axis(old, side), let b = axis(new, side), a.local == b.local else { continue }
            var l = look(a)
            let n = look(b)
            // Сторона, куда растут полосы, у каждого вида своя
            if side == .base { l.reversed = n.reversed }
            if n.code == "0%" || look(a).code == "0%" { l.code = n.code; l.low = nil; l.high = nil; l.step = nil }
            apply(l, b)
        }
        if let z = size(old) { resize(new, z) }
        if let d = old.at("chart/view3D/depthPercent")?["val"], new.at("chart/view3D") != nil { deepen(new, d) }
        // Место заголовка, легенды и цвета долей переезжают в новый вид
        if let a = old.at("chart/title/layout"), let b = new.at("chart/title") { b.remove("layout"); b.insert(a.copy(), before: ["overlay", "spPr", "txPr", "extLst"]) }
        if let a = old.at("chart/legend"), let b = new.at("chart/legend") {
            b.kids = a.copy().kids
            // Строки легенды у круга — доли, у остальных — ряды: спрятанное не переносится
            if isRound(plotsOf(old).first?.local ?? "") != isRound(plotsOf(new).first?.local ?? "") { b.remove("legendEntry") }
        }
        if let a = plotsOf(old).first, let b = plotsOf(new).first, isRound(a.local), isRound(b.local), let s = a.first("ser"), let q = b.first("ser") {
            let d = s.all("dPt")
            for p in q.all("dPt") { if let i = p.first("idx")?.int("val"), let w = d.first(where: { $0.first("idx")?.int("val") == i }) { p.kids = w.copy().kids } }
            if let l = s.first("dLbls") { q.set(l.copy(), "dLbls", serOrder) }
        }
        if let l = old.first("pivotSource") { Book.linked(new, l.copy()) }
        for k in ["spPr"] { if let p = old.first(k) { new.set(p.copy(), k, ["date1904", "lang", "roundedCorners", "AlternateContent", "style", "clrMapOvr", "pivotFmts", "protection", "chart", "spPr", "txPr", "externalData", "printSettings", "userShapes", "extLst"]) } }
        return new
    }
    static func deepen(_ t: XNode, _ v: String) {
        guard let c = t.first("chart") else { return }
        c.ensure("c:view3D", before: ["floor", "sideWall", "backWall", "plotArea"]).ensure("c:depthPercent", before: ["rAngAx", "perspective", "extLst"])["val"] = v
    }
    /// Размер букв у осей, легенды и подписей, в пунктах
    static func size(_ t: XNode) -> Double? {
        let a = t.at("chart/plotArea")?.elements.first { $0.local.hasSuffix("Ax") && $0.first("txPr") != nil } ?? t.at("chart/legend")
        return (a?.first("txPr")?.descend("defRPr")?.dbl("sz") ?? t.first("txPr")?.descend("defRPr")?.dbl("sz")).map { $0 / 100 }
    }
    static func resize(_ t: XNode, _ z: Double) {
        let v = String(Int((z * 100).rounded()))
        func fix(_ n: XNode?) { n?.first("txPr")?.walk { if $0.local == "defRPr" { $0["sz"] = v } } }
        if ChartX.own(t), t.first("txPr") == nil { t.insert(XNode.make("<cx:txPr \(ChartX.ns)><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"900\"/></a:pPr><a:endParaRPr lang=\"ru-RU\"/></a:p></cx:txPr>"), before: ["clrMapOvr", "fmtOvrs", "printSettings", "extLst"]) }
        fix(t); fix(t.at("chart/legend"))
        for x in t.at("chart/plotArea")?.elements ?? [] { fix(x); fix(x.first("dLbls")); for s in x.all("ser") { fix(s.first("dLbls")) } }
    }

    // MARK: Ряды

    static func series(_ t: XNode, _ feed: ChartFeed) -> [SeriesLook] {
        let main = plotsOf(t).first?.all("axId").compactMap { $0["val"] } ?? []
        var l: [SeriesLook] = []
        for p in plotsOf(t) { for s in p.all("ser") {
            let sp = s.first("spPr"), st = feed.book.styles, line = p.local == "lineChart" || p.local == "scatterChart" || (p.local == "radarChart" && p.first("radarStyle")?["val"] != "filled")
            var c = line ? DrawInk.fill(sp?.first("ln"), st) ?? DrawInk.fill(sp, st) : DrawInk.fill(sp, st)
            if c == nil || c!.a == 0 { c = DrawInk.fill(s.first("marker")?.first("spPr"), st) ?? st.theme("accent\(l.count % 6 + 1)") }
            let shape = s.at("marker/symbol")?["val"]
            l.append(SeriesLook(id: l.count, name: feed.name(s), color: c!.hex, plot: p.local.replacingOccurrences(of: "3D", with: ""), second: p.all("axId").first.map { !main.contains($0["val"] ?? "") } ?? false,
                                smooth: s.first("smooth")?.flag("val") == true, dots: shape != "none" && (shape != nil || p.local == "scatterChart" || p.first("marker")?.flag("val") == true), line: (sp?.first("ln")?.dbl("w") ?? 28575) / 12700))
        } }
        return l
    }
    static func dressed(_ s: XNode, _ l: SeriesLook) {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"", fill = "<a:solidFill><a:srgbClr val=\"\(l.color)\"/></a:solidFill>", w = Int(l.line * 12700)
        switch l.plot {
        case "lineChart":
            s.set(XNode.make("<c:spPr \(ns)><a:ln w=\"\(w)\" cap=\"rnd\">\(fill)<a:round/></a:ln></c:spPr>"), "spPr", serOrder)
            s.set(XNode.make(l.dots ? "<c:marker \(ns)><c:symbol val=\"circle\"/><c:size val=\"6\"/><c:spPr>\(fill)<a:ln w=\"9525\">\(fill)</a:ln></c:spPr></c:marker>" : "<c:marker \(ns)><c:symbol val=\"none\"/></c:marker>"), "marker", serOrder)
            s.set(val("smooth", l.smooth ? "1" : "0"), "smooth", serOrder)
        case "scatterChart":
            s.set(XNode.make("<c:marker \(ns)><c:symbol val=\"circle\"/><c:size val=\"6\"/><c:spPr>\(fill)<a:ln w=\"9525\">\(fill)</a:ln></c:spPr></c:marker>"), "marker", serOrder)
        default:
            s.set(XNode.make("<c:spPr \(ns)>\(fill)</c:spPr>"), "spPr", serOrder); s.remove("dPt")
        }
    }
    /// Ряды расходятся по видам и осям заново: столбцы, поверх них линия, справа вторая шкала
    static func regroup(_ t: XNode, _ looks: [SeriesLook]) {
        guard let area = t.at("chart/plotArea") else { return }
        let plots = plotsOf(t), sers = plots.flatMap { p in p.all("ser").map { (p, $0) } }
        guard let first = plots.first, sers.count == looks.count, !looks.isEmpty else { return }
        let main = first.all("axId").compactMap { $0["val"] }
        guard main.count == 2 else { return }
        let otherIDs = plots.compactMap { p -> [String]? in let i = p.all("axId").compactMap { $0["val"] }; return i.count == 2 && i != main ? i : nil }.first ?? ["333333333", "444444444"]
        let rank = ["areaChart", "barChart", "lineChart"]
        var out: [(key: String, second: Bool, node: XNode)] = []
        // На основной шкале кто-то должен остаться
        let none = looks.allSatisfy { $0.second }
        for (i, l) in looks.enumerated() {
            let second = l.second && !none, s = sers[i].1.copy(), was = sers[i].0
            if was.local != l.plot {
                for k in ["invertIfNegative", "pictureOptions", "shape", "marker", "smooth", "dPt"] { s.remove(k) }
                dressed(s, l)
            }
            let k: XNode
            if let q = out.first(where: { $0.key == l.plot && $0.second == second }) { k = q.node } else {
                if let old = plots.first(where: { $0.local == l.plot }) { k = old.copy(); k.remove("ser"); k.remove("axId") } else {
                    k = XNode("c:" + l.plot)
                    if l.plot == "barChart" { k.kids.append(val("barDir", "col")) }
                    k.kids.append(val("grouping", l.plot == "barChart" ? "clustered" : "standard")); k.kids.append(val("varyColors", "0"))
                    if l.plot == "barChart" { k.kids.append(val("gapWidth", "100")) }
                    if l.plot == "lineChart" { k.kids.append(val("marker", "1")) }
                }
                for v in second ? otherIDs : main { k.insert(val("axId", v), before: ["extLst"]) }
                out.append((key: l.plot, second: second, node: k))
            }
            k.insert(s, before: ["dLbls", "gapWidth", "overlap", "serLines", "dropLines", "hiLowLines", "upDownBars", "marker", "smooth", "axId", "extLst"])
        }
        out.sort { a, b in a.second == b.second ? (rank.firstIndex(of: a.key) ?? 9) < (rank.firstIndex(of: b.key) ?? 9) : !a.second }
        var axes = area.elements.filter { $0.local.hasSuffix("Ax") }
        let two = out.contains { $0.second }
        axes.removeAll { !two && otherIDs.contains($0.first("axId")?["val"] ?? "") }
        if two, !axes.contains(where: { otherIDs.contains($0.first("axId")?["val"] ?? "") }), let v = axis(t, .value)?.copy(), let c = axis(t, .base)?.copy() {
            // Вторая шкала справа, её ось подписей спрятана: она совпадает с первой
            c.first("axId")?["val"] = otherIDs[0]; c.first("crossAx")?["val"] = otherIDs[1]
            c.set(val("delete", "1"), "delete", axisOrder); c.remove("title"); c.remove("majorGridlines")
            v.first("axId")?["val"] = otherIDs[1]; v.first("crossAx")?["val"] = otherIDs[0]
            for k in ["title", "majorGridlines", "majorUnit", "dispUnits", "crossesAt"] { v.remove(k) }
            v.set(val("axPos", "r"), "axPos", axisOrder); v.set(val("crosses", "max"), "crosses", axisOrder)
            v.set(XNode("c:scaling", [], [val("orientation", "minMax")]), "scaling", axisOrder); v.set(val("delete", "0"), "delete", axisOrder)
            axes += [v, c]
        }
        area.kids = area.elements.filter { $0.local == "layout" } + out.map { $0.node } + axes + area.elements.filter { $0.local != "layout" && !$0.local.hasSuffix("Chart") && !$0.local.hasSuffix("Ax") }
        var n = 0
        for p in plotsOf(t) { for s in p.all("ser") { s.first("idx")?["val"] = String(n); s.first("order")?["val"] = String(n); n += 1 } }
    }
}

extension Editor {
    func setAxis(_ side: AxisSide, _ l: AxisLook) {
        editChart("Настройка оси") { t in guard let a = ChartSpec.axis(t, side), ChartSpec.look(a) != l else { return nil }; ChartSpec.apply(l, a); return t }
    }
    func setSeries(_ l: SeriesLook, _ all: [SeriesLook]) {
        editChart("Ряд диаграммы") { t in
            guard all.indices.contains(l.id) else { return nil }
            let old = all[l.id], s = ChartSpec.plotsOf(t).flatMap { $0.all("ser") }[l.id]
            if l.name != old.name { s.set(l.name.isEmpty ? nil : XNode("c:tx", [], [XNode("c:v", [], [.textNode(l.name)])]), "tx", ChartSpec.serOrder) }
            if l.plot != old.plot || l.second != old.second { var q = all; q[l.id] = l; ChartSpec.regroup(t, q) } else if l.color != old.color || l.smooth != old.smooth || l.dots != old.dots || l.line != old.line { ChartSpec.dressed(s, l) }
            return t
        }
    }
    func dropSeries(_ i: Int) {
        if let q = chartFold { if q.fold.cols.count > 1 { setChartSource(q.fold.home, [q.fold.cats] + q.fold.cols.enumerated().filter { $0.offset != i }.map { $0.element.area }, across: false, group: true) }; return }
        editChart("Убрать ряд") { t in
            let l = ChartSpec.plotsOf(t).flatMap { $0.all("ser") }
            guard l.count > 1, l.indices.contains(i) else { return nil }
            for p in ChartSpec.plotsOf(t) { p.kids.removeAll { $0 === l[i] } }
            t.at("chart/plotArea")?.kids.removeAll { $0.local.hasSuffix("Chart") && $0.first("ser") == nil }
            return t
        }
    }
    func setChartSize(_ z: Double) { editChart("Размер букв") { t in ChartSpec.resize(t, z); return t } }
    func setChartDepth(_ v: Double) { editChart("Толщина диаграммы") { t in ChartSpec.deepen(t, String(Int(max(20, min(500, v)).rounded()))); return t } }
    func setChartGap(_ v: Double) { editChart("Ширина столбцов") { t in for p in ChartSpec.plotsOf(t) where p.local.hasPrefix("bar") { p.set(ChartSpec.val("gapWidth", String(Int(v.rounded()))), "gapWidth", ["barDir", "grouping", "varyColors", "ser", "dLbls", "gapWidth", "overlap", "serLines", "axId", "extLst"]) }; return t } }
    /// Фон и рамка всей диаграммы. nil — прозрачно
    func setChartBack(_ fill: String?, rim: Bool) {
        editChart("Фон диаграммы") { t in
            let f = fill.map { "<a:solidFill><a:srgbClr val=\"\($0)\"/></a:solidFill>" } ?? "<a:noFill/>", l = rim ? "<a:ln w=\"9525\"><a:solidFill><a:srgbClr val=\"D9D9D9\"/></a:solidFill></a:ln>" : "<a:ln><a:noFill/></a:ln>"
            if ChartX.own(t) { t.set(XNode.make("<cx:spPr \(ChartX.ns)>\(f)\(l)</cx:spPr>"), "spPr", ["chartData", "chart", "spPr", "txPr", "clrMapOvr", "fmtOvrs", "printSettings", "extLst"]); return t }
            t.set(XNode.make("<c:spPr xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">\(f)\(l)</c:spPr>"), "spPr", ["date1904", "lang", "roundedCorners", "AlternateContent", "style", "clrMapOvr", "protection", "chart", "spPr", "txPr", "externalData", "printSettings", "userShapes", "extLst"])
            return t
        }
    }
}
