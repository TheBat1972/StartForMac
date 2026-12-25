// Буквица и номера строк. Буквица в файле — отдельный абзац-рамка с одной большой буквой, как у Word;
// на листе её строка почти без высоты, а первые строки следующего абзаца отодвинуты вправо.
import AppKit
import SwiftUI

extension NSAttributedString.Key { static let dxCap = NSAttributedString.Key("dx.cap") }

final class CapBox: NSObject {
    /// Есть ли в открытых документах буквицы: пока их нет, раскладка ничего не проверяет
    static var any = false
    let lines: Int, gap: Double
    init(_ l: Int, _ g: Double) { lines = l; gap = g }
    override func isEqual(_ o: Any?) -> Bool { guard let b = o as? CapBox else { return false }; return b.lines == lines && b.gap == gap }
    override var hash: Int { lines }
    static func frame(_ pPr: XNode?) -> XNode? { pPr?.first("framePr").flatMap { ["drop", "margin"].contains($0["w:dropCap"] ?? "") ? $0 : nil } }
    /// length — длина абзаца вместе с концом: буквица — это буква, иногда с кавычкой
    static func read(_ pPr: XNode?, _ length: Int) -> CapBox? {
        guard length > 1, length <= 6, let f = frame(pPr) else { return nil }
        any = true
        return CapBox(min(10, max(2, f.int("w:lines") ?? 3)), f.tw("hSpace") ?? 0)
    }
    /// Высота строки обычного текста и то, что в ней ниже линии букв
    static func step(_ s: NSAttributedString, _ i: Int) -> (line: CGFloat, low: CGFloat) {
        let f: NSFont = s.at(.font, i) ?? NSFont.systemFont(ofSize: 11), h = f.ascender - f.descender + f.leading, st: NSParagraphStyle? = s.at(.paragraphStyle, i)
        let m = st?.minimumLineHeight ?? 0
        return (line: m > 1 ? m : h, low: f.leading - f.descender)
    }
    func width(_ s: NSAttributedString, _ p: NSRange) -> CGFloat { s.attributedSubstring(from: NSRange(location: p.location, length: p.length - 1)).size().width + 0.5 + CGFloat(gap) }
}

extension PagesView {
    /// Линия букв буквицы — от верха её строки: совпадает с линией последней из строк, которые она занимает
    func capBase(_ i: Int, _ cap: CapBox) -> CGFloat {
        let s = scene.store, z = CapBox.step(s, min(NSMaxRange(s.par(i)), s.length - 1)), up: CGFloat = CGFloat((s.at(.baselineOffset, i) as NSNumber?)?.doubleValue ?? 0)
        return z.line * CGFloat(cap.lines) - z.low + up
    }

    // MARK: Номера строк

    var numbered: Bool { (0..<sectionCount).contains { node($0)?.first("lnNumType") != nil } }
    /// Строки листа, которые идут в счёт. Таблицы и буквица не считаются
    private func rows(_ s: Sheet) -> [(char: Int, base: CGFloat, view: TextPane)] {
        var out: [(char: Int, base: CGFloat, view: TextPane)] = [], known: (NSRange, Bool)?
        let t = scene.store
        for v in s.views {
            guard let c = v.textContainer else { continue }
            var last: CGFloat = -1
            layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: c)) { f, _, _, g, _ in
                let i = self.layout.characterIndexForGlyph(at: g.location)
                // Рисунок делит строку на части — это всё ещё одна строка
                if abs(f.minY - last) < 0.5 { return }
                if let k = known, NSLocationInRange(i, k.0) { if !k.1 { return } } else {
                    let p = t.par(i), on = t.path(i).cell == nil && t.at(.dxCap, i) as CapBox? == nil && !self.scene.look(i).uncounted
                    known = (p, on)
                    if !on { return }
                }
                last = f.minY
                out.append((char: i, base: f.minY + self.layout.location(forGlyphAt: g.location).y, view: v))
            }
        }
        return out
    }
    func linesChanged() { lineSums = [:]; if numbered { for s in sheets { s.needsDisplay = true } } }
    private func way(_ i: Int) -> String { node(i)?.first("lnNumType")?["w:restart"] ?? "newPage" }
    /// Сколько строк раздела уже прошло до этого листа
    private func before(_ s: Sheet, _ sec: Int) -> Int {
        guard s.index > 0, sheets.indices.contains(s.index - 1), way(sec) != "newPage" else { return 0 }
        let key = "\(s.index)|\(sec)"
        if let n = lineSums[key] { return n }
        var n = 0
        for k in 0..<s.index {
            for r in rows(sheets[k]) { let q = section(r.char); if q == sec || (way(sec) == "continuous" && q < sec && node(q)?.first("lnNumType") != nil) { n += 1 } }
        }
        lineSums[key] = n
        return n
    }
    func drawLines(_ s: Sheet) {
        guard numbered else { return }
        var counts: [Int: Int] = [:], n = 0, was = -1
        let look = scene.book.base(nil), font = Fonts.font(look.font, min(12, look.size), bold: false, italic: false), a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        for r in rows(s) {
            let sec = section(r.char)
            guard let k = node(sec)?.first("lnNumType") else { continue }
            if sec != was {
                if way(sec) != "continuous" || was < 0 { n = counts[sec] ?? before(s, sec) }
                was = sec
            }
            n += 1; counts[sec] = n
            let shown = n + (k.int("w:start") ?? 0), by = max(1, k.int("w:countBy") ?? 1)
            guard shown % by == 0 else { continue }
            let t = String(shown) as NSString, w = t.size(withAttributes: a).width, far = CGFloat(k.tw("distance") ?? (s.views.count > 1 ? 9 : 18))
            t.draw(at: NSPoint(x: max(2, r.view.frame.minX - far - w), y: r.view.frame.minY + r.base - font.ascender), withAttributes: a)
        }
    }
}

extension Editor {
    /// Буквица и абзац, к которому она относится, если курсор в одном из них
    private var capPair: (cap: NSRange, text: NSRange)? {
        guard home, store.length > 1 else { return nil }
        let p = store.par(sel.location)
        if store.at(.dxCap, p.location) as CapBox? != nil { return (cap: p, text: store.par(NSMaxRange(p))) }
        guard p.location > 0, store.at(.dxCap, p.location - 1) as CapBox? != nil else { return nil }
        return (cap: store.par(p.location - 1), text: p)
    }
    var capLines: Int { capPair.flatMap { store.at(.dxCap, $0.cap.location) as CapBox? }?.lines ?? 0 }
    /// lines = 0 — убрать
    func dropCap(_ lines: Int) {
        closeHead(); unpick(); goHome()
        if capPair != nil { if lines == capLines { return } }
        let u = undo, was = tracking
        tracking = false
        u?.beginUndoGrouping(); defer { tracking = was; u?.endUndoGrouping(); u?.setActionName(T("Буквица")); pages.flowAll(); update() }
        if capPair != nil { joinCap() }
        if lines > 0 { makeCap(lines) }
        // Отступ перед абзацем переходит к буквице или возвращается
        now.dress(capPair.map { NSUnionRange($0.cap, $0.text) } ?? store.par(sel.location))
    }
    /// Буква возвращается в свой абзац
    private func joinCap() {
        guard let c = capPair else { return }
        let word = (store.string as NSString).substring(with: NSRange(location: c.cap.location, length: c.cap.length - 1))
        var a = store.attributes(at: c.text.location, effectiveRange: nil)
        for k in [NSAttributedString.Key.dxMarks, .dxObj, .dxSrc, .dxBreak, .dxFloat, .dxMark, .dxCap, .attachment] { a[k] = nil }
        if c.text.length == 1 { a[.dxIn] = nil }
        replace(c.cap, NSAttributedString(string: word, attributes: a), "Буквица")
        let at = c.cap.location
        para("Буквица", NSRange(location: at, length: 0)) { n, _ in
            // Красная строка, убранная ради буквицы, возвращается
            guard let i = n.first("ind"), i["w:firstLine"] == "0" else { return }
            i["w:firstLine"] = nil
            if i.attrs.isEmpty { n.remove("ind") }
        }
        pane?.setSelectedRange(NSRange(location: at + (word as NSString).length, length: 0))
    }
    private func makeCap(_ lines: Int) {
        let p = store.par(sel.location), t = store.string as NSString
        // Сама буква и кавычка или тире перед ней
        var n = 0
        while n < min(3, p.length - 1), let c = UnicodeScalar(t.character(at: p.location + n)), !CharacterSet.alphanumerics.contains(c) { n += 1 }
        n += 1
        guard store.path(p.location).cell == nil, p.length > n + 1, now.look(p.location).num == nil, store.at(.dxObj, p.location + n - 1) as OBox? == nil, let last = UnicodeScalar(t.character(at: p.location + n - 1)), CharacterSet.alphanumerics.contains(last) else {
            say(T("Поставьте курсор в обычный абзац, который начинается с буквы")); return
        }
        let head = NSRange(location: p.location, length: n), own = (store.at(.dxPara, p.location) as XBox?)?.node, z = CapBox.step(store, p.location)
        let run = (store.at(.dxRun, NSMaxRange(head) - 1) as XBox?)?.node, look = book.run(run, book.base(own))
        // Буква занимает высоту от верха прописных первой строки до линии букв последней
        let one = Fonts.font(look.font, 100, bold: look.bold, italic: look.italic).capHeight / 100
        let size = Double((z.line * CGFloat(lines - 1) + (store.at(.font, p.location) as NSFont? ?? look.nsFont).capHeight) / max(0.3, one))
        let half = String(Int((size * 2).rounded())), big = run?.copy() ?? XNode("w:rPr")
        big.set(W("sz", half), "sz", Order.run); big.set(W("szCs", half), "szCs", Order.run)
        big.set(W("position", String(-Int((size * 0.115).rounded()))), "position", Order.run)
        let box = W("pPr"), exact = String(Int((Double(z.line) * Double(lines) * 20).rounded()))
        if let s = own?.first("pStyle") { box.kids.append(s.copy()) }
        box.kids.append(W("keepNext"))
        box.kids.append(W("framePr", nil, [("dropCap", "drop"), ("lines", String(lines)), ("wrap", "around"), ("vAnchor", "text"), ("hAnchor", "text")]))
        box.kids.append(W("spacing", nil, [("before", "0"), ("after", "0"), ("line", exact), ("lineRule", "exact")]))
        box.kids.append(W("ind", nil, [("firstLine", "0")]))
        let first = now.look(p.location).first
        let a: [NSAttributedString.Key: Any] = [.dxRun: XBox(big), .dxPara: XBox(box), .dxPath: store.path(p.location)]
        guard replace(head, NSAttributedString(string: t.substring(with: head) + "\n", attributes: a), "Буквица") else { return }
        let rest = p.location + n + 1
        if first != 0 {
            para("Буквица", NSRange(location: rest, length: 0)) { n, _ in
                let i = n.first("ind")?.copy() ?? W("ind")
                i["w:hanging"] = nil; i["w:firstLine"] = "0"
                n.set(i, "ind", Order.para)
            }
        }
        pane?.setSelectedRange(NSRange(location: rest, length: 0))
    }
    /// Забой в начале абзаца с буквицей возвращает букву на место, а не склеивает рамку с текстом
    func backCap() -> Bool {
        guard let c = capPair, sel.length == 0, sel.location == c.text.location else { return false }
        dropCap(0)
        return true
    }
    /// Абзац перестал быть буквицей (букву стёрли или дописали текст): рамка с него снимается
    static func freed(_ b: XBox, _ length: Int) -> XBox {
        guard length == 1 || length > 6, CapBox.frame(b.node) != nil else { return b }
        let n = b.node.copy()
        for k in ["framePr", "spacing", "keepNext"] { n.remove(k) }
        return XBox(n)
    }

    // MARK: Номера строк

    /// nil — номеров нет; иначе когда счёт начинается заново: newPage, newSection, continuous
    var lineCount: (restart: String, by: Int)? { lastSection?.first("lnNumType").map { (restart: $0["w:restart"] ?? "newPage", by: $0.int("w:countBy") ?? 1) } }
    func setLines(_ restart: String?, by: Int? = nil) {
        let step = by ?? lineCount?.by ?? 1
        section("Номера строк") { n in n.set(restart.map { W("lnNumType", nil, [("countBy", String(step)), ("restart", $0)]) }, "lnNumType", Order.sect) }
        pages.linesChanged(); restyled()
    }
    var uncounted: Bool { now.look(store.par(sel.location).location).uncounted }
    func setUncounted(_ on: Bool) { para("Номера строк") { n, _ in n.set(on ? W("suppressLineNumbers") : W("suppressLineNumbers", "0"), "suppressLineNumbers", Order.para) }; pages.linesChanged() }
}

struct CapDrop: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        let now = e.capLines
        Drop(icon: "textformat.size", text: T("Буквица"), help: T("Большая первая буква абзаца, вокруг которой идёт текст"), tint: Tint.pink) {
            DropTitle(T("Высота буквицы"))
            ForEach(2..<6, id: \.self) { n in
                DropRow(title: n < 5 ? Tf("%@ строки", String(n)) : Tf("%@ строк", String(n)), tint: Tint.pink, action: { e.dropCap(n) }) { Text("Б").font(.system(size: 9 + CGFloat(n) * 2.4, weight: now == n ? .bold : .regular, design: .serif)).frame(width: 26, height: 24) }
            }
            DropRow(title: T("Без буквицы"), action: { e.dropCap(0) }) { Sym("nosign").frame(width: 26) }
        }
    }
}

struct LinesGroup: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    private func row(_ t: String, _ k: String?, _ icon: String) -> some View {
        DropRow(title: T(t), tint: Tint.steel, action: { e.setLines(k) }) { Sym(e.lineCount?.restart == k ? "checkmark" : icon).frame(width: 22) }
    }
    var body: some View {
        let now = e.lineCount
        Group2(title: T("Номера строк")) {
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: "list.number", text: T("Нумеровать"), help: T("Номера строк на левом поле"), tint: Tint.steel) {
                    row("На каждой странице заново", "newPage", "doc")
                    row("В каждом разделе заново", "newSection", "rectangle.split.1x2")
                    row("Подряд до конца", "continuous", "arrow.down")
                    row("Без номеров", nil, "nosign")
                }
                Drop(icon: "number", text: T("Показывать"), help: T("Какие номера печатать"), tint: Tint.steel) {
                    ForEach([1, 5, 10], id: \.self) { n in DropRow(title: n == 1 ? T("Каждый номер") : Tf("Каждый %@-й", String(n)), tint: Tint.steel, action: { e.setLines(now?.restart ?? "newPage", by: n) }) { Sym(now?.by == n ? "checkmark" : "number").frame(width: 22) } }
                }.disabled(now == nil)
                Small(icon: "nosign", help: T("Строки абзаца с курсором в счёт не идут"), on: now != nil && e.uncounted, text: T("Не в этом абзаце"), tint: Tint.gray) { e.setUncounted(!e.uncounted) }.disabled(now == nil)
            }
        }
    }
}
