// Таблицы. Устройство (строки, ячейки, их свойства) хранится отдельно от текста, а каждый абзац помнит свою ячейку.
// Готовая таблица не меняется: любая правка строит новую, поэтому отмена работает сама.
import AppKit

/// Таблица рисуется и размечается здесь, а не системой: та двигала края столбцов в каждой строке по-своему,
/// если толщина рамок у ячеек разная, а строки, где одна ячейка выше других, рассыпались.
/// Высота строк считается заранее (GridLay), поэтому каждая ячейка сразу встаёт на своё место, и двигать её потом не надо
final class CellGrid: NSTextTable {
    weak var owner: DTable?
    override func rect(for b: NSTextTableBlock, layoutAt p: NSPoint, in r: NSRect, textContainer c: NSTextContainer, characterRange k: NSRange) -> NSRect {
        var q = super.rect(for: b, layoutAt: p, in: r, textContainer: c, characterRange: k)
        guard let x = b as? CellBlock else { return q }
        q.origin.x = r.minX + x.left + x.near; q.size.width = max(4, x.wide - x.near - x.far)
        if let l = c.layoutManager as? PageLayout, let g = l.grid(self, k.location) { q.origin.y = g.enter(x, p.y, c) }
        return q
    }
    override func boundsRect(for b: NSTextTableBlock, contentRect f: NSRect, in r: NSRect, textContainer c: NSTextContainer, characterRange k: NSRange) -> NSRect {
        var q = super.boundsRect(for: b, contentRect: f, in: r, textContainer: c, characterRange: k)
        guard let x = b as? CellBlock else { return q }
        q.origin.x = r.minX + x.left; q.size.width = x.wide
        if let l = c.layoutManager as? PageLayout, let g = l.grid(self, k.location), let y = g.leave(x, f, c) { q.origin.y = y.top; q.size.height = max(1, y.low - y.top) }
        return q
    }
    override func drawBackground(for b: NSTextTableBlock, withFrame f: NSRect, in v: NSView?, characterRange k: NSRange, layoutManager l: NSLayoutManager) {
        guard let x = b as? CellBlock else { return }
        if let s = x.shade { s.ns.setFill(); f.fill() }
        // Наружные линии целиком внутри таблицы: за её краем начинается поле, и половина линии обрезалась бы
        func half(_ s: String) -> CGFloat { CGFloat(x.rims[s]?.width ?? 0) / 2 }
        let a = f.minX - (x.first ? 0 : half("left")), z = f.maxX + (x.last ? 0 : half("right"))
        for (s, e) in x.rims where e.width > 0 {
            let h = CGFloat(e.width) / 2
            switch s {
            case "top": line(e, NSPoint(x: a, y: f.minY + h), NSPoint(x: z, y: f.minY + h))
            case "bottom": line(e, NSPoint(x: a, y: f.maxY - h), NSPoint(x: z, y: f.maxY - h))
            case "left": let q = f.minX + (x.first ? h : 0); line(e, NSPoint(x: q, y: f.minY), NSPoint(x: q, y: f.maxY))
            case "right": let q = f.maxX - (x.last ? h : 0); line(e, NSPoint(x: q, y: f.minY), NSPoint(x: q, y: f.maxY))
            default: break
            }
        }
    }
    private func line(_ e: Rim, _ a: NSPoint, _ b: NSPoint) {
        let p = NSBezierPath(), w = CGFloat(e.width)
        e.color.ns.setStroke()
        p.move(to: a); p.line(to: b)
        p.lineWidth = w
        if e.kind.hasPrefix("dash") { p.setLineDash([w * 4 + 1, w * 2 + 1], count: 2, phase: 0) } else if e.kind.hasPrefix("dot") { p.setLineDash([w, w * 1.5], count: 2, phase: 0) }
        p.stroke()
    }
}
final class CellBlock: NSTextTableBlock {
    var left: CGFloat = 0, wide: CGFloat = 0, near: CGFloat = 0, far: CGFloat = 0      // от края таблицы; ширина ячейки; отступы текста слева и справа
    var up: CGFloat = 0, down: CGFloat = 0, sink = 0                                // отступы сверху и снизу; 0 — текст у верха ячейки, 1 — посередине, 2 — у низа
    var first = false, last = false
    var shade: RGBA?, rims: [String: Rim] = [:]
}

/// Высоты строк таблицы и места, куда они встали. Свой набор у каждой раскладки: на листах, в надписи, в колонтитуле
final class GridLay {
    weak var grid: CellGrid?
    var beat = -1, epoch = -1
    private var rows: [CGFloat] = [], text: [ObjectIdentifier: CGFloat] = [:], hollow: [Bool] = []      // высоты строк; высота текста ячеек; строки, где все ячейки закрыты объединением
    private var spots: [Int: (box: ObjectIdentifier, top: CGFloat, low: CGFloat)] = [:]
    private var known: [ObjectIdentifier: (text: NSAttributedString, wide: CGFloat, high: CGFloat)] = [:]
    init(_ g: CellGrid) { grid = g }

    /// at — любой знак таблицы
    func measure(_ t: DTable, _ s: NSTextStorage, _ at: Int) {
        rows = [CGFloat](repeating: 0, count: t.rows.count)
        hollow = t.rows.map { r in r.cells.allSatisfy { $0.covered } }
        text = [:]
        guard at < s.length, let d = s.path(at).cells.firstIndex(where: { $0.table === t }) else { return }
        func mine(_ i: Int) -> DCell? { let c = s.path(i).cells; return c.count > d && c[d].table === t ? c[d] : nil }
        var a = s.par(at).location
        while a > 0, mine(a - 1) != nil { a = s.par(a - 1).location }
        var fresh: [ObjectIdentifier: (text: NSAttributedString, wide: CGFloat, high: CGFloat)] = [:], tall: [(cell: DCell, need: CGFloat)] = []
        while a < s.length, let c = mine(a) {
            var e = NSMaxRange(s.par(a))
            while e < s.length, mine(e) === c { e = NSMaxRange(s.par(e)) }
            let r = NSRange(location: a, length: e - a), id = ObjectIdentifier(c)
            a = e
            guard let st: NSParagraphStyle = s.at(.paragraphStyle, r.location), st.textBlocks.count > d, let b = st.textBlocks[d] as? CellBlock else { continue }
            let wide = max(4, b.wide - b.near - b.far), piece = s.attributedSubstring(from: r)
            let high: CGFloat
            if let k = known[id], k.wide == wide, k.text.isEqual(to: piece) { high = k.high } else { high = Gauge.height(piece, wide, d + 1) }
            fresh[id] = (text: piece, wide: wide, high: high)
            text[id] = high
            let need = high + b.up + b.down, y = c.row.index
            guard rows.indices.contains(y) else { continue }
            if c.tall > 1 { tall.append((cell: c, need: need)) } else { rows[y] = max(rows[y], need) }
        }
        known = fresh
        for (y, r) in t.rows.enumerated() {
            if let h = r.props?.first("trHeight")?.tw("val") { rows[y] = max(rows[y], CGFloat(h)) }
            rows[y] = max(rows[y], 4)
        }
        // Объединённой по вертикали ячейке не хватает места — растёт последняя из её строк
        for x in tall {
            let y = x.cell.row.index, z = min(rows.count, y + x.cell.tall)
            let have = rows[y..<z].reduce(0, +)
            if x.need > have { rows[z - 1] += x.need - have }
        }
    }
    private func span(_ b: CellBlock) -> CGFloat {
        let y = b.startingRow, z = min(rows.count, y + max(1, b.rowSpan))
        return y < z ? rows[y..<z].reduce(0, +) : 0
    }
    /// Верх строки на этом листе. now — где раскладка остановилась
    private func top(_ b: CellBlock, _ now: CGFloat, _ box: NSTextContainer) -> CGFloat {
        let y = b.startingRow, id = ObjectIdentifier(box)
        var i = y - 1, more: CGFloat = 0
        while i >= 0, hollow[i] { more += rows[i]; i -= 1 }
        if i >= 0 {
            // Прошлая строка осталась на другом листе — эта первая на своём
            guard let s = spots[i], s.box == id else { return 0 }
            return s.low + more
        }
        // Первая строка таблицы: её место задаёт первая ячейка, остальные встают вровень
        if let c = grid?.owner?.rows[y].cells.first(where: { !$0.covered }), c.col != b.startingColumn, let s = spots[y], s.box == id { return s.top }
        return now + more
    }
    /// Откуда начинать текст ячейки
    func enter(_ b: CellBlock, _ now: CGFloat, _ box: NSTextContainer) -> CGFloat {
        let y = b.startingRow
        guard rows.indices.contains(y) else { return now }
        var t = top(b, now, box)
        let room = box.size.height, h = rows[y], whole = h <= room
        // Строка не помещается в остаток листа — уходит на следующий вся. Делится только та, что выше целого листа
        if whole, t > 0.5, t + h > room + 0.5 { t = room }
        let id = ObjectIdentifier(box)
        if let s = spots[y], s.box == id, abs(s.top - t) < 0.5, !whole { spots[y] = (box: id, top: t, low: s.low) } else { spots[y] = (box: id, top: t, low: t + (whole ? h : 0)) }
        return t + b.up + (whole ? sag(b) : 0)
    }
    /// На сколько текст опущен внутри ячейки: посередине или у нижнего края
    private func sag(_ b: CellBlock) -> CGFloat {
        guard b.sink > 0, let c = grid?.owner?.rows[b.startingRow].cells.first(where: { $0.col == b.startingColumn }), let k = text[ObjectIdentifier(c)] else { return 0 }
        let free = max(0, span(b) - b.up - b.down - k)
        return b.sink == 1 ? free / 2 : free
    }
    /// Стоит ли текст ячейки там, где должен. y — верх её первой строки
    func right(_ b: CellBlock, _ y: CGFloat, _ slack: CGFloat, _ box: NSTextContainer) -> Bool {
        guard rows.indices.contains(b.startingRow), rows[b.startingRow] <= box.size.height else { return true }
        guard let s = spots[b.startingRow], s.box == ObjectIdentifier(box) else { return false }
        let want = s.top + b.up + sag(b)
        return y > want - 1.5 && y < want + slack + 1.5
    }
    /// Занятое ячейкой место, когда её текст уже разложен. f — где стоит текст
    func leave(_ b: CellBlock, _ f: NSRect, _ box: NSTextContainer) -> (top: CGFloat, low: CGFloat)? {
        let y = b.startingRow, id = ObjectIdentifier(box)
        guard rows.indices.contains(y), let s = spots[y] else { return nil }
        if rows[y] <= box.size.height, s.box == id { return (top: s.top, low: s.top + span(b)) }
        // Строка выше листа: сколько получилось, столько и занято
        let t = s.box == id ? min(s.top, f.minY) : 0, low = min(box.size.height, f.maxY + b.down)
        spots[y] = (box: id, top: t, low: max(low, s.box == id ? s.low : 0))
        return (top: t, low: low)
    }
}

/// Мерка: раскладывает текст одной ячейки отдельно и говорит, какой он высоты
enum Gauge {
    private static let caps = Caps()
    /// outer — сколько наружных таблиц с текста снять
    static func height(_ x: NSAttributedString, _ wide: CGFloat, _ outer: Int) -> CGFloat {
        let m = NSMutableAttributedString(attributedString: x)
        var jobs: [(NSRange, NSParagraphStyle)] = [], lift: CGFloat = 0
        m.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: m.length)) { v, r, _ in
            guard let p = v as? NSParagraphStyle, let q = p.mutableCopy() as? NSMutableParagraphStyle else { return }
            q.textBlocks = Array(p.textBlocks.dropFirst(outer))
            jobs.append((r, q))
            // Вверху окошка система отступ перед абзацем не делает, а в ячейке делает
            if r.location == 0, q.textBlocks.isEmpty { lift = p.paragraphSpacingBefore }
        }
        for (r, q) in jobs { m.addAttribute(.paragraphStyle, value: q, range: r) }
        let s = NSTextStorage(attributedString: m), l = PageLayout(), box = Column(size: NSSize(width: wide, height: 1_000_000))
        l.delegate = caps; l.usesFontLeading = true; l.allowsNonContiguousLayout = false
        box.lineFragmentPadding = 0
        l.addTextContainer(box); s.addLayoutManager(l)
        l.ensureLayout(for: box)
        var low: CGFloat = 0
        l.enumerateLineFragments(forGlyphRange: l.glyphRange(for: box)) { f, _, _, _, _ in low = max(low, f.maxY) }
        // Вложенная таблица кончается своей рамкой, а не последней строкой текста
        m.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: m.length)) { v, r, _ in
            guard let b = (v as? NSParagraphStyle)?.textBlocks.first else { return }
            low = max(low, l.boundsRect(for: b, glyphRange: l.glyphRange(forCharacterRange: r, actualCharacterRange: nil)).maxY)
        }
        s.removeLayoutManager(l)
        return low + lift
    }
}

extension PageLayout {
    /// Мерки таблицы: считаются один раз, пока текст не изменился
    func grid(_ g: CellGrid, _ at: Int) -> GridLay? {
        guard let t = g.owner, let s = textStorage, at < s.length else { return nil }
        let id = ObjectIdentifier(g)
        let l: GridLay
        if let k = lays[id], k.grid === g { l = k } else {
            l = GridLay(g)
            if lays.count > 300 { lays = lays.filter { $0.value.grid != nil } }
            lays[id] = l
        }
        if l.beat != beat || l.epoch != DCell.epoch { l.beat = beat; l.epoch = DCell.epoch; l.measure(t, s, at) }
        return l
    }
}

final class DTable {
    let shell: XNode                       // w:tbl без строк
    private(set) var rows: [DRow] = []
    let widths: [Double]                   // ширина столбцов в пунктах
    let ns = CellGrid()
    var props: XNode? { shell.first("tblPr") }

    /// Ширина столбцов, когда сетки в файле нет или она пустая: по содержимому, как подбирает Word
    static func fit(_ cells: [(col: Int, span: Int, node: XNode)], _ count: Int, _ tblPr: XNode?, _ room: Double, _ b: Book) -> [Double] {
        var least = [Double](repeating: 12, count: count), most = [Double](repeating: 12, count: count), wide: [(col: Int, span: Int, a: Double, z: Double)] = []
        let m = tblPr?.first("tblCellMar"), pad = (m?.first("left")?.tw("w") ?? 5.4) + (m?.first("right")?.tw("w") ?? 5.4) + 3
        var known: [String: Double] = [:]
        func size(_ s: String, _ f: NSFont) -> Double {
            let k = "\(f.fontName)|\(f.pointSize)|\(s)"
            if let w = known[k] { return w }
            let w = Double((s as NSString).size(withAttributes: [.font: f]).width); known[k] = w; return w
        }
        for c in cells where c.col < count {
            var a = 8.0, z = 8.0
            for p in c.node.all("p") {
                let base = b.base(p.first("pPr"))
                var line = 0.0
                for r in p.all("r") {
                    let f = b.run(r.first("rPr"), base).nsFont, t = r.all("t").map { $0.innerText }.joined()
                    line += size(t, f)
                    for w in t.split(whereSeparator: { $0 == " " || $0 == "-" }) { a = max(a, size(String(w), f)) }
                }
                z = max(z, line)
            }
            let w = c.node.first("tcPr")?.first("tcW")
            if w?["w:type"] == "dxa", let v = w?.tw("w"), v > 1 { z = max(a, v - pad) }
            if c.span == 1 { least[c.col] = max(least[c.col], a + pad); most[c.col] = max(most[c.col], z + pad) } else { wide.append((col: c.col, span: min(c.span, count - c.col), a: a + pad, z: z + pad)) }
        }
        for x in wide {
            let r = x.col..<(x.col + x.span), la = least[r].reduce(0, +), lz = most[r].reduce(0, +)
            for i in r { if x.a > la { least[i] += (x.a - la) / Double(x.span) }; if x.z > lz { most[i] += (x.z - lz) / Double(x.span) } }
        }
        let q = tblPr?.first("tblW"), low = least.reduce(0, +), high = most.reduce(0, +)
        var full = min(room, high)
        if q?["w:type"] == "dxa", let v = q?.tw("w"), v > 1 { full = min(room * 1.2, v) } else if q?["w:type"] == "pct", let v = q?.dbl("w:w"), v > 1 { full = room * v / 5000 }
        if full <= low { return least.map { $0 * full / max(1, low) } }
        if high <= full { return most.map { $0 * full / max(1, high) } }
        let k = (full - low) / max(0.1, high - low)
        return zip(least, most).map { $0 + ($1 - $0) * k }
    }

    init(shell: XNode, rows r: [DRow], room: Double, wide: [Double]? = nil) {
        self.shell = shell
        var w = shell.first("tblGrid")?.all("gridCol").map { $0.tw("w") ?? 0 } ?? []
        let count = max(1, r.map { $0.cells.reduce($0.skip) { $0 + $1.span } }.max() ?? 1)
        if w.count < count || w.contains(where: { $0 < 0.04 }) { if let k = wide, k.count >= count { w = k } else { w = Array(repeating: room / Double(count), count: count) } }
        widths = w
        rows = r
        for (y, x) in r.enumerated() {
            x.table = self; x.index = y
            var c = x.skip
            for k in x.cells { k.row = x; k.col = c; c += k.span }
        }
        // Объединённые по вертикали: первая ячейка занимает и строки под ней
        for (y, x) in r.enumerated() {
            for k in x.cells where !k.covered {
                var n = 1
                while y + n < r.count, let d = r[y + n].cells.first(where: { $0.col == k.col }), d.covered { n += 1 }
                k.tall = n
            }
        }
        ns.owner = self
        ns.numberOfColumns = w.count
        ns.layoutAlgorithm = .fixedLayoutAlgorithm
        ns.collapsesBorders = true
        ns.hidesEmptyCells = false
        ns.setContentWidth(CGFloat(w.reduce(0, +)), type: .absoluteValueType)
    }
    /// Ячейка, которая занимает это место сетки, с учётом объединённых
    func cell(_ y: Int, _ x: Int) -> DCell? {
        guard rows.indices.contains(y), x >= 0 else { return nil }
        var i = y
        while i >= 0 {
            guard let c = rows[i].cells.first(where: { $0.col <= x && x < $0.col + $0.span }) else { return nil }
            if !c.covered { return c }
            i -= 1
        }
        return nil
    }
    func inset(_ room: Double) -> Double {
        switch props?.first("jc")?.val { case "center": return max(0, (room - widths.reduce(0, +)) / 2); case "right", "end": return max(0, room - widths.reduce(0, +)); default: return max(0, props?.first("tblInd")?.tw("w") ?? 0) }
    }
}

final class DRow {
    let attrs: [(k: String, v: String)], head: [XNode]       // head — свойства строки
    let cells: [DCell]
    weak var table: DTable?
    var index = 0
    var skip: Int { props?.first("gridBefore")?.int("w:val") ?? 0 }
    var props: XNode? { head.first { $0.local == "trPr" } }
    init(_ a: [(k: String, v: String)], _ h: [XNode], _ c: [DCell]) { attrs = a; head = h; cells = c }
}

final class DCell {
    let attrs: [(k: String, v: String)], props: XNode?, cover: XNode?      // cover — ячейка, закрытая объединением: хранится как была
    var row: DRow!, col = 0, tall = 1
    private var owner: DTable?              // держит таблицу в памяти, пока жив хоть один её абзац
    private var made: CellBlock?, seen: CellLook?, age = 0
    /// Растёт, когда меняются стили или цвета документа: готовый вид ячеек больше не годится
    static var epoch = 0
    private func fresh() { if age != DCell.epoch { age = DCell.epoch; made = nil; seen = nil } }
    private func look(_ b: Book) -> CellLook { fresh(); if let s = seen { return s }; let l = CellLook(self, b); seen = l; return l }
    /// Рамки с учётом соседей: у общего края одна линия — толще, а при равных темнее
    private func rims(_ b: Book) -> [String: Rim] {
        var out = look(b).edges
        func dark(_ e: Rim) -> Double { 0.3 * e.color.r + 0.59 * e.color.g + 0.11 * e.color.b }
        func meet(_ s: String, _ other: DCell?, _ back: String) {
            guard let c = other, c !== self, let e = c.look(b).edges[back], e.width > 0 else { return }
            if let m = out[s], m.width > e.width || (m.width == e.width && dark(m) <= dark(e)) { return }
            out[s] = e
        }
        let t = table, y = row.index
        for i in y..<(y + tall) { meet("left", t.cell(i, col - 1), "right"); meet("right", t.cell(i, col + span), "left") }
        for i in col..<(col + span) { if y > 0 { meet("top", t.cell(y - 1, i), "bottom") }; meet("bottom", t.cell(y + tall, i), "top") }
        return out
    }
    var covered: Bool { cover != nil }
    var span: Int { max(1, props?.first("gridSpan")?.int("w:val") ?? 1) }
    var table: DTable { owner ?? row.table! }
    init(_ a: [(k: String, v: String)], _ p: XNode?, cover: XNode? = nil) { attrs = a; props = p; self.cover = cover }
    func hold(_ t: DTable) { owner = t }
    var width: Double { table.widths[min(col, table.widths.count - 1)..<min(col + span, table.widths.count)].reduce(0, +) }

    func block(_ b: Book, _ room: Double) -> NSTextTableBlock {
        fresh()
        if let m = made { return m }
        let t = table, l = look(b), rims = self.rims(b)
        let k = CellBlock(table: t.ns, startingRow: row.index, rowSpan: tall, startingColumn: col, columnSpan: span)
        var w = width
        for (side, e) in [("top", NSRectEdge.minY), ("left", .minX), ("bottom", .maxY), ("right", .maxX)] {
            let pad = l.pads[side] ?? 0
            k.setWidth(CGFloat(pad), type: .absoluteValueType, for: .padding, edge: e)
            if let x = rims[side], x.width > 0 {
                k.setWidth(CGFloat(x.width), type: .absoluteValueType, for: .border, edge: e)
                k.setBorderColor(x.color.ns, for: e)
                if e == .minX || e == .maxX { w -= x.width / 2 }
            }
            if e == .minX || e == .maxX { w -= pad }
        }
        k.setContentWidth(CGFloat(max(4, w)), type: .absoluteValueType)
        if col == 0 { let i = t.inset(room); if i > 0 { k.setWidth(CGFloat(i), type: .absoluteValueType, for: .margin, edge: .minX) } }
        if let c = l.shade { k.backgroundColor = c.ns }
        k.first = col == 0; k.last = col + span >= t.widths.count
        func side(_ s: String) -> CGFloat { let e = rims[s]?.width ?? 0, whole = s == "left" ? k.first : k.last; return CGFloat((l.pads[s] ?? 0) + (whole ? e : e / 2)) }
        func edge(_ s: String, _ whole: Bool) -> CGFloat { let e = rims[s]?.width ?? 0; return CGFloat((l.pads[s] ?? 0) + (whole ? e : e / 2)) }
        k.up = edge("top", row.index == 0); k.down = edge("bottom", row.index + tall >= t.rows.count)
        k.shade = l.shade; k.rims = rims; k.near = side("left"); k.far = side("right"); k.wide = CGFloat(max(4, width))
        k.left = CGFloat(t.inset(room) + t.widths[0..<min(col, t.widths.count)].reduce(0, +))
        switch props?.first("vAlign")?.val { case "center": k.sink = 1; case "bottom": k.sink = 2; default: k.sink = 0 }
        k.verticalAlignment = .topAlignment          // место текста в ячейке считает GridLay
        made = k
        return k
    }
}

/// Вид ячейки: стиль таблицы, особые строки и столбцы, свои рамки и заливка
struct CellLook {
    var shade: RGBA?, edges: [String: Rim] = [:], pads: [String: Double] = ["left": 5.4, "right": 5.4, "top": 0, "bottom": 0], paras: [XNode] = [], runs: [XNode] = []

    init(_ c: DCell, _ b: Book) {
        let t = c.table, r = c.row!, rows = t.rows.count, cols = t.widths.count, look = t.props?.first("tblLook")
        let styles = b.chain(t.props?.first("tblStyle")?.val)
        func on(_ k: String, _ bit: Int) -> Bool {
            if let v = look?["w:" + k] { return v == "1" || v == "true" }
            return Int(look?.val ?? "04A0", radix: 16).map { $0 & bit != 0 } ?? false
        }
        func pad(_ m: XNode?) { for (k, l) in [("left", ["left", "start"]), ("right", ["right", "end"]), ("top", ["top"]), ("bottom", ["bottom"])] { for n in l { if let v = m?.first(n)?.tw("w") { pads[k] = v } } } }
        func fill(_ s: XNode?) { if let n = s, let c = b.tone(n, "themeFill", "themeFill") { shade = c } else if let f = s?["w:fill"] { shade = f == "auto" ? nil : RGBA(hex: f) } }
        let top = r.index == 0, low = r.index + c.tall >= rows, left = c.col == 0, right = c.col + c.span >= cols
        /// Рамки таблицы: снаружи — свои стороны, внутри — внутренние линии
        func table(_ x: XNode?) {
            guard let x = x else { return }
            for (k, out, n) in [("top", top, "insideH"), ("bottom", low, "insideH"), ("left", left, "insideV"), ("right", right, "insideV")] {
                let names = out ? (k == "left" ? ["left", "start"] : (k == "right" ? ["right", "end"] : [k])) : [n]
                for m in names { if let e = x.first(m) { edges[k] = Rim(e) } }
            }
        }
        func own(_ x: XNode?) { for (k, l) in [("left", ["left", "start"]), ("right", ["right", "end"]), ("top", ["top"]), ("bottom", ["bottom"])] { for n in l { if let e = x?.first(n) { edges[k] = Rim(e) } } } }
        for s in styles {
            table(s.at("tblPr/tblBorders")); pad(s.at("tblPr/tblCellMar")); fill(s.at("tcPr/shd"))
            if let p = s.first("pPr") { paras.append(p) }
            if let p = s.first("rPr") { runs.append(p) }
        }
        var kinds: [String] = []
        let head = on("firstRow", 0x20), y = r.index - (head ? 1 : 0), x = c.col - (on("firstColumn", 0x80) ? 1 : 0)
        if !on("noVBand", 0x400), x >= 0 { kinds.append(x % 2 == 0 ? "band1Vert" : "band2Vert") }
        if !on("noHBand", 0x200), y >= 0 { kinds.append(y % 2 == 0 ? "band1Horz" : "band2Horz") }
        if on("firstColumn", 0x80), left { kinds.append("firstCol") }
        if on("lastColumn", 0x100), right { kinds.append("lastCol") }
        if head, top { kinds.append("firstRow") }
        if on("lastRow", 0x40), low, rows > 1 { kinds.append("lastRow") }
        for k in kinds { for s in styles { for n in s.all("tblStylePr") where n["w:type"] == k {
            own(n.at("tcPr/tcBorders")); fill(n.at("tcPr/shd"))
            if let p = n.first("pPr") { paras.append(p) }
            if let p = n.first("rPr") { runs.append(p) }
        } } }
        table(t.props?.first("tblBorders")); pad(t.props?.first("tblCellMar"))
        if let e = r.head.first(where: { $0.local == "tblPrEx" }) { table(e.first("tblBorders")); pad(e.first("tblCellMar")) }
        own(c.props?.first("tcBorders")); pad(c.props?.first("tcMar")); fill(c.props?.first("shd"))
    }
}
