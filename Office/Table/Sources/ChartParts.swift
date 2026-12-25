// Части диаграммы: заголовок, легенда, подписи, оси, доли. Каждую можно выделить, подвинуть, исправить, покрасить и удалить.
import AppKit
import SwiftUI

enum ChartPart: Equatable {
    case title, legend, entry(Int), labels(Int), label(Int, Int), plot, cats, cat(Int), values(Int), axisTitle(Int), series(Int), point(Int, Int)
    /// Первый щелчок выделяет целое, второй — отдельную часть
    var group: ChartPart {
        switch self {
        case .entry: return .legend
        case .label(let r, _): return .labels(r)
        case .cat: return .cats
        case .point(let r, _): return .series(r)
        default: return self
        }
    }
    var name: String {
        switch self {
        case .title: return "Заголовок"
        case .legend: return "Легенда"
        case .entry: return "Строка легенды"
        case .labels: return "Подписи значений"
        case .label: return "Подпись"
        case .plot: return "Область рисунка"
        case .cats, .cat: return "Подписи оси"
        case .values: return "Числа оси"
        case .axisTitle: return "Название оси"
        case .series: return "Ряд"
        case .point: return "Одна часть ряда"
        }
    }
    var texty: Bool { switch self { case .plot, .series, .point: return false; default: return true } }
    var movable: Bool { switch self { case .title, .legend, .entry, .label, .plot: return true; default: return false } }
    var sized: Bool { self == .legend || self == .plot }
    /// Под этим ключом хранится вид букв
    var key: String {
        switch group {
        case .title: return "title"
        case .legend: return "legend"
        case .labels(let r): return "labels\(r)"
        case .cats: return "cats"
        case .values(let i): return "values\(i)"
        case .axisTitle(let i): return "axis\(i)"
        default: return ""
        }
    }
}

/// Что и где нарисовано: по этому списку понимается, куда щёлкнули
final class ChartSpots {
    struct Spot { let part: ChartPart, r: CGRect, path: CGPath?, s: String }
    var list: [Spot] = [], W = 1.0, H = 1.0
    func add(_ p: ChartPart, _ r: CGRect, _ path: CGPath? = nil, _ s: String = "") { if list.count < 6000 { list.append(Spot(part: p, r: r, path: path, s: s)) } }
    func hit(_ p: CGPoint) -> ChartPart? {
        if let q = list.last(where: { $0.path == nil && $0.part != .plot && $0.part != .legend && $0.r.insetBy(dx: -2, dy: -2).contains(p) }) { return q.part }
        if let q = list.last(where: { $0.path?.contains(p) == true }) { return q.part }
        return list.last { $0.part == .legend && $0.r.contains(p) }?.part ?? list.last { $0.part == .plot && $0.r.contains(p) }?.part
    }
    func members(_ p: ChartPart) -> [Spot] { list.filter { $0.part == p || ($0.part.group == p && $0.part != p) } }
    func rect(_ p: ChartPart) -> CGRect? {
        if let q = list.last(where: { $0.part == p && $0.path == nil }) { return q.r }
        let l = members(p)
        return l.isEmpty ? nil : l.dropFirst().reduce(l[0].r) { $0.union($1.r) }
    }
}

struct TextLook { var size: Double? = nil, color: RGBA? = nil, bold = false }
/// Место, выбранное руками, в долях диаграммы
struct ChartPlace { var x = 0.0, y = 0.0, w: Double? = nil, h: Double? = nil, inner = false }

extension ChartArt {
    static func place(_ n: XNode?) -> ChartPlace? {
        guard let m = n?.at("layout/manualLayout"), let x = m.first("x")?.dbl("val"), let y = m.first("y")?.dbl("val") else { return nil }
        return ChartPlace(x: x, y: y, w: m.first("w")?.dbl("val"), h: m.first("h")?.dbl("val"), inner: m.first("layoutTarget")?["val"] == "inner")
    }
    static func textLook(_ n: XNode?, _ st: Styles) -> TextLook? {
        guard let n = n else { return nil }
        guard let q = n.descend("rPr") ?? n.descend("defRPr") else { return nil }
        let d = n.descend("defRPr")
        return TextLook(size: (q.dbl("sz") ?? d?.dbl("sz")).map { $0 / 100 * 4 / 3 }, color: DrawInk.color(q.first("solidFill") ?? d?.first("solidFill"), st), bold: (q.flag("b") ?? d?.flag("b")) == true)
    }
    /// Как написаны и где стоят части диаграммы
    mutating func readParts(_ t: XNode, _ st: Styles) {
        let c = t.first("chart"), area = c?.first("plotArea")
        looks["title"] = ChartArt.textLook(c?.first("title"), st)
        looks["legend"] = ChartArt.textLook(c?.at("legend/txPr"), st)
        titleAt = ChartArt.place(c?.first("title")); legendAt = ChartArt.place(c?.first("legend")); plotAt = ChartArt.place(area)
        if plotAt?.w == nil || plotAt?.h == nil { plotAt = nil }
        gone = Set((c?.first("legend")?.all("legendEntry") ?? []).filter { $0.first("delete")?.flag("val") != false }.compactMap { $0.first("idx")?.int("val") })
        for (k, side) in [("cats", AxisSide.base), ("values0", .value), ("values1", .second)] {
            let a = ChartSpec.axis(t, side)
            looks[k] = ChartArt.textLook(a?.first("txPr"), st); looks[k]?.size = nil
            looks["axis" + (k == "cats" ? "2" : (k == "values0" ? "0" : "1"))] = ChartArt.textLook(a?.first("title"), st)
        }
    }
    static func readLabels(_ l: XNode?, _ r: inout Row, _ st: Styles) -> TextLook? {
        for d in l?.all("dLbl") ?? [] {
            guard let i = d.first("idx")?.int("val") else { continue }
            if d.first("delete")?.flag("val") == true { r.mute.insert(i); continue }
            var s = ""
            d.at("tx/rich")?.walk { if $0.local == "t" { s += $0.innerText } }
            if !s.isEmpty { r.texts[i] = s }
            if let p = place(d) { r.moved[i] = CGPoint(x: p.x, y: p.y) }
        }
        var k = textLook(l?.first("txPr"), st)
        // Обычный серый не считается выбранным: на тёмной дольке подпись сама станет белой
        if k?.color?.hex == "595959" || k?.color?.hex == "404040" { k?.color = nil }
        return k
    }
    /// Подпись значения с её правками
    func caption(_ w: String, _ s: Row, _ i: Int, _ x: Double, _ y: Double, _ k: Double, _ z: Double, _ c: RGBA?, on g: CGContext) {
        if s.mute.contains(i) { return }
        let d = s.moved[i] ?? .zero, q = looks["labels\(s.id)"]?.size.map { min($0, spots.H / 5) } ?? z
        text(s.texts[i] ?? w, x + Double(d.x) * spots.W, y + Double(d.y) * spots.H, k, q, c, part: .label(s.id, i), on: g)
    }
}

extension XNode {
    /// Цвет, размер и жирность букв во всех описаниях внутри части
    func dressText(hex: String?, size: ((Double) -> Double)?, bold: Bool?) {
        walk { n in
            guard n.local == "defRPr" || n.local == "rPr" || n.local == "endParaRPr" else { return }
            if let f = size { n["sz"] = String(Int((f((n.dbl("sz") ?? 900) / 100) * 100).rounded())) }
            if let b = bold { n["b"] = b ? "1" : "0" }
            if let h = hex, n.local != "endParaRPr" {
                n.remove("solidFill"); n.remove("gradFill"); n.remove("noFill")
                n.insert(XNode("a:solidFill", [], [XNode("a:srgbClr", [(k: "val", v: h)])]), before: ["effectLst", "effectDag", "highlight", "uLnTx", "uLn", "uFillTx", "uFill", "latin", "ea", "cs", "sym", "hlinkClick", "hlinkMouseOver", "rtl", "extLst"])
            }
        }
    }
}

extension ChartSpec {
    private static let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
    static func sers(_ t: XNode) -> [(plot: XNode, ser: XNode)] { plotsOf(t).flatMap { p in p.all("ser").map { (plot: p, ser: $0) } } }
    static func layoutNode(_ p: ChartPlace, edge: Bool = true) -> XNode {
        var l: [XNode] = []
        if p.inner { l.append(val("layoutTarget", "inner")) }
        if edge { l += [val("xMode", "edge"), val("yMode", "edge")] }
        func n(_ v: Double) -> String { SheetWriter.num((v * 100_000).rounded() / 100_000) }
        l += [val("x", n(p.x)), val("y", n(p.y))]
        if let w = p.w, let h = p.h { l += [val("w", n(w)), val("h", n(h))] }
        return XNode("c:layout", [], [XNode("c:manualLayout", [], l)])
    }
    /// Описание подписей ряда. Общее для всех рядов сначала копируется этому ряду
    static func labelsOf(_ t: XNode, _ r: Int) -> XNode? {
        let l = sers(t)
        guard l.indices.contains(r) else { return nil }
        if let d = l[r].ser.first("dLbls") { return d }
        guard let d = l[r].plot.first("dLbls")?.copy() else { return nil }
        l[r].ser.insert(d, before: Array(serOrder.drop { $0 != "dLbls" }.dropFirst()))
        return d
    }
    /// Описание одной подписи
    static func labelOf(_ t: XNode, _ r: Int, _ i: Int) -> XNode? {
        guard let d = labelsOf(t, r) else { return nil }
        if let q = d.all("dLbl").first(where: { $0.first("idx")?.int("val") == i }) { return q }
        let own = ["numFmt", "spPr", "txPr", "dLblPos", "showLegendKey", "showVal", "showCatName", "showSerName", "showPercent", "showBubbleSize", "separator"]
        let q = XNode("c:dLbl", [], [val("idx", String(i))] + d.elements.filter { own.contains($0.local) }.map { $0.copy() })
        let at = d.kids.firstIndex { $0.local != "dLbl" || ($0.first("idx")?.int("val") ?? 0) > i } ?? d.kids.count
        d.kids.insert(q, at: at)
        return q
    }
    static func rich(_ s: String, like n: XNode?) -> XNode {
        let r = n?.descend("rPr") ?? n?.descend("defRPr"), run = XNode("a:rPr", (r?.attrs ?? []).filter { ["sz", "b", "i"].contains($0.k) } + [(k: "lang", v: "ru-RU")], r?.kids.map { $0.copy() } ?? [])
        return XNode("c:tx", [], [XNode("c:rich", [], [XNode("a:bodyPr"), XNode("a:lstStyle"), XNode("a:p", [], [XNode("a:r", [], [run, XNode("a:t", [], [.textNode(s)])])])])])
    }
    /// Доля или столбик своего цвета
    static func paintPoint(_ s: XNode, _ i: Int, _ hex: String) {
        let fill = XNode("a:solidFill", [], [XNode("a:srgbClr", [(k: "val", v: hex)])])
        if let d = s.all("dPt").first(where: { $0.first("idx")?.int("val") == i }) {
            let p = d.ensure("c:spPr", before: ["pictureOptions", "extLst"])
            for k in ["noFill", "solidFill", "gradFill", "blipFill", "pattFill"] { p.remove(k) }
            p.insert(fill, before: ["ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst"])
            return
        }
        let d = XNode("c:dPt", [], [val("idx", String(i)), val("bubble3D", "0"), XNode("c:spPr", [], [fill])]), rest = Array(serOrder.drop { $0 != "dPt" }.dropFirst())
        let at = s.kids.firstIndex { ($0.local == "dPt" && ($0.first("idx")?.int("val") ?? 0) > i) || rest.contains($0.local) } ?? s.kids.count
        s.kids.insert(d, at: at)
    }
    /// Узел, внутри которого описаны буквы части
    static func letters(_ t: XNode, _ p: ChartPart) -> [XNode] {
        func fresh() -> XNode { XNode.make("<c:txPr \(ns)><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"900\"/></a:pPr><a:endParaRPr lang=\"ru-RU\"/></a:p></c:txPr>") }
        switch p.group {
        case .title: return [t.at("chart/title")].compactMap { $0 }
        case .axisTitle(let i): return [axis(t, i == 2 ? .base : (i == 0 ? .value : .second))?.first("title")].compactMap { $0 }
        case .legend:
            guard let l = t.at("chart/legend") else { return [] }
            if ChartX.own(t) { if l.first("txPr") == nil { l.insert(XNode.make("<cx:txPr \(ChartX.ns)><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"900\"/></a:pPr><a:endParaRPr lang=\"ru-RU\"/></a:p></cx:txPr>"), before: ["extLst"]) }; return [l] }
            if l.first("txPr") == nil { l.insert(fresh(), before: ["extLst"]) }
            return [l]
        case .cats, .values:
            guard let a = axis(t, p.group == .cats ? .base : (p.group == .values(0) ? .value : .second)) else { return [] }
            if a.first("txPr") == nil { a.set(fresh(), "txPr", axisOrder) }
            return [a.first("txPr")].compactMap { $0 }
        case .labels(let r):
            if case .label(_, let i) = p { guard let d = labelOf(t, r, i) else { return [] }; if d.first("txPr") == nil { d.insert(fresh(), before: ["dLblPos", "showLegendKey", "showVal", "showCatName", "showSerName", "showPercent", "showBubbleSize", "separator", "extLst"]) }; return [d] }
            guard let d = labelsOf(t, r) else { return [] }
            if d.first("txPr") == nil { d.insert(fresh(), before: ["dLblPos", "showLegendKey", "showVal", "showCatName", "showSerName", "showPercent", "showBubbleSize", "separator", "showLeaderLines", "leaderLines", "extLst"]) }
            return [d]
        default: return []
        }
    }
}

extension Editor {
    private func axisSide(_ i: Int) -> AxisSide { i == 2 ? .base : (i == 0 ? .value : .second) }

    /// Ячейка, из которой взята подпись: i-е значение по адресу
    private func sourceCell(_ f: String?, _ i: Int) -> (sheet: Sheet, at: Pos)? {
        guard let t = f, let g = try? Formula.read(t, Pos(0, 0), loc: false) else { return nil }
        var n = 0
        for x in book.engine.sources(g, sheet, Pos(0, 0)) {
            let d = x.sheet.d, cols = (x.area.c0...x.area.c1).filter { d.col($0)?.hidden != true }
            // У подписей в несколько уровней правится самый мелкий
            guard let last = cols.last else { continue }
            let l = x.area.high > 1 ? [last] : cols
            for r in x.area.r0...x.area.r1 where !(r < d.rows.count && d.rows[r].hidden) { for c in l { if n == i { return (x.sheet, Pos(r, c)) }; n += 1; if n > 40_000 { return nil } } }
        }
        return nil
    }
    private func partCell(_ p: ChartPart) -> (sheet: Sheet, at: Pos)? {
        guard let x = chartSpec?.spec, !chartIsX else { return nil }
        switch p {
        case .cat(let i): return sourceCell(x.list.first?.cats, i)
        case .entry(let i): return x.kind.round ? sourceCell(x.list.first?.cats, i) : (x.list.indices.contains(i) ? sourceCell(x.list[i].name, 0) : nil)
        default: return nil
        }
    }
    /// Текст части для правки. nil — правится не текстом
    func partText(_ p: ChartPart, _ shown: String) -> String? {
        switch p {
        case .title: return chartSpec?.spec.title.isEmpty == false ? chartSpec?.spec.title : shown
        case .label, .axisTitle: return shown
        case .cat, .entry:
            guard let q = partCell(p) else { if case .entry(let i) = p, let x = chartSpec?.spec, !chartIsX, !x.kind.round, !x.kind.sheetlike, x.list.indices.contains(i) { return x.list[i].text.isEmpty ? shown : x.list[i].text }; return nil }
            if Book.isFold(q.sheet) { note = T("Одинаковые подписи сложены: исправьте название прямо в таблице"); return nil }
            if q.sheet.d.pivots.contains(where: { $0.area.has(q.at.r, q.at.c) }) { note = T("Подпись приходит из сводной: исправьте название в исходных данных"); return nil }
            if q.sheet.d.cell(q.at.r, q.at.c)?.f != nil { note = Tf("В ячейке %@ формула: подпись меняется вместе с ней", q.at.text); return nil }
            return shown
        default: return nil
        }
    }
    func setPartText(_ p: ChartPart, _ s0: String) {
        let s = s0.trimmingCharacters(in: .whitespacesAndNewlines)
        switch p {
        case .title: setChartTitle(s)
        case .axisTitle(let i):
            guard let t = art?.tree, let a = ChartSpec.axis(t, axisSide(i)) else { return }
            var l = ChartSpec.look(a); l.title = s; setAxis(axisSide(i), l)
        case .label(let r, let i):
            if s.isEmpty { dropPart(p); return }
            editChart("Подпись") { t in
                guard let d = ChartSpec.labelOf(t, r, i) else { return nil }
                d.remove("delete"); d.remove("tx")
                d.insert(ChartSpec.rich(s, like: d.first("txPr")), before: ["numFmt", "spPr", "txPr", "dLblPos", "showLegendKey", "showVal", "showCatName", "showSerName", "showPercent", "showBubbleSize", "separator", "extLst"])
                return t
            }
        case .cat, .entry:
            if let q = partCell(p) {
                do { try enter(s, q.sheet, q.at); note = Tf("Подпись берётся из ячейки %@: изменена она", (q.sheet === sheet ? "" : q.sheet.name + "!") + q.at.text) } catch { note = (error as? Wrong)?.text ?? error.localizedDescription; NSSound.beep() }
            } else if case .entry(let i) = p, let t = art?.tree {
                let l = ChartSpec.series(t, ChartFeed(book: book, sheet: sheet))
                if l.indices.contains(i) { var x = l[i]; x.name = s; setSeries(x, l) }
            }
        default: break
        }
    }
    func dropPart(_ p0: ChartPart? = nil) {
        guard let p = p0 ?? chartPart else { return }
        var left = true
        switch p {
        case .title: setChartTitle("")
        case .legend: setChartLegend("")
        case .entry(let i):
            if chartIsX { note = T("В этом виде легенда удаляется только целиком"); NSSound.beep(); return }
            editChart("Строка легенды") { t in
                guard let l = t.at("chart/legend") else { return nil }
                if let e = l.all("legendEntry").first(where: { $0.first("idx")?.int("val") == i }) { e.kids = [ChartSpec.val("idx", String(i)), ChartSpec.val("delete", "1")] } else {
                    let at = l.kids.firstIndex { $0.local != "legendPos" && ($0.local != "legendEntry" || ($0.first("idx")?.int("val") ?? 0) > i) } ?? l.kids.count
                    l.kids.insert(XNode("c:legendEntry", [], [ChartSpec.val("idx", String(i)), ChartSpec.val("delete", "1")]), at: at)
                }
                return t
            }
        case .labels(let r):
            editChart("Подписи значений") { t in guard let d = ChartSpec.labelsOf(t, r) else { return nil }; d.kids = [ChartSpec.val("delete", "1")]; return t }
        case .label(let r, let i):
            editChart("Подпись") { t in guard let d = ChartSpec.labelOf(t, r, i) else { return nil }; d.kids = [ChartSpec.val("idx", String(i)), ChartSpec.val("delete", "1")]; return t }
        case .cats, .cat, .values:
            var side = AxisSide.base
            if case .values(let i) = p { side = axisSide(i) }
            guard let t = art?.tree, let a = ChartSpec.axis(t, side) else { return }
            var l = ChartSpec.look(a); l.shown = false; setAxis(side, l)
            note = T("Ось спрятана целиком. Вернуть её можно справа, в настройках оси")
        case .axisTitle(let i):
            guard let t = art?.tree, let a = ChartSpec.axis(t, axisSide(i)) else { return }
            var l = ChartSpec.look(a); l.title = ""; setAxis(axisSide(i), l)
        case .series(let i):
            guard let t = art?.tree, ChartSpec.sers(t).count > 1 else { note = T("Это единственный ряд: удалите диаграмму целиком или выберите другие данные"); NSSound.beep(); return }
            if chartPivot != nil { note = T("Состав сводной диаграммы меняется на вкладке «Поля»"); NSSound.beep(); return }
            dropSeries(i)
        case .point, .plot: note = T("Эту часть удалить нельзя: её рисуют данные таблицы"); NSSound.beep(); left = false
        }
        if left { chartPart = nil }
    }
    /// Удалённые строки и подписи возвращаются, место и текст снова выбирает программа
    func resetPart(_ p: ChartPart) {
        editChart("Вернуть как было") { t in
            switch p.group {
            case .title: t.at("chart/title")?.remove("layout")
            case .legend: t.at("chart/legend")?.kids.removeAll { $0.local == "layout" || $0.local == "legendEntry" }
            case .plot: t.at("chart/plotArea")?.remove("layout")
            case .labels(let r):
                guard let d = ChartSpec.labelsOf(t, r) else { return nil }
                if case .label(_, let i) = p { d.kids.removeAll { $0.local == "dLbl" && $0.first("idx")?.int("val") == i } } else { d.remove("dLbl") }
            case .series(let r): let l = ChartSpec.sers(t); guard l.indices.contains(r), !ChartSpec.isRound(l[r].plot.local) else { return nil }; l[r].ser.remove("dPt")
            default: return nil
            }
            return t
        }
    }
    func movePart(_ p: ChartPart, _ q: ChartPlace, by d: CGPoint) {
        editChart("Место части") { t in
            switch p.group {
            case .title: let n = t.at("chart/title"); n?.remove("layout"); n?.insert(ChartSpec.layoutNode(ChartPlace(x: q.x, y: q.y)), before: ["overlay", "spPr", "txPr", "extLst"])
            case .legend: let n = t.at("chart/legend"); n?.remove("layout"); n?.insert(ChartSpec.layoutNode(q), before: ["overlay", "spPr", "txPr", "extLst"])
            case .plot:
                guard let n = t.at("chart/plotArea") else { return nil }
                var k = q; k.inner = ChartArt.place(n)?.inner ?? false
                n.remove("layout"); n.kids.insert(ChartSpec.layoutNode(k), at: 0)
            case .labels(let r):
                guard case .label(_, let i) = p, let n = ChartSpec.labelOf(t, r, i) else { return nil }
                let was = ChartArt.place(n)
                n.remove("layout"); n.remove("dLblPos")
                n.insert(ChartSpec.layoutNode(ChartPlace(x: (was?.x ?? 0) + Double(d.x), y: (was?.y ?? 0) + Double(d.y)), edge: false), before: ["tx", "numFmt", "spPr", "txPr", "showLegendKey", "showVal", "showCatName", "showSerName", "showPercent", "showBubbleSize", "separator", "extLst"])
            default: return nil
            }
            return t
        }
    }
    func colorPart(_ p: ChartPart, _ hex: String) {
        if p.texty { stylePart(p, hex: hex); return }
        editChart("Цвет") { t in
            let l = ChartSpec.sers(t)
            switch p {
            case .point(let r, let i): guard l.indices.contains(r) else { return nil }; ChartSpec.paintPoint(l[r].ser, i, hex)
            case .series(let r):
                guard l.indices.contains(r) else { return nil }
                if ChartSpec.isRound(l[r].plot.local) { return nil }
                var k = ChartSpec.series(t, ChartFeed(book: book, sheet: sheet))[r]
                k.color = hex; ChartSpec.dressed(l[r].ser, k)
            case .plot:
                guard let n = t.at("chart/plotArea") else { return nil }
                n.remove("spPr"); n.insert(XNode("c:spPr", [], [XNode("a:solidFill", [], [XNode("a:srgbClr", [(k: "val", v: hex)])])]), before: ["extLst"])
            default: return nil
            }
            return t
        }
    }
    func stylePart(_ p: ChartPart, hex: String? = nil, size: ((Double) -> Double)? = nil, bold: Bool? = nil) {
        editChart("Вид надписи") { t in
            let l = ChartSpec.letters(t, p)
            if l.isEmpty { return nil }
            for n in l { n.dressText(hex: hex, size: size, bold: bold) }
            // У осей размер букв общий
            if size != nil { switch p.group { case .cats, .values: for k in [ChartPart.cats, .values(0), .values(1)] where k != p.group { ChartSpec.letters(t, k).forEach { $0.dressText(hex: nil, size: size, bold: nil) } }; default: break } }
            return t
        }
    }
    /// Доли круга или части каскада и дерева: имя и нынешний цвет
    var chartTones: [(name: String, hex: String)] {
        guard let t = art?.tree, let x = chartSpec?.spec else { return [] }
        let a = ChartArt(t, ChartFeed(book: book, sheet: sheet))
        if x.kind.round { guard let q = a.plots.first?.list.first else { return [] }; return q.vals.indices.prefix(60).map { (name: $0 < q.cats.count && !q.cats[$0].isEmpty ? q.cats[$0] : String($0 + 1), hex: (q.points[$0] ?? q.color).hex) } }
        guard let q = a.extra else { return [] }
        switch q.kind {
        case .waterfall: return zip(["Рост", "Снижение", "Итог"], a.tones).map { (name: T($0), hex: $1.hex) }
        case .treemap, .sunburst: return a.branches.prefix(8).enumerated().map { (name: $1, hex: a.tones[$0].hex) }
        case .map: return a.tones.first.map { [(name: T("Наибольшее"), hex: $0.hex)] } ?? []
        default: return q.rows.map { (name: $0.name.isEmpty ? T("Ряд") : $0.name, hex: $0.color.hex) }
        }
    }
    func setTone(_ i: Int, _ hex: String) {
        guard let x = chartSpec?.spec else { return }
        if x.kind.round { colorPart(.point(0, i), hex); return }
        var l = chartTones.map { $0.hex }
        guard l.indices.contains(i) else { return }
        l[i] = hex
        colorsX { k in XNode("a:srgbClr", [(k: "val", v: k < l.count ? l[k] : book.themeColor("accent\(k % 6 + 1)").hex)]) }
    }
}

/// Цветной квадратик: щелчок открывает палитру со всеми цветами
struct Swatch: View {
    let e: Editor, hex: String, pick: (String) -> Void
    @State private var open = false
    init(e: Editor, hex: String, pick: @escaping (String) -> Void) { self.e = e; self.hex = hex; self.pick = pick }
    var body: some View {
        Button { open = true } label: {
            RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: (RGBA(hex: hex) ?? .black).ns)).frame(width: 34, height: 19).overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.25), lineWidth: 1))
        }.buttonStyle(.plain).help(T("Выбрать цвет"))
            .popover(isPresented: $open, arrowEdge: .leading) { Palette(e: e, none: nil) { c in if let q = c { pick(e.book.rgb(q).hex) } } }
    }
}

/// Группа ленты про выделенную часть диаграммы
struct ChartPartGroup: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    private var one: Bool { if case .series = e.chartPart { return e.chartSpec?.spec.kind.round == true }; return false }
    var body: some View {
        if let p = e.chartPart {
            Group2(title: T(p.name)) {
                VStack(alignment: .leading, spacing: 0) {
                    if !one { ColorButton(e: e, icon: p.texty ? "textformat" : "paintbrush.fill", help: T("Цвет"), text: T("Цвет"), key: p.texty ? "chart.ink" : "chart.fill", first: .theme("accent2", mod: 100, off: 0)) { c in if let q = c { e.colorPart(p, e.book.rgb(q).hex) } } }
                    if p.texty { HStack(spacing: 0) {
                        Small(icon: "textformat.size.larger", help: T("Крупнее"), tint: Tint.blue) { e.stylePart(p, size: { min(72, $0 + 1) }) }
                        Small(icon: "textformat.size.smaller", help: T("Мельче"), tint: Tint.blue) { e.stylePart(p, size: { max(5, $0 - 1) }) }
                        Small(icon: "bold", help: T("Полужирный"), tint: Tint.blue) { let on = e.grid?.partBold(p) ?? false; e.stylePart(p, bold: !on) }
                    } }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if p.texty { Small(icon: "pencil", help: T("Изменить текст"), text: T("Изменить"), tint: Tint.green) { e.grid?.writePart(p) } }
                    Small(icon: "arrow.uturn.backward", help: T("Вернуть удалённое, прежнее место и текст"), text: T("Сбросить"), tint: Tint.steel) { e.resetPart(p) }
                    if p.texty { Small(icon: "trash", help: T("Удалить эту часть"), text: T("Удалить"), tint: Tint.red) { e.dropPart() } }
                }
            }
        }
    }
}

/// Поле правки прямо на диаграмме
final class PartField: NSTextField, NSTextFieldDelegate {
    var done: ((String?) -> Void)?
    private var over = false
    override init(frame f: NSRect) {
        super.init(frame: f)
        delegate = self; bezelStyle = .roundedBezel; focusRingType = .default; usesSingleLineMode = true; cell?.isScrollable = true
    }
    required init?(coder c: NSCoder) { fatalError("init(coder:)") }
    private func end(_ t: String?) { if over { return }; over = true; let f = done; done = nil; f?(t) }
    func controlTextDidEndEditing(_ n: Notification) { end(stringValue) }
    func control(_ c: NSControl, textView v: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(NSResponder.cancelOperation(_:)) { end(nil); return true }
        return false
    }
}
