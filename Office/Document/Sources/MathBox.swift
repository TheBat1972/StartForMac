// Формула как объект: её берут мышью и ставят в любое место листа, текст её обтекает, углы меняют размер букв.
// Свободных формул в Word нет, поэтому в файле это надпись без рамки и заливки, в которой одна формула.
import AppKit

extension FBox {
    /// Формула, стоящая на листе сама по себе. nil — обычная надпись или рисунок
    var math: XNode? {
        guard let s = note?.story.store, s.length == 2, let o: OBox = s.at(.dxObj, 0), o.formula, Figure.wsp(node)?.first("cNvSpPr")?.flag("txBox") == true else { return nil }
        return o.node
    }
}

extension Editor {
    /// Выбранная на листе формула
    var mathSpot: FSpot? { guard let s = spot ?? noteSpot, s.box.math != nil else { return nil }; return s }

    private static func mathPara(_ m: XNode) -> XNode {
        var n = m.copy()
        if !Formula.alone(n) { n = XNode("m:oMathPara", [(k: "xmlns:m", v: OMML.ns)], [n]) }
        n.remove("oMathParaPr")
        n.kids.insert(XNode("m:oMathParaPr", [], [XNode("m:jc", [(k: "m:val", v: "center")])]), at: 0)
        let gap = W("spacing", nil, [("before", "0"), ("after", "0"), ("line", "240"), ("lineRule", "auto")])
        let pPr = XNode("w:pPr", [], [gap, W("ind", nil, [("left", "0"), ("right", "0"), ("firstLine", "0")]), W("jc", "center")])
        return XNode("w:p", [], [pPr, n])
    }
    private static func mathRoom(_ m: XNode, _ size: Double) -> NSSize {
        let z = Formula.attachment(m, size, big: true).bounds.size
        return NSSize(width: z.width + 4, height: z.height + 2)
    }

    /// Формула выходит из строки и становится объектом на листе
    func mathFromLine() -> Int? {
        guard home, let o = formula, let v = formulaSpot, let sheet = v.view.superview as? Sheet else { NSSound.beep(); return nil }
        let i = sel.location, size = formulaSize, m = Formula.size(o.node) == nil ? Formula.resized(o.node, size) : o.node.copy()
        let r = v.rect.offsetBy(dx: v.view.frame.minX, dy: v.view.frame.minY), z = Editor.mathRoom(m, size), w = Double(z.width), h = Double(z.height)
        let f = Frame(x: Double(r.midX) - w / 2, y: Double(r.midY) - h / 2, w: w, h: h)
        let off = XNode("a:off", [(k: "x", v: "0"), (k: "y", v: "0")]), ext = XNode("a:ext", [(k: "cx", v: String(emu(w))), (k: "cy", v: String(emu(h)))])
        let look = XNode("wps:spPr", [], [XNode("a:xfrm", [], [off, ext]), Shapes.geometry("rect"), XNode("a:noFill"), XNode("a:ln", [], [XNode("a:noFill")])])
        let n = Figure.node(FBox.fresh(), look, w, h, line: false)
        guard let shape = Figure.wsp(n) else { return nil }
        shape.first("cNvSpPr")?["txBox"] = "1"
        shape.remove("bodyPr")
        shape.kids.append(XNode("wps:txbx", [], [XNode("w:txbxContent", [], [Editor.mathPara(m)])]))
        // Ширину Word подбирает сам: его буквы могут оказаться чуть шире наших
        let b = XNode("wps:bodyPr", [(k: "rot", v: "0"), (k: "vert", v: "horz"), (k: "wrap", v: "none"), (k: "lIns", v: "0"), (k: "tIns", v: "0"), (k: "rIns", v: "0"), (k: "bIns", v: "0"), (k: "anchor", v: "ctr"), (k: "anchorCtr", v: "0")])
        NoteLook.fit(b, true)
        shape.kids.append(b)
        let u = undo
        u?.beginUndoGrouping()
        replace(NSRange(location: i, length: 1), NSAttributedString(), "Обтекание")
        let x = settle(n, f, sheet.index, like: nil, wrap: true)
        swapBoxes("Обтекание", [], [x])
        if let s = pages.spots.first(where: { $0.box.uid == x.0.uid }) { land("Обтекание", s, sheet: sheet.index, rect: NSRect(x: f.x, y: f.y, width: f.w, height: f.h), angle: 0) }
        u?.endUndoGrouping()
        pick(x.0.uid)
        return x.0.uid
    }
    /// Другая запись или другой размер букв у формулы на листе. body — где её теперь держат, nil — левый верхний угол на месте
    func reshape(_ s: FSpot, _ m: XNode, _ size: Double, _ body: NSRect?, _ name: String) {
        guard !s.place.locked else { NSSound.beep(); return }
        let n = s.box.node.copy(), z = Editor.mathRoom(m, size)
        guard let c = Figure.wsp(n)?.first("txbx")?.first("txbxContent") else { return }
        c.kids = [Editor.mathPara(m)]
        n.first("AlternateContent")?.remove("Fallback")
        var p = s.box.place
        if let r = body {
            if p.hAlign == nil { p.x += Double(r.midX - z.width / 2 - s.rect.minX) }
            if p.vAlign == nil { p.y += Double(r.midY - z.height / 2 - s.rect.minY) }
        }
        p.w = Double(z.width); p.h = Double(z.height)
        p.write(n)
        swapBoxes(name, [], [(FBox.made(n, book, scene.part, uid: s.box.uid, page: s.box.page), s.par)])
        pick(s.box.uid)
    }
    /// Углы потянули: формула рисуется буквами другого размера
    func scaleMath(_ k: Double, _ body: NSRect?) {
        guard let s = mathSpot, let m = s.box.math else { return }
        let v = min(max((formulaSize * k * 2).rounded() / 2, 1), 1000)
        reshape(s, Formula.resized(m, v), v, body, "Размер формулы")
    }
    /// Обратно в текст: в пустом абзаце — отдельной строкой, среди слов — в строке
    func mathToLine(_ s: FSpot) {
        guard let m = s.box.math, !s.place.locked else { NSSound.beep(); return }
        let at = lineSpot(s), size = Formula.size(m) ?? 12, u = undo
        u?.beginUndoGrouping()
        put(floats(s.par).filter { $0.uid != s.box.uid }, s.par, "Обтекание")
        picked = nil
        goHome()
        focusText()
        pane?.setSelectedRange(NSRange(location: at, length: 0))
        let r = sel
        var n = m.copy()
        if store.par(r.location).length > 1, Formula.alone(n), n.all("oMath").count == 1, let one = n.first("oMath")?.copy() { one["xmlns:m"] = OMML.ns; n = one }
        put(piece("\u{FFFC}", [.dxObj: OBox(n), .attachment: Formula.attachment(n, size)]), "Обтекание")
        u?.endUndoGrouping()
        pane?.setSelectedRange(NSRange(location: r.location, length: 1))
        toText(typed: true)
        update()
    }
}
