// Формулы на слайде: место в тексте, вид, правка, и та запись, которую ждёт PowerPoint.
// В самой программе формула лежит прямо в абзаце. При записи фигура с ней оборачивается так же, как это делает PowerPoint:
// новым версиям — формула, старым — та же фигура с формулой обычным текстом.
import AppKit
import SwiftUI

enum Equation {
    static let ns14 = "http://schemas.microsoft.com/office/drawing/2010/main", mc = "http://schemas.openxmlformats.org/markup-compatibility/2006"

    /// Формула среди кусков абзаца
    static func isMath(_ n: XNode) -> Bool { n.local == "m" && n.descend("oMath") != nil }
    private static func core(_ n: XNode) -> XNode? { n.elements.first { ["oMathPara", "oMath"].contains($0.local) } }
    static func root(_ n: XNode) -> MRow { core(n).map { Formula.root($0) } ?? MRow() }
    /// Отдельной строкой, крупно и посередине
    static func alone(_ n: XNode) -> Bool { core(n)?.local == "oMathPara" }
    private static func look(_ n: XNode) -> XNode? {
        for k in n.kids { if k.local == "rPr", k.name.hasPrefix("a:") { return k }; if let r = look(k) { return r } }
        return nil
    }
    /// Размер и цвет формулы — как свойства обычных букв, без математического шрифта и наклона
    static func plain(_ n: XNode) -> XNode {
        let l = look(n)?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU")])
        l.name = "a:rPr"
        l.attrs.removeAll { ["i", "b", "u"].contains($0.k) }
        l.kids.removeAll { ["latin", "ea", "cs", "sym", "hlinkClick", "hlinkMouseOver"].contains($0.local) }
        return l
    }
    /// Свойства букв любого куска текста: слова, поля, формулы
    static func run(_ n: XNode) -> XNode? { ["rPr", "endParaRPr"].contains(n.local) ? n : (isMath(n) ? plain(n) : n.first("rPr")) }

    static func node(_ r: MRow, _ look: XNode?, alone: Bool, like old: XNode? = nil) -> XNode {
        let l = look?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU")])
        l.name = "a:rPr"
        l.attrs.removeAll { ["b", "u", "strike", "baseline", "cap", "spc"].contains($0.k) }
        l["i"] = "1"
        l.kids.removeAll { ["latin", "ea", "cs", "sym", "hlinkClick", "hlinkMouseOver", "effectLst", "extLst"].contains($0.local) }
        l.kids.append(XNode("a:latin", [(k: "typeface", v: "Cambria Math"), (k: "panose", v: "02040503050406030204"), (k: "pitchFamily", v: "18"), (k: "charset", v: "0")]))
        let c = OMML.node(r, l, alone: alone)
        if alone, let p = old.flatMap({ core($0) })?.first("oMathParaPr") { c.kids.insert(p.copy(), at: 0) }
        return XNode("a14:m", [(k: "xmlns:a14", v: ns14)], [c])
    }
    /// Размер, цвет и перенос стиля действуют на формулу; шрифт и наклон у неё всегда свои
    static func changed(_ n: XNode, _ e: RunEdit, _ size: Double) -> XNode {
        switch e {
        case .size, .grow, .color, .replace, .clear:
            let l = plain(n)
            e.apply(l, currentSize: size)
            return node(root(n), l, alone: alone(n), like: n)
        default: return n
        }
    }
    static func side(_ n: XNode) -> NSTextAlignment {
        switch core(n)?.first("oMathParaPr")?.first("jc")?["m:val"] { case "left": return .left; case "right": return .right; default: return .center }
    }
    /// Формула отдельной строкой читает сторону из своей записи, а не из абзаца
    static func sided(_ n: XNode, _ e: ParaEdit) -> XNode {
        guard case .align(let a) = e, alone(n) else { return n }
        let out = n.copy()
        guard let c = core(out) else { return n }
        c.remove("oMathParaPr")
        c.kids.insert(XNode("m:oMathParaPr", [], [XNode("m:jc", [(k: "m:val", v: ["l": "left", "r": "right"][a] ?? "center")])]), at: 0)
        return out
    }
    static func art(_ n: XNode, _ size: CGFloat, _ ink: NSColor) -> NSTextAttachment {
        let x = Formula.image(root(n), size, big: alone(n), ink: ink), a = NSTextAttachment()
        a.image = x.image
        a.bounds = CGRect(x: 0, y: -x.drop, width: x.image.size.width, height: x.image.size.height)
        return a
    }

    // MARK: Файл

    private static func holds(_ n: XNode) -> Bool { n.descend("oMath") != nil }
    private static let objects: Set<String> = ["sp", "graphicFrame", "cxnSp"]
    /// Разметка из файла: фигуры с формулами достаются из обёртки, чтобы с ними работало всё остальное
    static func unwrap(_ t: XNode) -> XNode {
        func go(_ n: XNode) {
            for (i, k) in n.kids.enumerated() {
                if k.local == "AlternateContent", let c = k.first("Choice"), c.elements.count == 1, let s = c.elements.first, objects.contains(s.local), holds(s) {
                    // Объявления с обёртки переходят на саму формулу: дальше она может переехать и без фигуры
                    let far = (k.attrs + c.attrs).filter { $0.k.hasPrefix("xmlns:") && $0.k != "xmlns:mc" }
                    s.walk { p in
                        guard p.local == "p" else { return }
                        for m in p.kids where isMath(m) { for a in far where m[a.k] == nil { m[a.k] = a.v }; if m.name.hasPrefix("a14:"), m["xmlns:a14"] == nil { m["xmlns:a14"] = ns14 } }
                    }
                    n.kids[i] = s
                } else if ["cSld", "spTree", "grpSp"].contains(k.local) { go(k) }
            }
        }
        go(t)
        return t
    }
    /// Разметка для файла. Без формул дерево возвращается как есть
    static func wrap(_ t: XNode) -> XNode {
        guard let c = t.first("cSld"), holds(c) else { return t }
        let out = t.copy()
        func words(_ n: XNode) {
            for (i, k) in n.kids.enumerated() {
                if n.local == "p", isMath(k) { n.kids[i] = XNode("a:r", [], [plain(k), XNode("a:t", [], [.textNode(MText.latex(root(k)))])]) } else { words(k) }
            }
        }
        func go(_ n: XNode) {
            for (i, k) in n.kids.enumerated() {
                if objects.contains(k.local), holds(k) {
                    let old = k.copy()
                    words(old)
                    n.kids[i] = XNode("mc:AlternateContent", [(k: "xmlns:mc", v: mc)], [XNode("mc:Choice", [(k: "xmlns:a14", v: ns14), (k: "Requires", v: "a14")], [k]), XNode("mc:Fallback", [(k: "xmlns", v: "")], [old])])
                } else if ["cSld", "spTree", "grpSp"].contains(k.local) { go(k) }
            }
        }
        go(out)
        return out
    }

    /// Единственная формула надписи, в которой больше ничего нет
    static func only(_ sp: XNode) -> (para: XNode, at: Int)? {
        guard sp.local == "sp", let b = sp.first("txBody") else { return nil }
        var found: (para: XNode, at: Int)?
        for p in b.all("p") { for (i, k) in p.kids.enumerated() where !["pPr", "endParaRPr"].contains(k.local) { if isMath(k), found == nil { found = (para: p, at: i) } else { return nil } } }
        return found
    }
}

extension TextStyle {
    /// Вид формулы в строке: один знак-рисунок того же размера и цвета, что соседние буквы
    func math(_ k: XNode, _ pPr: XNode?) -> [NSAttributedString.Key: Any] {
        var a = runAttributes(Equation.plain(k), pPr)
        for x in [NSAttributedString.Key.underlineStyle, .strikethroughStyle, .kern, .strokeWidth, .baselineOffset, .pxShadow] { a[x] = nil }
        a[.attachment] = Equation.art(k, (a[.font] as? NSFont)?.pointSize ?? 18, a[.foregroundColor] as? NSColor ?? .black)
        a[.pxRun] = XBox(k)
        return a
    }
}

extension CanvasView {
    /// Формула на этом месте набираемого текста
    func math(at i: Int) -> XNode? {
        guard let s = textView?.textStorage, i >= 0, i < s.length, let n = (s.attribute(.pxRun, at: i, effectiveRange: nil) as? XBox)?.node, Equation.isMath(n) else { return nil }
        return n
    }
    /// Двойной щелчок по формуле открывает её окно
    func openMath(_ p: NSPoint) -> Bool {
        guard let tv = textView, let l = tv.layoutManager, let c = tv.textContainer else { return false }
        let i = tv.characterIndexForInsertion(at: p)
        for k in [i, i - 1] where math(at: k) != nil {
            let r = NSRange(location: k, length: 1)
            guard l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: c).insetBy(dx: -2, dy: -2).contains(p) else { continue }
            tv.setSelectedRange(r)
            e.editFormula()
            return true
        }
        return false
    }
}

extension Editor {
    private func sole(_ t: XNode?) -> (i: Int, node: XNode)? {
        guard selection.count == 1, let i = selection.first, let k = t?.kids, i < k.count, let f = Equation.only(k[i]) else { return nil }
        return (i: i, node: f.para.kids[f.at])
    }
    /// Где стоит формула, занимающая свою строку: выбранная или та, у которой курсор
    var mathSide: NSTextAlignment? {
        var n: XNode?
        if let c = canvas, c.isEditing, let tv = c.textView {
            let ns = tv.string as NSString, r = ns.paragraphRange(for: NSRange(location: min(tv.selectedRange().location, ns.length), length: 0))
            if ns.substring(with: r).filter({ !$0.isNewline }) == "\u{FFFC}" { n = c.math(at: r.location) }
        } else { n = sole(spTree)?.node }
        return n.flatMap { Equation.alone($0) ? Equation.side($0) : nil }
    }
    func editFormula() {
        guard let win = canvas?.window, part != nil else { return }
        let text = canvas?.isEditing == true, place = canvas?.textView?.selectedRange() ?? NSRange(location: 0, length: 0)
        let old = text ? (place.length == 1 ? canvas?.math(at: place.location) : nil) : sole(spTree)?.node
        let near = text ? (canvas?.currentAttributes?[.pxRun] as? XBox).flatMap { Equation.run($0.node) } : nil
        let m = FormulaModel(old.map { Equation.root($0) } ?? MRow(), alone: old.map { Equation.alone($0) } ?? (text ? Habit.flag("formula.alone", false) : true)), w = Editor.dialog(880, 580)
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: FormulaView(m: m, done: { [weak self] in
            close()
            guard let e = self, !m.isEmpty else { return }
            if text, old == nil { Habit.set("formula.alone", m.alone) }
            let n = Equation.node(m.root, old.map { Equation.plain($0) } ?? near, alone: m.alone, like: old)
            if text, e.canvas?.isEditing == true { e.canvas?.putMath(n, place) } else if old != nil { e.swapFormula(n) } else { e.addFormula(n) }
        }, cancel: { close() }))
        win.beginSheet(w)
    }
    /// Формула в надписи, выбранной целиком
    private func swapFormula(_ n: XNode) {
        guard let p = part else { return }
        edit("Формула") {
            guard let t = deck.edit(p).at("cSld/spTree"), let s = sole(t), let f = Equation.only(t.kids[s.i]), let b = t.kids[s.i].first("txBody") else { return }
            f.para.kids[f.at] = n
            Editor.fit(Ctx(deck, p), t.kids[s.i], b)
        }
    }
    /// Новая надпись с формулой посередине слайда
    func addFormula(_ n0: XNode) {
        guard let p = part else { return }
        commit()
        let z = deck.size
        edit("Формула") {
            addShape("text", Frame(x: Double(z.width) / 2, y: Double(z.height) / 2, w: 10, h: 50))
            guard let t = deck.edit(p).at("cSld/spTree"), let i = selection.first, i < t.kids.count, let b = t.kids[i].first("txBody"), let q = b.first("p") else { return }
            let look = q.first("endParaRPr")?.copy() ?? XNode("a:rPr")
            look["sz"] = String(max(2800, look.int("sz") ?? 0))
            let n = Equation.node(Equation.root(n0), look, alone: Equation.alone(n0))
            q.kids = q.kids.filter { $0.local == "pPr" } + [n] + q.kids.filter { $0.local == "endParaRPr" }
            q.first("endParaRPr")?["sz"] = look["sz"]
            let c = Ctx(deck, p)
            Editor.fit(c, t.kids[i], b)
            if var f = c.frame(t.kids[i], p) { f.x = (Double(z.width) - f.w) / 2; f.y = (Double(z.height) - f.h) / 2; Editor.setFrame(t.kids[i], f) }
        }
    }
    /// Надпись с одной формулой тянут за угол — меняются сами знаки
    func scaleFormulas(_ was: [Int: Frame], _ now: [Int: Frame]) {
        guard let p = part, let r = renderer, let t0 = spTree, now.keys.contains(where: { $0 < t0.kids.count && Equation.only(t0.kids[$0]) != nil }) else { return }
        guard let t = deck.edit(p).at("cSld/spTree") else { return }
        for (i, f) in now where i < t.kids.count {
            guard let o = was[i], o.w > 1, o.h > 1, let x = Equation.only(t.kids[i]) else { continue }
            let kw = f.w / o.w, kh = f.h / o.h, k = abs(kw - 1) > abs(kh - 1) ? kw : kh
            guard abs(k - 1) > 0.01 else { continue }
            let n = x.para.kids[x.at], st = TextStyle(r.ctx, shape: t.kids[i], part: r.ctx.part)
            st.scale = 1
            let size = Double((st.runAttributes(Equation.plain(n), x.para.first("pPr"))[.font] as? NSFont)?.pointSize ?? 18)
            x.para.kids[x.at] = Equation.changed(n, .size((size * k * 2).rounded() / 2), size)
        }
    }
}
