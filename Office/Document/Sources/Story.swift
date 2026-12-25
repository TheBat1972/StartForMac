// Текст одной части документа вместе с правилами его оформления.
import AppKit

final class Story {
    let book: Book, part: String, store: NSTextStorage
    var room: Double
    /// Больше нуля — меняется только вычисленный вид: в отмену это не идёт
    static var quiet = 0
    init(_ b: Book, _ p: String, _ body: XNode, room: Double, flat: Bool = false) {
        book = b; part = p; self.room = room
        store = NSTextStorage(attributedString: Reader(b, p, room: room, flat: flat).read(body))
        dress(NSRange(location: 0, length: store.length))
        settle()
    }

    func look(_ i: Int) -> ParaLook { book.para((store.at(.dxPara, i) as XBox?)?.node, store.path(i).cell.map { CellLook($0, book) }) }

    /// Заново вычисляет вид абзацев из их свойств
    func dress(_ r: NSRange) {
        Story.quiet += 1; defer { Story.quiet -= 1 }
        store.beginEditing()
        for p in store.pars(r) { dress(par: p) }
        store.endEditing()
    }
    private func dress(par p: NSRange) {
        guard p.length > 0 else { return }
        let path = store.path(p.location), pPr = (store.at(.dxPara, p.location) as XBox?)?.node
        let cell = path.cell.map { CellLook($0, book) }
        let l = book.para(pPr, cell), base = book.base(pPr, cell)
        let back = l.shade ?? cell?.shade
        let auto: NSColor = back.map { 0.3 * $0.r + 0.59 * $0.g + 0.11 * $0.b < 0.35 } == true ? .white : .black
        var jobs: [(NSRange, [NSAttributedString.Key: Any])] = [], known: [ObjectIdentifier: [NSAttributedString.Key: Any]] = [:]
        var sizes: [Double: Int] = [:], art = false
        store.enumerateAttributes(in: p) { a, q, _ in
            let box = a[.dxRun] as? XBox ?? XBox.run, k = ObjectIdentifier(box)
            var v: [NSAttributedString.Key: Any]
            let run = book.run(book.review == .old ? box.node.first("rPrChange")?.first("rPr") ?? box.node : box.node, base)
            if let old = known[k] { v = old } else { v = run.attributes(auto: auto); known[k] = v }
            if p.length == 1 || NSMaxRange(q) < NSMaxRange(p) || q.length > 1 { sizes[run.line, default: 0] += q.length }
            for key in NSAttributedString.Key.dxKeep { if let x = a[key] { v[key] = x } }
            if let i = a[.dxIn] as? InPath { Review.paint(i, book.review, &v) }
            if book.review == .all, NSMaxRange(q) == NSMaxRange(p), let m = Review.markOf(box.node) { v[.dxEdit] = EditMark(Review.onPaper(m.node["w:author"] ?? ""), m.gone) }
            // Правила переноса у каждого языка свои, а язык система сама не угадывает
            if book.hyphens { v[NSAttributedString.Key("NSLanguage")] = (store.string as NSString).substring(with: q).unicodeScalars.contains { $0.value >= 0x400 && $0.value < 0x530 } ? "ru" : "en" }
            if a[.attachment] != nil { art = true }
            jobs.append((q, v))
        }
        for (q, v) in jobs { store.setAttributes(v, range: q) }
        let main = sizes.max { $0.value < $1.value }?.key ?? base.line
        let st = style(l, p, line: main, even: sizes.count < 2 && !art)
        // Формула, одна в своём абзаце, стоит посередине и рисуется крупно, если в ней самой не сказано иначе
        let one: OBox? = p.length == 2 ? store.at(.dxObj, p.location) : nil, lonely = one?.formula == true
        if lonely, let o = one {
            let k = o.node.first("oMathParaPr")?.first("jc")?["m:val"] ?? "center"
            st.alignment = k == "left" ? .left : (k == "right" ? .right : .center)
        }
        store.enumerateAttribute(.attachment, in: p) { v, q, _ in
            guard let a = v as? MathArt, let o: OBox = store.at(.dxObj, q.location), a.big != (lonely || Formula.alone(o.node)) else { return }
            let run = book.run((store.at(.dxRun, q.location) as XBox?)?.node, base)
            store.addAttribute(.attachment, value: Formula.attachment(o.node, run.size, big: !a.big), range: q)
        }
        st.textBlocks = path.cells.map { $0.block(book, room) }
        store.addAttributes([.paragraphStyle: st, .dxPath: path], range: p)
        if path.cell == nil, NSMaxRange(p) < store.length, let c = CapBox.read(pPr, p.length) { store.addAttribute(.dxCap, value: c, range: p) }
        if l.shade != nil || !l.edges.isEmpty { store.addAttribute(.dxFrame, value: ParaBox(l), range: p) }
    }

    private func style(_ l: ParaLook, _ p: NSRange, line: Double, even: Bool) -> NSMutableParagraphStyle {
        let s = NSMutableParagraphStyle()
        switch l.align { case "center": s.alignment = .center; case "right", "end": s.alignment = .right; case "both", "distribute": s.alignment = .justified; default: s.alignment = .left }
        s.headIndent = CGFloat(max(0, l.left)); s.firstLineHeadIndent = CGFloat(max(0, l.left + l.first)); s.tailIndent = -CGFloat(max(0, l.right))
        s.defaultTabInterval = CGFloat(book.tabStep)
        s.tabStops = l.tabs.filter { $0.pos > 0 && $0.kind != "bar" }.map { t in
            NSTextTab(textAlignment: t.kind == "center" ? .center : (["right", "end", "decimal"].contains(t.kind) ? .right : .left), location: CGFloat(t.pos), options: t.lead.map { [.dxLead: $0] } ?? [:])
        }
        s.lineBreakMode = .byWordWrapping
        s.hyphenationFactor = book.hyphens && !l.solid ? 0.95 : 0
        // Интервал внутри группы абзацев одного стиля убирается, если так велит стиль
        func same(_ i: Int) -> Bool { i >= 0 && i < store.length && store.path(i) == store.path(p.location) && book.styleID((store.at(.dxPara, i) as XBox?)?.node) == l.style }
        var before = l.contextual && same(p.location - 1) ? 0 : l.before, after = l.contextual && same(NSMaxRange(p)) ? 0 : l.after
        // Отступы «авто» между соседями не складываются, а в начале и в конце ячейки их нет вовсе
        let cell = store.path(p.location).cell
        func near(_ i: Int) -> ParaLook? { i >= 0 && i < store.length && store.path(i).cell === cell ? look(i) : nil }
        if l.autoBefore {
            let up = near(p.location - 1)
            if p.location == 0 || up?.autoAfter == true || (cell != nil && up == nil) { before = 0 }
        }
        if l.autoAfter {
            let low = near(NSMaxRange(p))
            if (cell != nil && low == nil) || (l.num != nil && low?.num == l.num && low?.autoBefore == true) { after = 0 }
        }
        // Отступ перед абзацем с буквицей стоит над ней самой, иначе буква и текст разошлись бы по высоте
        if CapBox.any, cell == nil {
            if CapBox.frame((store.at(.dxPara, p.location) as XBox?)?.node) != nil, let low = near(NSMaxRange(p)) { before = low.before }
            else if p.location > 0, store.at(.dxCap, p.location - 1) as CapBox? != nil { before = 0 }
        }
        s.paragraphSpacingBefore = CGFloat(before)
        s.paragraphSpacing = CGFloat(after)
        switch l.rule {
        case "exact": s.minimumLineHeight = CGFloat(l.line / 20); s.maximumLineHeight = s.minimumLineHeight
        case "atLeast": s.minimumLineHeight = CGFloat(max(l.line / 20, even ? line : 0))
        default:
            let h = line * l.line / 240
            s.minimumLineHeight = CGFloat(h)
            if even { s.maximumLineHeight = CGFloat(h) }
        }
        return s
    }

    /// Номера списков и начала страниц: зависят от всего документа сразу
    func settle() {
        Story.quiet += 1; defer { Story.quiet -= 1 }
        var counts: [Int: [Int]] = [:], begun = Set<Int>()
        var marks: [(NSRange, Mark?, NSParagraphStyle?)] = [], breaks: [(NSRange, Bool)] = []
        let n = store.length
        var i = 0
        while i < n {
            let p = store.par(i)
            i = NSMaxRange(p)
            let pPr = (store.at(.dxPara, p.location) as XBox?)?.node, path = store.path(p.location)
            let old: Mark? = store.at(.dxMark, p.location)
            let l = path.cell == nil ? book.para(pPr) : book.para(pPr, CellLook(path.cell!, book))
            // Новая страница
            let last = NSRange(location: NSMaxRange(p) - 1, length: 1)
            var cut = false
            if path.cells.isEmpty, i < n {
                if pPr?.first("sectPr") != nil { cut = nextKind(after: i) != "continuous" }
                if !cut, let q: XBox = store.at(.dxPara, i), store.path(i).cells.isEmpty, book.para(q.node).pageBreak { cut = true }
            }
            // Абзац кончается разрывом страницы: его последний знак остаётся на прежнем листе, иначе новый начинался бы с пустой строки
            let torn = p.length > 1 && (store.string as NSString).character(at: last.location - 1) == 0x0C
            if torn, i < n, path.cells.isEmpty { cut = true }
            let edge = torn ? NSRange(location: last.location - 1, length: 2) : last
            if ((store.at(.dxBreak, last.location) as Bool?) ?? false) != cut || (torn && ((store.at(.dxBreak, edge.location) as Bool?) ?? false) != cut) { breaks.append((edge, cut)) }
            // Номер
            guard let num = l.num, let lvl = book.level(num, l.level) else {
                if old != nil { marks.append((p, nil, nil)) }
                continue
            }
            let key = book.abstract(num) ?? -num
            var c = counts[key] ?? Array(repeating: Int.min, count: 9)
            if begun.insert(num).inserted, book.restarts(num) { for k in 0..<9 { c[k] = Int.min } }
            let lv = min(8, max(0, l.level))
            c[lv] = c[lv] == Int.min ? book.start(num, lv) : c[lv] + 1
            for k in 0..<lv where c[k] == Int.min { c[k] = book.start(num, k) }
            for k in (lv + 1)..<10 where k < 9 { c[k] = Int.min }
            counts[key] = c
            var t = lvl.first("lvlText")?.val ?? ""
            let fmt = lvl.first("numFmt")?.val ?? "decimal"
            if fmt == "bullet" { t = Book.symbol(t, lvl.at("rPr/rFonts")?["w:ascii"]) }
            else { for k in 0...lv where t.contains("%\(k + 1)") { t = t.replacingOccurrences(of: "%\(k + 1)", with: Book.number(c[k], book.level(num, k)?.first("numFmt")?.val ?? "decimal")) } }
            var run = book.run((store.at(.dxRun, last.location) as XBox?)?.node, book.base(pPr, path.cell.map { CellLook($0, book) }))
            let sym = lvl.at("rPr/rFonts")?["w:ascii"].map { ["symbol", "wingdings", "courier new"].contains($0.lowercased()) } ?? false
            run.add(lvl.first("rPr"), book)
            if sym || fmt == "bullet" { run.font = "Arial" }          // остальное подберёт система
            run.under = nil; run.high = nil; run.shade = nil
            let look = run.attributes(auto: .black), w = Double((t as NSString).size(withAttributes: look).width)
            let x = max(0, l.left + l.first), suff = lvl.first("suff")?.val ?? "tab", jc = lvl.first("lvlJc")?.val ?? "left"
            let end = x + (jc == "left" ? w : (jc == "center" ? w / 2 : 0))
            var from = end + (suff == "space" ? run.size * 0.28 : 0)
            if suff == "tab" { from = end <= l.left && l.first < 0 ? l.left : (l.tabs.first { $0.pos > end }?.pos ?? (floor(end / book.tabStep) + 1) * book.tabStep) }
            let m = Mark(t, look, x, max(0, from - x), jc)
            guard let ps: NSParagraphStyle = store.at(.paragraphStyle, p.location) else { continue }
            if old == nil || !old!.isEqual(m) || abs(Double(ps.firstLineHeadIndent) - from) > 0.01 {
                let q = ps.mutableCopy() as! NSMutableParagraphStyle
                q.firstLineHeadIndent = CGFloat(from)
                marks.append((p, m, q))
            }
        }
        guard !marks.isEmpty || !breaks.isEmpty else { return }
        store.beginEditing()
        for (p, m, s) in marks {
            if let m = m { store.addAttribute(.dxMark, value: m, range: p) } else { store.removeAttribute(.dxMark, range: p) }
            if let s = s { store.addAttribute(.paragraphStyle, value: s, range: p) } else { dress(par: p) }
        }
        for (p, on) in breaks { if on { store.addAttribute(.dxBreak, value: true, range: p) } else { store.removeAttribute(.dxBreak, range: p) } }
        store.endEditing()
    }
    /// Вид следующего раздела решает, начинать ли страницу. У последнего раздела он записан в самом конце документа
    private func nextKind(after i: Int) -> String? {
        var k: String??
        store.enumerateAttribute(.dxPara, in: NSRange(location: i, length: store.length - i)) { v, _, stop in
            if let s = (v as? XBox)?.node.first("sectPr") { k = .some(s.first("type")?.val); stop.pointee = true }
        }
        if let v = k { return v }
        return book.pack.tree(book.pack.main)?.at("body/sectPr/type")?.val
    }
}
