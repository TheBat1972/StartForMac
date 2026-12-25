// Печать и PDF. Настройки страницы хранятся в самом листе, поэтому Excel печатает так же.
import AppKit
import SwiftUI
import PDFKit

struct PageLook {
    var land = false, paper = 9, scale = 100, fit = true, tall = 0          // fit — уместить по ширине; tall — сколько страниц в высоту, 0 — сколько нужно
    var left = 0.7, right = 0.7, top = 0.75, bottom = 0.75, grid = false, heads = false, center = false, header = "", footer = "", area: Area? = nil, rows: ClosedRange<Int>? = nil
    static let order = ["printOptions", "pageMargins", "pageSetup", "headerFooter", "rowBreaks", "colBreaks", "customProperties", "cellWatches", "ignoredErrors", "smartTags", "drawing", "legacyDrawing", "legacyDrawingHF", "picture", "oleObjects", "controls", "webPublishItems", "tableParts", "extLst"]
    static let papers: [(id: Int, title: String, w: Double, h: Double)] = [(9, "A4", 595.3, 841.9), (8, "A3", 841.9, 1190.6), (11, "A5", 419.5, 595.3), (1, "Letter", 612, 792), (5, "Legal", 612, 1008)]
    var size: NSSize { let p = PageLook.papers.first { $0.id == paper } ?? PageLook.papers[0]; return land ? NSSize(width: p.h, height: p.w) : NSSize(width: p.w, height: p.h) }

    init(_ s: Sheet, _ b: Book) {
        let n = s.d.shell, p = n.first("pageSetup"), m = n.first("pageMargins"), o = n.first("printOptions")
        land = p?["orientation"] == "landscape"; paper = p?.int("paperSize") ?? (Locale.current.regionCode == "US" ? 1 : 9); scale = p?.int("scale") ?? 100
        fit = n.first("sheetPr")?.first("pageSetUpPr")?.flag("fitToPage") == true
        tall = p?.int("fitToHeight") ?? 1
        left = m?.dbl("left") ?? 0.7; right = m?.dbl("right") ?? 0.7; top = m?.dbl("top") ?? 0.75; bottom = m?.dbl("bottom") ?? 0.75
        grid = o?.flag("gridLines") == true; heads = o?.flag("headings") == true; center = o?.flag("horizontalCentered") == true
        header = n.first("headerFooter")?.first("oddHeader")?.innerText ?? ""; footer = n.first("headerFooter")?.first("oddFooter")?.innerText ?? ""
        for x in b.names where x.sheet == s.name {
            guard let f = x.f, let q = b.engine.sources(f, s, Pos(0, 0)).first else { continue }
            if x.name == "_xlnm.Print_Area" { area = q.area }
            if x.name == "_xlnm.Print_Titles", let r = b.engine.sources(f, s, Pos(0, 0)).first(where: { $0.area.wholeRows }) { rows = r.area.r0...r.area.r1 }
        }
    }
    func write(_ s: Sheet, _ b: Book) {
        let n = s.d.shell.copy()
        func put(_ x: XNode?, _ k: String) { n.set(x, k, PageLook.order) }
        let pr = n.ensure("sheetPr", before: ["dimension", "sheetViews", "sheetFormatPr", "cols", "sheetData"]), old = pr.first("pageSetUpPr") ?? XNode("pageSetUpPr")
        old["fitToPage"] = fit ? "1" : nil
        pr.remove("pageSetUpPr"); if !old.attrs.isEmpty { pr.kids.append(old) }
        let o = n.first("printOptions")?.copy() ?? XNode("printOptions")
        o["horizontalCentered"] = center ? "1" : nil; o["headings"] = heads ? "1" : nil; o["gridLines"] = grid ? "1" : nil
        put(o.attrs.isEmpty ? nil : o, "printOptions")
        let m = n.first("pageMargins")
        put(XNode("pageMargins", [(k: "left", v: SheetWriter.num(left)), (k: "right", v: SheetWriter.num(right)), (k: "top", v: SheetWriter.num(top)), (k: "bottom", v: SheetWriter.num(bottom)), (k: "header", v: m?["header"] ?? "0.3"), (k: "footer", v: m?["footer"] ?? "0.3")]), "pageMargins")
        let p = n.first("pageSetup")?.copy() ?? XNode("pageSetup")
        p["paperSize"] = String(paper); p["orientation"] = land ? "landscape" : "portrait"; p["scale"] = fit ? nil : String(min(400, max(10, scale)))
        p["fitToWidth"] = fit ? "1" : nil; p["fitToHeight"] = fit ? String(tall) : nil
        put(p, "pageSetup")
        if !header.isEmpty || !footer.isEmpty {
            let h = XNode("headerFooter")
            if !header.isEmpty { h.kids.append(XNode("oddHeader", [], [.textNode(header)])) }
            if !footer.isEmpty { h.kids.append(XNode("oddFooter", [], [.textNode(footer)])) }
            put(h, "headerFooter")
        } else { put(nil, "headerFooter") }
        s.d.shell = n
        func name(_ k: String, _ t: String?) {
            b.names.removeAll { $0.name == k && $0.sheet == s.name }
            if let q = t, let f = try? Formula.read(q, Pos(0, 0), loc: false) { b.names.append(DefName(name: k, sheet: s.name, node: XNode("definedName", [(k: "name", v: k)]), f: f)) }
        }
        name("_xlnm.Print_Area", area.map { ChartSpec.address(s, $0) })
        let q = ChartSpec.address(s, Area(Pos(0, 0))).components(separatedBy: "!")[0]
        name("_xlnm.Print_Titles", rows.map { "\(q)!$\($0.lowerBound + 1):$\($0.upperBound + 1)" })
        s.d.touch()
    }
}

/// Лист, разложенный по страницам
final class PrintSheet: NSView {
    struct Page { let rows: [Int], cols: [Int] }
    private let s: Sheet, e: Editor, look: PageLook, cols: Axis, rows: Axis
    private(set) var pages: [Page] = []
    private(set) var k: CGFloat = 1                    // пунктов бумаги в одной точке листа
    private var arts: [Int: ChartArt] = [:]
    private var body: NSSize { let z = look.size; return NSSize(width: max(50, z.width - CGFloat(look.left + look.right) * 72), height: max(50, z.height - CGFloat(look.top + look.bottom) * 72)) }

    init(_ e: Editor, _ s: Sheet, _ l: PageLook) {
        self.e = e; self.s = s; look = l
        cols = Axis(cols: s.d, digit: e.grid?.digit ?? 7); rows = Axis(rows: s.d)
        super.init(frame: NSRect(origin: .zero, size: l.size))
        split()
        setFrameSize(NSSize(width: l.size.width, height: l.size.height * CGFloat(max(1, pages.count))))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    /// Что печатается: область, заданная для печати, или всё заполненное вместе с диаграммами и рисунками
    private var whole: Area? {
        if let a = look.area { return s.d.used.map { a.wholeRows || a.wholeCols ? a.cut($0) ?? a : a } ?? a }
        var a = s.d.used
        for x in s.d.arts where x.kind != .other {
            let h = x.home(cols, rows), q = Area(x.from.r, x.from.c, rows.at(h.maxY), cols.at(h.maxX))
            a = a?.union(q) ?? q
        }
        return a.map { Area(0, 0, $0.r1, $0.c1) }
    }
    /// Во сколько процентов печатать, чтобы таблица заняла всю ширину страницы
    var stretch: Int {
        guard let a = whole else { return 100 }
        let w = (a.c0...a.c1).reduce(CGFloat(look.heads ? 40 : 0)) { $0 + cols.size($1) }
        return min(400, max(10, Int(body.width / max(1, w * 0.75) * 100)))
    }
    /// Настоящий масштаб печати в процентах
    var percent: Int { Int((k / 0.75 * 100).rounded()) }
    /// С каких строк и столбцов начинаются страницы; последние числа — где кончается печать
    private(set) var cuts: (rows: [Int], cols: [Int]) = ([], [])
    /// Столбцы не помещаются на одну страницу по ширине
    var wide: Bool { cuts.cols.count > 2 }
    private func split() {
        guard let a = whole else { return }
        let title = look.rows.map { Array($0) } ?? []
        let cw = (a.c0...a.c1).reduce(CGFloat(0)) { $0 + cols.size($1) }, side: CGFloat = look.heads ? 40 : 0
        k = 0.75 * CGFloat(look.scale) / 100
        if look.fit {
            k = min(0.75, body.width / max(1, cw + side))
            if look.tall > 0 { let h = (a.r0...a.r1).reduce(CGFloat(0)) { $0 + rows.size($1) }; k = min(k, body.height * CGFloat(look.tall) / max(1, h) * (look.tall > 1 ? 0.97 : 1)) }
            k = max(0.075, k)
        }
        let W = body.width / k - side, H = body.height / k - (look.heads ? 20 : 0)
        func breaks(_ x: Axis, _ from: Int, _ to: Int, _ room: CGFloat, _ hand: Set<Int>) -> [[Int]] {
            var out: [[Int]] = [], now: [Int] = [], used: CGFloat = 0
            for i in from...to {
                let z = x.size(i)
                if z == 0 { continue }
                if !now.isEmpty, used + z > room + 0.5 || hand.contains(i) { out.append(now); now = []; used = 0 }
                now.append(i); used += z
            }
            if !now.isEmpty { out.append(now) }
            return out
        }
        func hand(_ n: String) -> Set<Int> { look.fit ? [] : Set((s.d.shell.first(n)?.elements ?? []).compactMap { $0.int("id") }) }
        let th = title.reduce(CGFloat(0)) { $0 + rows.size($1) }
        let first = breaks(rows, a.r0, a.r1, H, hand("rowBreaks"))
        // Со второй страницы место занимают ещё и повторяемые строки
        var down: [[Int]] = first
        if th > 0, first.count > 1, let end = first[0].last, end < a.r1 { down = [first[0]] + breaks(rows, end + 1, a.r1, max(20, H - th), hand("rowBreaks")) }
        let across = breaks(cols, a.c0, a.c1, W, hand("colBreaks"))
        cuts = (rows: down.compactMap { $0.first } + [a.r1 + 1], cols: across.compactMap { $0.first } + [a.c1 + 1])
        for c in across { for r in down { let t = title.filter { q in !r.contains(q) && q < (r.first ?? 0) }; pages.append(Page(rows: t + r, cols: c)) } }
    }
    override func knowsPageRange(_ r: NSRangePointer) -> Bool { r.pointee = NSRange(location: 1, length: max(1, pages.count)); return true }
    override func rectForPage(_ n: Int) -> NSRect { NSRect(x: 0, y: CGFloat(n - 1) * look.size.height, width: look.size.width, height: look.size.height) }
    override func draw(_ dirty: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        for i in pages.indices { let r = rectForPage(i + 1); if r.intersects(dirty) { page(g, i, r) } }
    }
    private func page(_ g: CGContext, _ i: Int, _ r: NSRect) {
        let p = pages[i], w = p.cols.reduce(CGFloat(0)) { $0 + cols.size($1) } * k, side: CGFloat = look.heads ? 40 * k : 0, top: CGFloat = look.heads ? 20 * k : 0
        let x0 = r.minX + CGFloat(look.left) * 72 + (look.center ? max(0, (body.width - w - side) / 2) : 0) + side, y0 = r.minY + CGFloat(look.top) * 72 + top
        var xs: [Int: CGFloat] = [:], ys: [Int: CGFloat] = [:], at = x0
        for c in p.cols { xs[c] = at; at += cols.size(c) * k }
        let xe = at
        at = y0
        for q in p.rows { ys[q] = at; at += rows.size(q) * k }
        let ye = at
        // Длинный текст последнего столбца продолжается до поля страницы: бумага там пустая
        let edge = p.cols.last == pages.last?.cols.last ? max(xe, r.maxX - CGFloat(look.right) * 72) : xe
        g.saveGState()
        g.clip(to: NSRect(x: x0 - 1, y: y0 - 1, width: edge - x0 + 2, height: ye - y0 + 2))
        // Соседние по номерам строки рисуются одним куском
        var parts: [[Int]] = []
        for q in p.rows { if let l = parts.last?.last, q > l, !(l + 1..<q).contains(where: { rows.size($0) > 0 }) { parts[parts.count - 1].append(q) } else { parts.append([q]) } }
        for l in parts {
            guard let a = l.first, let b = l.last, let c0 = p.cols.first, let c1 = p.cols.last else { continue }
            let base = ys[a] ?? y0, left = xs[c0] ?? x0
            let px: (Int) -> CGFloat = { [cols, k] c in left + (cols.pos(c) - cols.pos(c0)) * k }, py: (Int) -> CGFloat = { [rows, k] q in base + (rows.pos(q) - rows.pos(a)) * k }
            let t = SheetPainter(s, e.book, z: k, x: px, y: py, w: { [cols, k] c in cols.size(c) * k }, h: { [rows, k] q in rows.size(q) * k })
            t.paper = true
            g.saveGState()
            g.clip(to: NSRect(x: x0 - 1, y: base - 1, width: edge - x0 + 2, height: rows.pos(b + 1) * k - rows.pos(a) * k + 2))
            t.draw(g, Area(a, c0, b, c1))
            if look.grid {
                g.setStrokeColor(NSColor(white: 0.6, alpha: 1).cgColor); g.setLineWidth(0.4)
                for c in p.cols { let x = px(c) + cols.size(c) * k; g.move(to: CGPoint(x: x, y: base)); g.addLine(to: CGPoint(x: x, y: py(b + 1))) }
                for q in l { let y = py(q + 1); g.move(to: CGPoint(x: x0, y: y)); g.addLine(to: CGPoint(x: xe, y: y)) }
                g.move(to: CGPoint(x: x0, y: base)); g.addLine(to: CGPoint(x: x0, y: py(b + 1))); g.move(to: CGPoint(x: x0, y: base)); g.addLine(to: CGPoint(x: xe, y: base))
                g.strokePath()
            }
            over(g, CGPoint(x: left - cols.pos(c0) * k, y: base - rows.pos(a) * k))
            g.restoreGState()
        }
        g.restoreGState()
        if look.heads { heads(p, xs, ys, side, top) }
        marks(look.header, i, NSRect(x: r.minX + CGFloat(look.left) * 72, y: r.minY + 20, width: body.width, height: 40), top: true)
        marks(look.footer, i, NSRect(x: r.minX + CGFloat(look.left) * 72, y: r.maxY - 50, width: body.width, height: 34), top: false)
    }
    private func heads(_ p: Page, _ xs: [Int: CGFloat], _ ys: [Int: CGFloat], _ side: CGFloat, _ top: CGFloat) {
        let f = NSFont.systemFont(ofSize: max(4, 11 * k)), c = NSMutableParagraphStyle(); c.alignment = .center
        let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.darkGray, .paragraphStyle: c]
        guard let x0 = p.cols.first.flatMap({ xs[$0] }), let y0 = p.rows.first.flatMap({ ys[$0] }) else { return }
        for q in p.cols { (A1.col(q) as NSString).draw(in: NSRect(x: xs[q] ?? 0, y: y0 - top + 2 * k, width: cols.size(q) * k, height: top), withAttributes: a) }
        for q in p.rows { (String(q + 1) as NSString).draw(in: NSRect(x: x0 - side, y: (ys[q] ?? 0) + (rows.size(q) - 15) / 2 * k, width: side, height: rows.size(q) * k), withAttributes: a) }
    }
    /// Диаграммы, картинки, фигуры и рисунки от руки. o — где на бумаге начинается лист
    private func over(_ g: CGContext, _ o: CGPoint) {
        for a in s.d.arts where a.kind != .other {
            let h = a.home(cols, rows), r = NSRect(x: o.x + h.minX * k, y: o.y + h.minY * k, width: h.width * k, height: h.height * k), u = k * 4 / 3
            g.saveGState()
            defer { g.restoreGState() }
            switch a.kind {
            case .chart:
                guard let t = a.tree, r.width > 1, r.height > 1 else { continue }
                if arts[a.id] == nil { arts[a.id] = ChartArt(t, ChartFeed(book: e.book, sheet: s)) }
                g.clip(to: r); g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: k, y: k)
                arts[a.id]?.draw(g, Double(h.width), Double(h.height))
            case .ink:
                guard let d = InkKit.drawing(e.book.pack, a.part) else { continue }
                let f = a.spin(Frame(x: 0, y: 0, w: Double(r.width / u), h: Double(r.height / u)))
                g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: u, y: u); g.concatenate(f.transform(flip: true))
                for q in d.shapes(f.w, f.h) { InkKit.paint(g, q.path, q.brush) }
            case .shape:
                guard let x = Figure.node(a.anchor), let p = x.first("spPr") else { continue }
                let f = a.spin(Frame(x: 0, y: 0, w: Double(r.width / u), h: Double(r.height / u)))
                g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: u, y: u)
                g.saveGState()
                g.concatenate(f.transform(flip: true)); g.translateBy(x: CGFloat(f.x), y: CGFloat(f.y))
                Figure(p, x.first("style"), e.book.styles).draw(g, f.w, f.h)
                g.restoreGState()
                g.concatenate(f.transform(flip: false)); g.translateBy(x: CGFloat(f.x), y: CGFloat(f.y))
                ShapeText.draw(g, x, f.w, f.h, e.book.styles)
            case .slicer:
                guard let x = a.slice else { continue }
                g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: k, y: k)
                SliceArt.draw(g, x, e.sliceItems(x), Double(h.width), Double(h.height), 0, false, e.book.styles, paper: true)
            default:
                a.drawPicture(g, e.book.pack, r)
            }
        }
    }
    /// Верхняя и нижняя надписи: &L слева, &C посередине, &R справа, &P страница, &N страниц, &D дата, &F файл, &A лист
    private func marks(_ t: String, _ i: Int, _ r: NSRect, top: Bool) {
        guard !t.isEmpty else { return }
        var side = 1, l = ["", "", ""], q = Array(t), n = 0
        let day = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none), hour = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        q.append(" ")
        while n < q.count - 1 {
            if q[n] != "&" { l[side].append(q[n]); n += 1; continue }
            n += 1
            switch q[n] {
            case "L": side = 0
            case "C": side = 1
            case "R": side = 2
            case "P": l[side] += String(i + 1)
            case "N": l[side] += String(pages.count)
            case "D": l[side] += day
            case "T": l[side] += hour
            case "F": l[side] += e.document?.displayName ?? ""
            case "A": l[side] += s.name
            case "&": l[side] += "&"
            case "\"": n += 1; while n < q.count - 1, q[n] != "\"" { n += 1 }       // шрифт
            default: if q[n].isNumber { while n + 1 < q.count - 1, q[n + 1].isNumber { n += 1 } }
            }
            n += 1
        }
        for (j, w) in l.enumerated() where !w.isEmpty {
            let p = NSMutableParagraphStyle(); p.alignment = [.left, .center, .right][j]
            (w as NSString).draw(in: r, withAttributes: [.font: Fonts.font(e.book.minor, 9, bold: false, italic: false), .foregroundColor: NSColor.black, .paragraphStyle: p])
        }
    }
}

extension Editor {
    private func operation(_ s: Sheet, _ l: PageLook) -> (view: PrintSheet, info: NSPrintInfo)? {
        let v = PrintSheet(self, s, l)
        guard !v.pages.isEmpty else { return nil }
        let i = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        i.paperSize = l.land ? NSSize(width: l.size.height, height: l.size.width) : l.size
        i.orientation = l.land ? .landscape : .portrait
        if l.land { i.paperSize = l.size }
        i.leftMargin = 0; i.rightMargin = 0; i.topMargin = 0; i.bottomMargin = 0
        i.horizontalPagination = .clip; i.verticalPagination = .clip
        i.isHorizontallyCentered = false; i.isVerticallyCentered = false
        return (v, i)
    }
    func printSheet() {
        if let g = grid, g.editor != nil, !g.finish() { return }
        let s = sheet
        guard askWide([s]) else { return }
        guard let w = grid?.window, let q = operation(s, PageLook(s, book)) else { note = T("На листе нечего печатать"); NSSound.beep(); return }
        let o = NSPrintOperation(view: q.view, printInfo: q.info)
        o.jobTitle = document?.displayName ?? s.name
        o.showsPrintPanel = true; o.showsProgressPanel = true
        o.runModal(for: w, delegate: nil, didRun: nil, contextInfo: nil)
    }
    /// Столбцы уходят на отдельные страницы — об этом лучше узнать до печати. false — передумали
    private func askWide(_ l: [Sheet]) -> Bool {
        let bad = l.filter { PrintSheet(self, $0, PageLook($0, book)).wide }
        if bad.isEmpty { return true }
        let a = NSAlert(), names = bad.prefix(6).map { "«" + $0.name + "»" }.joined(separator: ", ") + (bad.count > 6 ? "…" : "")
        a.messageText = T("Не все столбцы помещаются на страницу")
        a.informativeText = Tf("Не помещаются: %@. Последние столбцы уйдут на отдельные страницы. Если уместить по ширине, лист напечатается мельче, но целиком. Выбор запишется в книгу, его можно отменить: ⌘Z.", names)
        a.addButton(withTitle: T("Уместить по ширине")); a.addButton(withTitle: T("Оставить как есть")); a.addButton(withTitle: T("Отмена"))
        switch a.runModal() {
        case .alertFirstButtonReturn:
            edit("Уместить по ширине") { for s in bad { var x = PageLook(s, book); x.fit = true; x.tall = 0; x.write(s, book) } }
            return true
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }
    static var borders: Bool { Habit.flag("pages", false) }
    func toggleBorders() { Habit.set("pages", !Editor.borders); refresh(); objectWillChange.send() }
    /// Новая страница начнётся с выделенной строки или столбца. Повторное нажатие убирает разрыв
    func pageBreak(cols: Bool) {
        let s = sheet, k = cols ? "colBreaks" : "rowBreaks", i = cols ? active.c : active.r
        guard i > 0 else { note = T(cols ? "Встаньте в столбец, с которого начнётся новая страница" : "Встаньте в строку, с которой начнётся новая страница"); NSSound.beep(); return }
        edit("Разрыв страницы") {
            // При подгонке под страницу разрывы не действуют ни здесь, ни в Excel: тот же масштаб записывается числом
            var x = PageLook(s, book)
            if x.fit { let v = PrintSheet(self, s, x); x.scale = min(400, max(10, Int(v.k / 0.75 * 100))); x.fit = false; x.write(s, book) }
            let n = s.d.shell.copy(), old = (n.first(k)?.elements ?? []).compactMap { $0.int("id") }, l = old.contains(i) ? old.filter { $0 != i } : (old + [i]).sorted()
            let b = XNode(k, [(k: "count", v: String(l.count)), (k: "manualBreakCount", v: String(l.count))])
            b.kids = l.map { XNode("brk", [(k: "id", v: String($0)), (k: "max", v: String((cols ? maxRow : maxCol) - 1)), (k: "man", v: "1")]) }
            n.set(l.isEmpty ? nil : b, k, PageLook.order)
            s.d.shell = n; s.d.touch()
        }
        if !Editor.borders { toggleBorders() }
    }
    func dropBreaks() {
        let s = sheet
        guard s.d.shell.first("rowBreaks") != nil || s.d.shell.first("colBreaks") != nil else { note = T("На этом листе разрывов нет"); NSSound.beep(); return }
        edit("Убрать разрывы") { let n = s.d.shell.copy(); n.remove("rowBreaks"); n.remove("colBreaks"); s.d.shell = n; s.d.touch() }
    }
    /// all — все видимые листы одним файлом
    func exportPDF(all: Bool) {
        if let g = grid, g.editor != nil, !g.finish() { return }
        guard let w = grid?.window else { return }
        let l = all ? book.sheets.filter { !$0.hidden } : [sheet], p = NSSavePanel()
        guard askWide(l) else { return }
        p.allowedContentTypes = [.pdf]; p.nameFieldStringValue = ((document?.displayName ?? T("Книга")) as NSString).deletingPathExtension + (all ? "" : " — " + sheet.name) + ".pdf"
        p.beginSheetModal(for: w) { [weak self] r in
            guard let e = self, r == .OK, let u = p.url else { return }
            let out = PDFDocument()
            for s in l {
                let look = PageLook(s, e.book), v = PrintSheet(e, s, look)
                for i in v.pages.indices { if let d = PDFDocument(data: v.dataWithPDF(inside: v.rectForPage(i + 1))), let q = d.page(at: 0) { out.insert(q, at: out.pageCount) } }
            }
            if out.pageCount == 0 { e.note = T("На листе нечего печатать"); NSSound.beep() } else if out.write(to: u) { e.note = Tf("Готово: %@", u.lastPathComponent) } else { e.note = T("Не удалось записать файл"); NSSound.beep() }
        }
    }
    func pageSetup() { let s = sheet; Modal.show(self, 560) { shut in PageView(e: self, sheet: s, close: shut) } }
    func printArea(_ on: Bool) {
        let s = sheet
        var l = PageLook(s, book)
        l.area = on ? sel.dropFirst().reduce(sel.first ?? Area(active)) { $0.union($1) } : nil
        edit(on ? "Область печати" : "Печатать всё") { l.write(s, book) }
        note = on ? Tf("Печататься будет %@", l.area?.text ?? "") : T("Печататься будет весь лист")
    }
}

struct PageView: View {
    let e: Editor, sheet: Sheet, close: () -> Void
    @State private var l: PageLook
    @State private var rows: String
    @State private var mode: Mode
    @State private var everywhere = false
    /// Размер на бумаге. Растянутый узкий лист хранится обычным масштабом: сам Excel по ширине только сжимает
    private enum Mode: String, CaseIterable {
        case real, width, one, custom
        var title: String { switch self { case .real: return "Настоящий размер"; case .width: return "На всю ширину страницы"; case .one: return "Весь лист на одной странице"; case .custom: return "Свой масштаб" } }
    }
    init(e: Editor, sheet: Sheet, close: @escaping () -> Void) {
        self.e = e; self.sheet = sheet; self.close = close
        let p = PageLook(sheet, e.book)
        _l = State(initialValue: p); _rows = State(initialValue: p.rows.map { "\($0.lowerBound + 1):\($0.upperBound + 1)" } ?? "")
        let m: Mode
        if p.fit { m = p.tall == 0 ? .width : .one } else if p.scale == 100 { m = .real } else { m = p.scale == PrintSheet(e, sheet, p).stretch ? .width : .custom }
        _mode = State(initialValue: m)
    }
    private func field(_ t: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 5) { Text(T(t)).font(.system(size: 11.5)); NumberField(value: (v.wrappedValue * 2.54 * 10).rounded() / 10, digits: 1) { v.wrappedValue = max(0, min(10, $0)) / 2.54 }.frame(width: 46) }
    }
    private var ready: PageLook {
        var x = l
        let q = rows.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        x.rows = q.first.flatMap { a -> ClosedRange<Int>? in a > 0 ? (a - 1)...max(a - 1, (q.last ?? a) - 1) : nil }
        return resolved(x, sheet)
    }
    private func resolved(_ x0: PageLook, _ s: Sheet) -> PageLook {
        var x = x0
        switch mode {
        case .real: x.fit = false; x.scale = 100
        case .custom: x.fit = false
        case .one: x.fit = true; x.tall = max(1, x.tall)
        case .width:
            x.fit = true; x.tall = 0
            let z = PrintSheet(e, s, x).stretch
            if z > 100 { x.fit = false; x.scale = z }
        }
        return x
    }
    /// Другая ориентация заметно крупнее: об этом стоит сказать
    private var turnHelps: Bool {
        guard mode == .one else { return false }
        let now = ready
        var x = now
        x.land.toggle()
        let a = PrintSheet(e, sheet, now), b = PrintSheet(e, sheet, x)
        return !a.pages.isEmpty && Double(b.percent) > Double(a.percent) * 1.2
    }
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 11) {
                HStack { Sym("printer.fill").foregroundColor(Tint.blue); Text(T("Страница")).font(.system(size: 14, weight: .bold)) }
                HStack { Picker("", selection: $l.land) { Text(T("Книжная")).tag(false); Text(T("Альбомная")).tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 190); Picker("", selection: $l.paper) { ForEach(PageLook.papers, id: \.id) { p in Text(p.title).tag(p.id) } }.labelsHidden().frame(width: 90) }
                Text(T("Размер на бумаге")).font(.system(size: 12, weight: .semibold))
                Picker("", selection: $mode) { ForEach(Mode.allCases, id: \.self) { m in Text(T(m.title)).tag(m) } }.pickerStyle(.radioGroup).labelsHidden()
                if mode == .custom { Stepper(value: $l.scale, in: 10...400, step: 5) { Text(String(l.scale) + "%").font(.system(size: 12.5).monospacedDigit()) } }
                if turnHelps {
                    HStack(spacing: 6) {
                        Text(T(l.land ? "В книжной ориентации выйдет крупнее" : "В альбомной ориентации выйдет крупнее")).font(.system(size: 11)).foregroundColor(Tint.orange)
                        Button(T("Повернуть")) { l.land.toggle() }.controlSize(.small)
                    }
                }
                Text(T("Поля, см")).font(.system(size: 12, weight: .semibold))
                HStack { field("Слева", $l.left); field("Справа", $l.right) }
                HStack { field("Сверху", $l.top); field("Снизу", $l.bottom) }
                HStack { Text(T("Повторять строки")).font(.system(size: 12)); TextField("1:1", text: $rows).textFieldStyle(.roundedBorder).frame(width: 70) }.help(T("Эти строки печатаются вверху каждой страницы"))
                Toggle(T("Сетка"), isOn: $l.grid); Toggle(T("Буквы столбцов и номера строк"), isOn: $l.heads); Toggle(T("По центру страницы"), isOn: $l.center)
                Divider()
                Toggle(T("Так же для всех листов книги"), isOn: $everywhere).help(T("Область печати и повторяемые строки у каждого листа останутся свои"))
            }.font(.system(size: 12))
            VStack(alignment: .leading, spacing: 9) {
                Preview(e: e, sheet: sheet, look: ready).frame(width: 230, height: 250)
                TextField(T("Надпись вверху"), text: $l.header).textFieldStyle(.roundedBorder)
                TextField(T("Надпись внизу"), text: $l.footer).textFieldStyle(.roundedBorder)
                Button(T("Номер страницы внизу")) { l.footer = "&C&P / &N" }.controlSize(.small)
                Text(T("&L слева, &C посередине, &R справа, &P страница, &N страниц, &D дата, &F файл, &A лист")).font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Готово")) { save(); close() }; Button(T("Печать…")) { save(); close(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { e.printSheet() } }.keyboardShortcut(.defaultAction) }
            }.frame(width: 250)
        }.padding(16).frame(width: 580, height: 550, alignment: .top)
    }
    private func save() {
        let own = ready
        e.edit("Страница") {
            own.write(sheet, e.book)
            guard everywhere else { return }
            // Область печати и повторяемые строки у каждого листа свои, остальное общее
            for s in e.book.sheets where !s.hidden && s !== sheet {
                var x = PageLook(s, e.book)
                x.land = l.land; x.paper = l.paper; x.scale = l.scale; x.tall = l.tall
                x.left = l.left; x.right = l.right; x.top = l.top; x.bottom = l.bottom
                x.grid = l.grid; x.heads = l.heads; x.center = l.center; x.header = l.header; x.footer = l.footer
                resolved(x, s).write(s, e.book)
            }
        }
    }

    /// Первая страница такой, какой она выйдет из принтера
    private struct Preview: View {
        let e: Editor, sheet: Sheet, look: PageLook
        var body: some View {
            let v = PrintSheet(e, sheet, look)
            VStack(spacing: 5) {
                if let d = v.pages.isEmpty ? nil : NSImage(data: v.dataWithPDF(inside: v.rectForPage(1))) { Image(nsImage: d).resizable().interpolation(.high).aspectRatio(look.size.width / look.size.height, contentMode: .fit).background(Color.white).border(Theme.line) } else { Text(T("На листе нечего печатать")).foregroundColor(.secondary) }
                Text(Tf("Страниц: %@", String(v.pages.count)) + "  ·  " + Tf("масштаб %@%", String(v.percent))).font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
    }
}
