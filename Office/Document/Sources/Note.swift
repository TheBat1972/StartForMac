// Надпись: кусок текста, который ведёт себя как объект. У него есть слой, поворот, обтекание, заливка и рамка, а внутри — обычный текст
// со своим окошком. Текст внутри любой фигуры устроен так же. В файле это w:txbxContent внутри фигуры, как у Word.
import AppKit

/// Как текст стоит внутри фигуры
struct NoteLook: Equatable {
    var left = 7.2, top = 3.6, right = 7.2, bottom = 3.6
    var turn = 0.0                                     // 0, 90 — сверху вниз, 270 — снизу вверх
    var hold = "t", auto = false                       // к какому краю прижат; размер следует за текстом
    init() {}
    init(_ n: XNode) {
        guard let b = Figure.wsp(n)?.first("bodyPr") else { return }
        func v(_ k: String, _ d: Double) -> Double { b.dbl(k).map { $0 / 12700 } ?? d }
        left = v("lIns", 7.2); top = v("tIns", 3.6); right = v("rIns", 7.2); bottom = v("bIns", 3.6)
        switch b["vert"] ?? "horz" { case "vert", "eaVert": turn = 90; case "vert270": turn = 270; default: turn = 0 }
        hold = b["anchor"] ?? "t"; auto = b.first("spAutoFit") != nil
    }
    /// Место под текст внутри фигуры
    func room(_ spPr: XNode?, _ w: Double, _ h: Double) -> CGRect {
        let r = Geometry.of(spPr, w, h).text
        return R(Double(r.minX) + left, Double(r.minY) + top, max(4, Double(r.width) - left - right), max(4, Double(r.height) - top - bottom))
    }
    func across(_ r: CGRect) -> Double { Double(turn == 0 ? r.width : r.height) }
    func along(_ r: CGRect) -> Double { Double(turn == 0 ? r.height : r.width) }
    /// Середина и размер текста (до поворота) внутри фигуры
    func spot(_ r: CGRect, _ thick: Double) -> (c: CGPoint, size: NSSize) {
        let all = along(r), t = min(thick, all), gap = hold == "ctr" ? (all - t) / 2 : (hold == "b" ? all - t : 0), size = NSSize(width: across(r), height: t)
        switch turn {
        case 90: return (c: P(Double(r.maxX) - gap - t / 2, Double(r.midY)), size: size)
        case 270: return (c: P(Double(r.minX) + gap + t / 2, Double(r.midY)), size: size)
        default: return (c: P(Double(r.midX), Double(r.minY) + gap + t / 2), size: size)
        }
    }
    static func fit(_ b: XNode, _ on: Bool) {
        for k in ["noAutofit", "normAutofit", "spAutoFit"] { b.remove(k) }
        b.insert(XNode(on ? "a:spAutoFit" : "a:noAutofit"), before: ["scene3d", "sp3d", "flatTx", "extLst"])
    }
}

extension FBox {
    static func words(_ n: XNode) -> XNode? { Figure.fits(n) ? Figure.wsp(n)?.first("txbx")?.first("txbxContent") : nil }
    /// Объект из записи файла. Текст внутри фигуры сразу получает своё окошко
    static func made(_ n: XNode, _ b: Book, _ part: String, uid: Int? = nil, page: Int? = nil) -> FBox {
        FBox(n, uid: uid, page: page, note: words(n).map { TBox(note: $0, b, part) })
    }
    /// Запись для файла: с тем текстом и размером, что сейчас на экране. Нетронутая возвращается дословно
    var output: XNode {
        guard let t = note, t.stamp > 0 else { return node }
        let n = node.copy()
        guard let w = Figure.wsp(n), let c = w.first("txbx")?.first("txbxContent") else { return node }
        c.kids = Writer(t.story.store).write()
        if t.grown, let b = w.first("bodyPr") { NoteLook.fit(b, true) }
        // Запасная запись для программ до 2010 года устарела вместе с текстом
        n.first("AlternateContent")?.remove("Fallback")
        var p = place
        if t.now.width > 0 { p.w = Double(t.now.width); p.h = Double(t.now.height) }
        p.write(n)
        return n
    }
}

extension PagesView {
    /// Текст раскладывается по ширине фигуры, а фигура, если так велено, растёт вслед за ним
    func fitNote(_ b: FBox, _ q: inout Place) {
        guard let t = b.note else { return }
        let look = b.look, pr = Figure.wsp(b.node)?.first("spPr"), held = hold?.uid == b.uid
        let r = look.room(pr, q.w, q.h), all = look.along(r)
        t.wide = max(8, look.across(r))
        t.fit()
        let thick = Double(t.size.height)
        if t.stamp > 0, !look.auto, !held, thick > all + 0.5 { t.grown = true }          // набранное не должно пропадать за краем
        if look.auto || t.grown {
            let want = t.stamp == 0 || held ? (thick > all + 2 ? thick : all) : thick
            // У круга или облака текст занимает только часть высоты
            let part = look.turn == 0 ? Double(Geometry.of(pr, q.w, q.h).text.height) / max(1, q.h) : Double(Geometry.of(pr, q.w, q.h).text.width) / max(1, q.w)
            let more = (want - all) / max(0.2, part)
            if look.turn == 0 { q.h = max(6, q.h + more) } else { q.w = max(6, q.w + more) }
        }
        t.now = CGSize(width: q.w, height: q.h)
    }
    /// Окошко с текстом встаёт внутрь фигуры и поворачивается вместе с ней
    func seat(_ s: FSpot, _ t: TBox, _ z: Double) {
        let p = t.pane(editor), k = s.box.look, r = k.room(Figure.wsp(s.box.node)?.first("spPr"), Double(s.rect.width), Double(s.rect.height)), q = k.spot(r, Double(t.size.height))
        let a = s.place.angle * .pi / 180, dx = Double(q.c.x) - Double(s.rect.width) / 2, dy = Double(q.c.y) - Double(s.rect.height) / 2
        let c = P(Double(s.rect.midX) + dx * cos(a) - dy * sin(a), Double(s.rect.midY) + dx * sin(a) + dy * cos(a))
        let turn = (s.place.angle + k.turn).truncatingRemainder(dividingBy: 360), sheet = sheets[s.sheet]
        let new = p.superview !== sheet
        if new { sheet.addSubview(p) }
        let key = "\(c.x) \(c.y) \(q.size.width) \(q.size.height) \(turn)"
        if new || p.seated != key {
            p.seated = key
            p.frameCenterRotation = 0
            p.frame = NSRect(x: c.x - q.size.width / 2, y: c.y - q.size.height / 2, width: q.size.width, height: q.size.height)
            if abs(turn) > 0.01 {
                // В какую сторону система считает углы на перевёрнутом листе, проверяется по углу окошка
                p.frameCenterRotation = CGFloat(turn)
                let b = turn * .pi / 180, w = -Double(q.size.width) / 2, h = -Double(q.size.height) / 2
                let want = P(Double(c.x) + w * cos(b) - h * sin(b), Double(c.y) + w * sin(b) + h * cos(b)), got = p.convert(NSPoint(x: p.bounds.minX, y: p.bounds.minY), to: sheet)
                if hypot(want.x - got.x, want.y - got.y) > 1 { p.frameCenterRotation = CGFloat(-turn) }
            }
            p.needsDisplay = true
        }
        p.alphaValue = editor.head == nil ? 1 : 0.45
        if new || p.level != z { p.level = z; sheet.arrange() }
    }
    /// В печать и PDF
    func drawNote(_ cg: CGContext, _ s: FSpot) {
        guard let t = s.box.note else { return }
        cg.saveGState()
        cg.concatenate(Frame(s.rect, s.place).transform(flip: false))
        cg.translateBy(x: s.rect.minX, y: s.rect.minY)
        t.draw(cg, s.box.look, Figure.wsp(s.box.node)?.first("spPr"), Double(s.rect.width), Double(s.rect.height))
        cg.restoreGState()
    }
}

extension TBox {
    /// Текст внутри фигуры размером w×h
    func draw(_ cg: CGContext, _ k: NoteLook, _ spPr: XNode?, _ w: Double, _ h: Double) {
        let q = k.spot(k.room(spPr, w, h), Double(size.height))
        cg.saveGState()
        cg.translateBy(x: q.c.x, y: q.c.y)
        cg.rotate(by: CGFloat(k.turn * .pi / 180))
        cg.translateBy(x: -q.size.width / 2, y: -q.size.height / 2)
        cg.clip(to: CGRect(x: -1, y: -1, width: q.size.width + 2, height: q.size.height + 2))
        draw(at: .zero)
        cg.restoreGState()
    }
}

/// Для ленты
struct NoteState: Equatable { var turn = 0.0, hold = "t", auto = false }

extension Editor {
    /// Надпись, внутри которой курсор
    var noteSpot: FSpot? { guard head == nil, let b = last?.box, b.isNote else { return nil }; return pages.spots.first { $0.box.note === b } }
    /// К чему относятся настройки: выбранный объект или надпись, в которой пишут
    var aim: FSpot? { spot ?? (pictureBox == nil ? noteSpot : nil) }
    /// Надпись выбрана целиком: шрифт и цвет меняются у всего её текста
    var wholeNote: Bool { picked != nil && spot?.box.note != nil }

    /// Курсор встаёт внутрь надписи
    func enterNote(_ uid: Int) {
        guard let t = pages.spots.first(where: { $0.box.uid == uid })?.box.note else { return }
        if picked != nil { picked = nil }
        let p = t.pane(self)
        last = p
        p.window?.makeFirstResponder(p)
        p.setSelectedRange(NSRange(location: max(0, t.story.store.length - 1), length: 0))
        toText(typed: true)
        update()
    }
    private static func paragraph(_ ink: String?, center: Bool) -> XNode {
        let r = ink.map { XNode("w:rPr", [], [W("color", $0)]) }
        var k: [XNode] = []
        if center { k.append(W("jc", "center")) }
        if let x = r { k.append(x) }
        return XNode("w:p", [], k.isEmpty ? [] : [XNode("w:pPr", [], k)])
    }
    func addNote(_ f: Frame, _ sheet: Int) {
        let n = Figure.node(FBox.fresh(), Figure.fresh("note", f.w, f.h), f.w, f.h, line: false), small = abs(f.w - 170) < 0.01 && abs(f.h - 40) < 0.01
        guard let w = Figure.wsp(n) else { return }
        w.first("cNvSpPr")?["txBox"] = "1"
        write(w, Editor.paragraph(nil, center: false), hold: "t", auto: small)
        let b = settle(n, f, sheet, like: nil, wrap: true)
        let u = undo
        u?.beginUndoGrouping()
        swapBoxes("Надпись", [], [b])
        picked = b.0.uid
        if let s = spot, s.solid { land("Надпись", s, sheet: s.sheet, rect: NSRect(x: f.x, y: f.y, width: f.w, height: f.h), angle: 0) }
        u?.endUndoGrouping()
        enterNote(b.0.uid)
    }
    private func write(_ w: XNode, _ p: XNode, hold: String, auto: Bool) {
        w.remove("txbx"); w.remove("bodyPr")
        w.kids.append(XNode("wps:txbx", [], [XNode("w:txbxContent", [], [p])]))
        let b = XNode("wps:bodyPr", [(k: "rot", v: "0"), (k: "vert", v: "horz"), (k: "wrap", v: "square"), (k: "lIns", v: "91440"), (k: "tIns", v: "45720"), (k: "rIns", v: "91440"), (k: "bIns", v: "45720"), (k: "anchor", v: hold), (k: "anchorCtr", v: "0")])
        NoteLook.fit(b, auto)
        w.kids.append(b)
    }
    /// Можно ли писать внутри выбранной фигуры
    var writable: Bool { guard let s = spot, s.box.shape, s.box.math == nil, !s.place.locked else { return false }; return s.box.note != nil || state.figure != "line" }
    /// Двойной щелчок или набор на выбранной фигуре: текст пишется внутри неё
    func writeInto() {
        guard writable, let s = spot else { NSSound.beep(); return }
        if s.box.note == nil {
            let n = s.box.node.copy()
            guard let w = Figure.wsp(n) else { return }
            // Буквы видны на любой заливке
            let back = Figure(n, book)?.fill, dark = back.map { (0.3 * $0.r + 0.59 * $0.g + 0.11 * $0.b) * $0.a + 1 - $0.a < 0.6 } ?? false
            write(w, Editor.paragraph(dark ? "FFFFFF" : nil, center: true), hold: "ctr", auto: false)
            n.first("AlternateContent")?.remove("Fallback")
            swapBoxes("Текст в фигуре", [], [(FBox.made(n, book, scene.part, uid: s.box.uid, page: s.box.page), s.par)])
        }
        enterNote(s.box.uid)
    }

    // MARK: Настройка

    private func body(_ name: String, _ f: (XNode, inout Place) -> Void) {
        guard let s = aim, let t = s.box.note, !s.place.locked else { NSSound.beep(); return }
        t.stamp += 1
        setFloat(name, s) { n, p in
            n.first("AlternateContent")?.remove("Fallback")
            guard let w = Figure.wsp(n) else { return }
            let b = w.ensure("wps:bodyPr")
            p.w = Double(s.rect.width); p.h = Double(s.rect.height)
            f(b, &p)
        }
    }
    func noteTurn(_ a: Double) {
        guard let s = aim, s.box.look.turn != a else { return }
        let swap = (s.box.look.turn == 0) != (a == 0)
        body("Направление текста") { b, p in
            b["vert"] = a == 90 ? "vert" : (a == 270 ? "vert270" : "horz")
            // Лежачая надпись становится стоячей вокруг той же середины
            if swap { let d = (p.w - p.h) / 2; if p.hAlign == nil { p.x += d }; if p.vAlign == nil { p.y -= d }; Swift.swap(&p.w, &p.h) }
        }
    }
    func noteHold(_ k: String) { body("Положение текста") { b, _ in b["anchor"] = k } }
    func noteAuto(_ on: Bool) {
        guard let t = aim?.box.note else { return }
        t.grown = false
        body("Размер надписи") { b, _ in NoteLook.fit(b, on) }
    }
    func notePad(_ mm: Double) { body("Поля надписи") { b, _ in for k in ["lIns", "tIns", "rIns", "bIns"] { b[k] = String(emu(mm * 72 / 25.4)) } } }
}
