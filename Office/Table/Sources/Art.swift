// То, что лежит поверх ячеек: диаграммы и рисунки. Их место привязано к ячейкам, как в Excel.
import AppKit

/// Точка листа: ячейка и сдвиг внутри неё, в единицах файла (9525 на точку экрана)
struct Peg: Equatable { var r: Int, c: Int, dy: Int, dx: Int }

struct Art {
    enum Kind { case chart, picture, shape, ink, slicer, other }
    static var count = 0
    static let unit = 9525.0
    var id: Int
    var anchor: XNode                                  // разметка из файла: правка заменяет её копией
    let kind: Kind, part: String                       // часть с диаграммой или картинкой
    var slice: Slice? = nil                            // настройки среза
    var tree: XNode?                                   // сама диаграмма; правка заменяет её копией
    var from: Peg, to: Peg?, wide = 0, high = 0        // to — правый нижний угол; без него размер задан числами

    init(_ n: XNode, _ k: Kind, _ p: String, _ t: XNode?) {
        Art.count += 1
        id = Art.count; anchor = n; kind = k; part = p; tree = t
        func peg(_ x: XNode?) -> Peg? {
            guard let x = x else { return nil }
            func v(_ s: String) -> Int { Int((x.first(s)?.innerText ?? "").trimmingCharacters(in: .whitespaces)) ?? 0 }
            return Peg(r: min(maxRow - 1, max(0, v("row"))), c: min(maxCol - 1, max(0, v("col"))), dy: v("rowOff"), dx: v("colOff"))
        }
        from = peg(n.first("from")) ?? Peg(r: 0, c: 0, dy: 0, dx: 0)
        to = peg(n.first("to"))
        wide = n.first("ext")?.int("cx") ?? 0; high = n.first("ext")?.int("cy") ?? 0
        if from == Peg(r: 0, c: 0, dy: 0, dx: 0), let p = n.first("pos") { from.dx = p.int("x") ?? 0; from.dy = p.int("y") ?? 0 }
    }
    /// Та же разметка с нынешним местом
    func with(_ n: XNode) -> XNode { var a = self; a.anchor = n; return a.node }
    /// Повёрнутую набок фигуру Excel записывает на месте лежащей: ширина и высота меняются местами
    static func sideways(_ r: Double) -> Bool { let a = abs(r).truncatingRemainder(dividingBy: 180); return a >= 45 && a < 135 }
    var movable: Bool { anchor.local != "absoluteAnchor" }
    /// Разметка с нынешним местом
    var node: XNode {
        guard movable else { return anchor }
        let n = anchor.copy()
        func put(_ name: String, _ p: Peg) {
            guard let x = n.first(name) else { return }
            for (k, v) in [("col", p.c), ("colOff", p.dx), ("row", p.r), ("rowOff", p.dy)] { x.first(k)?.kids = [.textNode(String(v))] }
        }
        put("from", from)
        if let t = to { put("to", t) } else if let e = n.first("ext") { e["cx"] = String(wide); e["cy"] = String(high) }
        return n
    }
}

extension Book {
    func drawingPart(_ s: Sheet) -> String? { pack.rel(s.part, s.d.shell.first("drawing")?.rAttr("id"))?.target }
    func readArts(_ s: Sheet) {
        guard let p = drawingPart(s), let t = pack.tree(p) else { return }
        for n in t.elements where n.local.hasSuffix("Anchor") {
            if let c = n.descend("chart"), let r = pack.rel(p, c.rAttr("id")), r.kind == "chart" || r.kind == "chartEx", let x = pack.tree(r.target) { s.d.arts.append(Art(n, .chart, r.target, x)); continue }
            if let c = InkKit.content(n), let r = pack.rel(p, c.rAttr("id")), !r.external, InkKit.drawing(pack, r.target) != nil { s.d.arts.append(Art(n, .ink, r.target, nil)); continue }
            if n.first("pic") != nil, let r = pack.rel(p, n.first("pic")?.descend("blip")?.rAttr("embed")), !r.external { s.d.arts.append(Art(n, .picture, r.target, nil)); continue }
            if Figure.fits(n) { s.d.arts.append(Art(n, .shape, "", nil)); continue }
            s.d.arts.append(Art(n, .other, "", nil))
        }
        s.savedArts = s.d.artsRev
    }
    func saveArts(_ s: Sheet) {
        guard s.savedArts != s.d.artsRev, let p = drawingPart(s), let old = pack.tree(p) else { return }
        for i in s.d.arts.indices {
            // Лист сводной могли переименовать: связь записывается по нынешнему имени
            guard let q = pivotOf(s.d.arts[i].tree), let t = s.d.arts[i].tree, let n = t.at("pivotSource/name"), !n.innerText.hasSuffix("]" + q.sheet.name + "!" + q.pivot.name) else { continue }
            let c = t.copy(), was = n.innerText, end = was.lastIndex(of: "]").map { String(was[...$0]) } ?? "[Book.xlsx]"
            c.at("pivotSource/name")?.kids = [.textNode(end + q.sheet.name + "!" + q.pivot.name)]
            s.d.arts[i].tree = c
        }
        let t = old.copy(), rest = t.elements.filter { !$0.local.hasSuffix("Anchor") }
        t.kids = s.d.arts.map { $0.node } + rest
        pack.put(p, t)
        for a in s.d.arts { if let x = a.tree, x !== pack.tree(a.part) { pack.put(a.part, x) } }
        s.savedArts = s.d.artsRev
    }
    static let drawNS = "xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
    static let chartType = "application/vnd.openxmlformats-officedocument.drawingml.chart+xml"
    /// Часть с рисунками листа; если её не было — появляется. Вызывается внутри правки
    func drawingHome(_ s: Sheet) -> String {
        if let p = drawingPart(s) { return p }
        let home = pack.free("xl/drawings/drawing", "xml")
        pack.put(home, XNode.make("<xdr:wsDr \(Book.drawNS)/>"), type: "application/vnd.openxmlformats-officedocument.drawing+xml")
        pack.loosen(home)
        let n = s.d.shell.copy(), id = pack.addRel(s.part, kind: "drawing", target: home)
        n.remove("drawing")
        n.insert(XNode("drawing", [(k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "r:id", v: id)]), before: ["legacyDrawing", "legacyDrawingHF", "drawingHF", "picture", "oleObjects", "controls", "webPublishItems", "tableParts", "extLst"])
        s.d.shell = n
        return home
    }
    /// Новая диаграмма на листе. Вызывается внутри правки
    func addChart(_ s: Sheet, _ t: XNode, _ from: Peg, _ to: Peg) -> Art {
        let home = drawingHome(s)
        let part = pack.free("xl/charts/chart", "xml")
        pack.put(part, t, type: Book.chartType)
        pack.loosen(part)
        let id = pack.addRel(home, kind: "chart", target: part), n = 2 + s.d.arts.reduce(0) { max($0, $1.anchor.descend("cNvPr")?.int("id") ?? 0) }
        func peg(_ k: String, _ p: Peg) -> String { "<xdr:\(k)><xdr:col>\(p.c)</xdr:col><xdr:colOff>\(p.dx)</xdr:colOff><xdr:row>\(p.r)</xdr:row><xdr:rowOff>\(p.dy)</xdr:rowOff></xdr:\(k)>" }
        let x = XNode.make("<xdr:twoCellAnchor \(Book.drawNS)>" + peg("from", from) + peg("to", to)
            + "<xdr:graphicFrame macro=\"\"><xdr:nvGraphicFramePr><xdr:cNvPr id=\"\(n)\" name=\"Chart \(n - 1)\"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr><xdr:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/></xdr:xfrm><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" r:id=\"\(id)\"/></a:graphicData></a:graphic></xdr:graphicFrame><xdr:clientData/></xdr:twoCellAnchor>")
        return Art(x, .chart, part, t)
    }
}

extension SheetData {
    mutating func touchArts() { touch(); artsRev = rev }
    /// Рисунки едут вместе со строками и столбцами. Диаграмма над удалёнными ячейками сжимается, но не пропадает
    mutating func slideArts(_ k: Slide) {
        guard !arts.isEmpty else { return }
        func moved(_ p: Peg) -> Peg {
            var q = p
            let i = k.rows ? p.r : p.c
            if let j = k.one(i) { if k.rows { q.r = j } else { q.c = j } } else if k.n < 0 { if k.rows { q.r = k.at; q.dy = 0 } else { q.c = k.at; q.dx = 0 } }
            return q
        }
        for i in arts.indices where arts[i].movable {
            arts[i].from = moved(arts[i].from)
            if let t = arts[i].to { arts[i].to = moved(t) }
        }
    }
}

extension Editor {
    /// Формулы диаграмм всей книги. nil — формула остаётся прежней
    func chartFormulas(_ f: (Formula) -> Formula?) {
        for s in book.sheets {
            var hit = false
            for i in s.d.pivots.indices {
                guard s.d.pivots[i].source.contains("!"), let g = try? Formula.read(s.d.pivots[i].source, Pos(0, 0), loc: false), let q = f(g) else { continue }
                let w = q.text(Pos(0, 0), .file)
                if w != s.d.pivots[i].source { s.d.pivots[i].source = w; s.d.pivots[i].touch(); s.d.touch() }
            }
            if !Sparks.groups(s.d.shell).isEmpty {
                let n = s.d.shell.copy()
                var need = false
                for g in Sparks.groups(n) { g.walk { x in
                    guard x.local == "f", let q = try? Formula.read(x.innerText, Pos(0, 0), loc: false), let w = f(q)?.text(Pos(0, 0), .file), w != x.innerText else { return }
                    x.kids = [.textNode(w)]; need = true
                } }
                if need { s.d.shell = n; s.d.touch() }
            }
            for i in s.d.arts.indices {
                guard let t = s.d.arts[i].tree else { continue }
                var need = false
                let n = t.copy()
                n.walk { x in
                    guard x.local == "f", let g = try? Formula.read(x.innerText, Pos(0, 0), loc: false), let q = f(g) else { return }
                    let w = q.text(Pos(0, 0), .file)
                    if w != x.innerText { x.kids = [.textNode(w)]; need = true }
                }
                if need { s.d.arts[i].tree = n; hit = true }
            }
            if hit { s.d.touchArts() }
        }
    }
    var art: Art? { artID.flatMap { i in sheet.d.arts.first { $0.id == i } } }
    func pickArt(_ i: Int?) {
        guard artID != i else { return }
        artID = i; chartPart = nil
        // Вкладка диаграммы появляется вместе с выделением и уходит с ним
        let own: String? = art.flatMap { $0.kind == .chart ? "chart" : ($0.kind == .shape || $0.kind == .picture ? "object" : nil) }
        if let t = own { if tab != t { if tab != "chart", tab != "object" { tabBefore = tab }; tab = t } } else {
            if tab == "chart" || tab == "object" { tab = tabBefore }
            if art?.kind == .ink, tab != "draw" { tab = "draw" }
        }
        grid?.needsDisplay = true
    }
    func placeArt(_ i: Int, _ from: Peg, _ to: Peg?, _ wide: Int, _ high: Int) {
        let s = sheet
        guard let k = s.d.arts.firstIndex(where: { $0.id == i }) else { return }
        edit("Переместить") {
            s.d.arts[k].from = from
            if s.d.arts[k].to != nil { s.d.arts[k].to = to } else { s.d.arts[k].wide = wide; s.d.arts[k].high = high }
            s.d.touchArts()
        }
    }
    func dropArt() {
        guard let i = artID else { return }
        let s = sheet
        if let x = art?.slice, x.table == nil {
            // Поле, которого на листе нет, отбирал только этот срез: без него отбор снимается
            pickArt(nil)
            together("Удалить") {
                edit("Удалить") { s.d.arts.removeAll { $0.id == i }; s.d.touchArts() }
                for q in book.slicePivots(x) where q.pivot.quiet.contains(where: { $0.name == x.field }) { slicePivot(q.sheet, q.pivot) { p in p.quiet.removeAll { $0.name == x.field } } }
            }
            refresh()
            return
        }
        pickArt(nil)
        edit("Удалить") { s.d.arts.removeAll { $0.id == i }; s.d.touchArts(); book.sweepFolds() }
    }
    func stackArt(front: Bool) {
        let s = sheet
        guard let k = s.d.arts.firstIndex(where: { $0.id == artID }) else { return }
        edit("Порядок") { let a = s.d.arts.remove(at: k); if front { s.d.arts.append(a) } else { s.d.arts.insert(a, at: 0) }; s.d.touchArts() }
    }
}
