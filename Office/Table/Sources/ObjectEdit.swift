// Действия с картинками, фигурами, надписями и формулами поверх ячеек.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Editor {
    /// Ставит объект на лист. f — место в пунктах листа. Вызывается внутри правки
    private func put(_ s: Sheet, _ kind: Art.Kind, _ part: String, _ inner: XNode, _ f: CGRect) -> Int? {
        guard let g = grid else { return nil }
        _ = book.drawingHome(s)
        let p = g.peg(sheet: CGPoint(x: max(0, f.minX) / 0.75, y: max(0, f.minY) / 0.75))
        func at(_ k: String, _ v: Int) -> XNode { XNode("xdr:" + k, [], [.textNode(String(v))]) }
        let from = XNode("xdr:from", [], [at("col", p.c), at("colOff", p.dx), at("row", p.r), at("rowOff", p.dy)])
        let ext = XNode("xdr:ext", [(k: "cx", v: String(max(1, emu(Double(f.width))))), (k: "cy", v: String(max(1, emu(Double(f.height)))))])
        let n = XNode.make("<xdr:oneCellAnchor \(Book.drawNS)/>")
        n.kids = [from, ext, inner, XNode("xdr:clientData")]
        let a = Art(n, kind, part, nil)
        s.d.arts.append(a); s.d.touchArts()
        return a.id
    }
    private func nextID(_ s: Sheet) -> Int { 2 + s.d.arts.reduce(0) { max($0, $1.anchor.descend("cNvPr")?.int("id") ?? 0) } }
    /// Место посередине того, что видно
    private func middle(_ w: Double, _ h: Double, _ at: CGPoint?) -> CGRect {
        if let p = at { return CGRect(x: max(0, Double(p.x) * 0.75 - w / 2), y: max(0, Double(p.y) * 0.75 - h / 2), width: w, height: h) }
        let v = grid?.seen ?? CGRect(x: 0, y: 0, width: 600, height: 400)
        return CGRect(x: max(0, Double(v.midX) * 0.75 - w / 2), y: max(0, Double(v.midY) * 0.75 - h / 2), width: w, height: h)
    }

    // MARK: Картинки

    func choosePicture() {
        guard let w = grid?.window else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true
        p.beginSheetModal(for: w) { [weak self] r in if r == .OK { for u in p.urls { self?.insertPicture(u) } } }
    }
    @discardableResult func insertPicture(_ u: URL, at: CGPoint? = nil) -> Bool {
        guard let d = try? Data(contentsOf: u) else { note = T("Не удалось прочитать файл"); NSSound.beep(); return false }
        return insertPicture(d, u.pathExtension.lowercased(), alt: u.deletingPathExtension().lastPathComponent, at: at)
    }
    /// side — наибольшая сторона в точках. Без неё — настоящий размер, но не больше видимой части листа
    @discardableResult func insertPicture(_ d0: Data, _ ext0: String, side: Double? = nil, alt: String = "", at: CGPoint? = nil) -> Bool {
        var d = d0, ext = ext0 == "jpg" ? "jpeg" : ext0
        guard let i = NSImage(data: d), i.size.width > 0, i.size.height > 0 else { note = T("Это не картинка"); NSSound.beep(); return false }
        // Excel понимает не всё, что открывает Mac: остальное переводится в PNG
        if !["png", "jpeg", "gif", "tiff", "tif", "bmp"].contains(ext) {
            guard let t = i.tiffRepresentation, let r = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { NSSound.beep(); return false }
            d = r; ext = "png"
        }
        let v = grid?.seen ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        var w = Double(i.size.width), h = Double(i.size.height)
        let k = side.map { $0 / max(w, h) } ?? min(1, Double(v.width) * 0.75 * 0.6 / w, Double(v.height) * 0.75 * 0.6 / h)
        w *= k; h *= k
        let s = sheet, f = middle(w, h, at)
        var id: Int?
        edit("Рисунок") {
            let part = book.pack.addImage(d, ext), home = book.drawingHome(s), rid = book.pack.addRel(home, kind: "image", target: part), n = nextID(s)
            let x = XNode.make("<xdr:pic \(Book.drawNS)><xdr:nvPicPr><xdr:cNvPr id=\"\(n)\" name=\"Picture \(n - 1)\"/><xdr:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></xdr:cNvPicPr></xdr:nvPicPr><xdr:blipFill><a:blip r:embed=\"\(rid)\"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill><xdr:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(emu(w))\" cy=\"\(emu(h))\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic>")
            if !alt.isEmpty { x.descend("cNvPr")?["descr"] = alt }
            id = put(s, .picture, part, x, f)
        }
        many = []; pickArt(id); focusGrid()
        return id != nil
    }
    /// Новый размер в точках листа, угол остаётся на месте
    func resize(_ w: Double, _ h: Double) {
        guard let a = art, let g = grid else { return }
        let r = g.home(a), u = Art.unit
        placeArt(a.id, a.from, g.peg(sheet: CGPoint(x: Double(r.minX) + w, y: Double(r.minY) + h)), Int(w * u), Int(h * u))
    }

    // MARK: Фигуры

    /// Нарисованная мышью фигура
    func addFigure(_ id: String, _ f: Frame) {
        let s = sheet, line = Shapes.line(id) != nil, note = id == "note"
        var made: Int?
        edit(line ? "Линия" : (note ? "Надпись" : "Фигура")) {
            let n = nextID(s), p = Figure.fresh(id, f.w, f.h), x: XNode
            if let q = p.first("xfrm") { if f.flipH { q["flipH"] = "1" }; if f.flipV { q["flipV"] = "1" } }
            if line {
                x = XNode.make("<xdr:cxnSp \(Book.drawNS) macro=\"\"><xdr:nvCxnSpPr><xdr:cNvPr id=\"\(n)\" name=\"Line \(n - 1)\"/><xdr:cNvCxnSpPr/></xdr:nvCxnSpPr></xdr:cxnSp>")
                x.kids.append(p)
            } else {
                x = XNode.make("<xdr:sp \(Book.drawNS) macro=\"\" textlink=\"\"><xdr:nvSpPr><xdr:cNvPr id=\"\(n)\" name=\"\(note ? "TextBox" : "Shape") \(n - 1)\"/><xdr:cNvSpPr\(note ? " txBox=\"1\"" : "")/></xdr:nvSpPr></xdr:sp>")
                let l = XNode("a:rPr", [(k: "lang", v: "ru-RU"), (k: "sz", v: "1100")], [Figure.paint(.theme(note || Geometry.openShapes.contains(id) ? "tx1" : "bg1", mod: 100, off: 0))])
                x.kids += [p, ShapeText.body("", l, note ? "l" : "ctr", note ? "t" : "ctr")]
            }
            made = put(s, .shape, "", x, f.rect)
        }
        many = []; pickArt(made); focusGrid()
        if note, let i = made { grid?.writeShape(i) }
    }
    /// Правка выбранной фигуры: f получает копию её разметки
    func figure(_ name: String, _ f: (XNode) -> Void) {
        let s = sheet
        guard let k = s.d.arts.firstIndex(where: { $0.id == artID }), s.d.arts[k].kind == .shape || s.d.arts[k].kind == .picture else { NSSound.beep(); return }
        let n = s.d.arts[k].anchor.copy()
        guard let x = Figure.node(n) ?? n.first("pic") else { return }
        f(x)
        // У формулы есть вторая запись для старых версий: она составляется заново
        if let alt = n.first("AlternateContent"), Equation.sole(x) != nil, let i = n.kids.firstIndex(where: { $0 === alt }) { n.kids[i] = Equation.wrap(x) }
        edit(name) { s.d.arts[k].anchor = n; s.d.touchArts() }
    }
    var figureNode: XNode? { art.flatMap { Figure.node($0.anchor) } }
    private var habit: String { guard let x = figureNode else { return "shape." }; return x.local == "cxnSp" ? "line." : (x.descend("cNvSpPr")?.flag("txBox") == true ? "note." : "shape.") }
    private func ln(_ p: XNode) -> XNode { p.ensure("a:ln", before: Array(Figure.afterFill.dropFirst())) }
    func figureFill(_ c: ColorSpec?) {
        Habit.set(habit == "note." ? "note.fill" : "shape.fill", c)
        figure("Заливка фигуры") { x in guard let p = x.first("spPr") else { return }; for k in Figure.fills { p.remove(k) }; p.insert(c.map { Figure.paint($0) } ?? XNode("a:noFill"), before: Figure.afterFill) }
    }
    func figureLine(_ c: ColorSpec?) {
        Habit.set(habit + "line", c)
        figure("Контур фигуры") { x in guard let p = x.first("spPr") else { return }; let l = self.ln(p); for k in Figure.fills { l.remove(k) }; l.kids.insert(c.map { Figure.paint($0) } ?? XNode("a:noFill"), at: 0) }
    }
    func figureWidth(_ v: Double) { Habit.set(habit + "wide", v); figure("Толщина контура") { x in if let p = x.first("spPr") { self.ln(p)["w"] = String(emu(v)) } } }
    func figureDash(_ k: String) {
        Habit.set(habit + "dash", k as String?)
        figure("Вид линии") { x in
            guard let p = x.first("spPr") else { return }
            let l = self.ln(p)
            l.remove("prstDash"); l.remove("custDash")
            if k != "solid" { l.insert(XNode("a:prstDash", [(k: "val", v: k)]), before: ["round", "bevel", "miter", "headEnd", "tailEnd", "extLst"]) }
        }
    }
    func figureArrows(_ head: Bool, _ tail: Bool) {
        figure("Стрелки") { x in
            guard let p = x.first("spPr") else { return }
            let l = self.ln(p)
            l.remove("headEnd"); l.remove("tailEnd")
            if head { l.insert(XNode("a:headEnd", [(k: "type", v: "triangle")]), before: ["extLst"]) }
            if tail { l.insert(XNode("a:tailEnd", [(k: "type", v: "triangle")]), before: ["extLst"]) }
        }
    }
    func changeFigure(_ id: String) {
        figure("Изменить фигуру") { x in
            guard let p = x.first("spPr") else { return }
            let at = p.kids.firstIndex { ["prstGeom", "custGeom"].contains($0.local) } ?? min(1, p.kids.count)
            p.remove("prstGeom"); p.remove("custGeom")
            p.kids.insert(Shapes.geometry(id), at: min(at, p.kids.count))
        }
    }
    /// Поворот на угол и отражение
    func turnArt(_ by: Double, flipH: Bool = false, flipV: Bool = false) {
        guard let a = art, let g = grid else { return }
        let r = g.home(a), old = a.spin(Frame(x: 0, y: 0, w: 1, h: 1)).rot
        var now = (old + by).truncatingRemainder(dividingBy: 360)
        if now < 0 { now += 360 }
        together("Повернуть") {
            figure("Повернуть") { x in
                guard let p = x.first("spPr") else { return }
                let q = p.first("xfrm") ?? { let n = XNode("a:xfrm", [], [XNode("a:off", [(k: "x", v: "0"), (k: "y", v: "0")]), XNode("a:ext", [(k: "cx", v: "0"), (k: "cy", v: "0")])]); p.kids.insert(n, at: 0); return n }()
                q["rot"] = now == 0 ? nil : String(Int(now * 60000))
                if flipH { q["flipH"] = q.flag("flipH") == true ? nil : "1" }
                if flipV { q["flipV"] = q.flag("flipV") == true ? nil : "1" }
            }
            // Лёжа и стоя Excel записывает место по-разному: у повёрнутой набок стороны меняются местами
            if Art.sideways(old) != Art.sideways(now) {
                let u = CGFloat(Art.unit), b = NSRect(x: max(0, r.midX - r.height / 2), y: max(0, r.midY - r.width / 2), width: r.height, height: r.width)
                placeArt(a.id, g.peg(sheet: b.origin), g.peg(sheet: CGPoint(x: b.maxX, y: b.maxY)), Int(b.width * u), Int(b.height * u))
            }
        }
    }

    // MARK: Текст фигуры

    func setShapeText(_ id: Int, _ t: String) {
        guard let x = sheet.d.arts.first(where: { $0.id == id }).flatMap({ Figure.node($0.anchor) }), ShapeText.plain(x) != t else { return }
        pickArt(id)
        figure("Текст фигуры") { x in
            let old = x.first("txBody"), n = ShapeText.body(t, ShapeText.look(x), old?.first("p")?.first("pPr")?["algn"] ?? "l", old?.first("bodyPr")?["anchor"] ?? "t")
            if let b = old?.first("bodyPr") { n.remove("bodyPr"); n.kids.insert(b.copy(), at: 0) }
            x.remove("txBody"); x.kids.append(n)
        }
    }
    /// Вид букв всего текста фигуры
    func shapeFont(_ name: String, _ f: (XNode) -> Void) {
        figure(name) { x in
            guard let b = x.first("txBody") else { return }
            b.walk { n in
                if n.local == "r", n.first("rPr") == nil, n.name.hasPrefix("a:") { n.kids.insert(XNode("a:rPr", [(k: "lang", v: "ru-RU")]), at: 0) }
                if n.local == "endParaRPr" || (n.local == "rPr" && n.name.hasPrefix("a:")) { f(n) }
            }
        }
    }
    func shapeSide(_ k: String) { figure("Выравнивание") { x in for p in x.first("txBody")?.all("p") ?? [] { let q = p.first("pPr") ?? { let n = XNode("a:pPr"); p.kids.insert(n, at: 0); return n }(); q["algn"] = k } } }
    func shapeAnchor(_ k: String) { figure("Выравнивание") { x in x.first("txBody")?.first("bodyPr")?["anchor"] = k } }

    // MARK: Формула

    /// Новая формула или та, что в выбранной надписи
    func editEquation() {
        guard let win = grid?.window else { return }
        if let g = grid, g.editor != nil, !g.finish() { return }
        let old = Equation.sole(figureNode), m = FormulaModel(old.map { Equation.root($0) } ?? MRow(), alone: true)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 580), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: FormulaView(m: m, done: { [weak self] in
            close()
            guard let e = self, !m.isEmpty else { return }
            e.putEquation(m.root, old)
        }, cancel: { close() }))
        win.beginSheet(w)
    }
    private func putEquation(_ r: MRow, _ old: XNode?) {
        let look = old.map { Equation.plain($0) } ?? XNode("a:rPr", [(k: "lang", v: "ru-RU"), (k: "sz", v: "1600")], [Figure.paint(.theme("tx1", mod: 100, off: 0))])
        let m = Equation.node(r, look, alone: true), z = Maths.image(r, CGFloat((look.dbl("sz") ?? 1600) / 100), big: true).image.size, w = Double(z.width) + 16, h = Double(z.height) + 10
        if old != nil {
            together("Формула") {
                figure("Формула") { x in for p in x.first("txBody")?.all("p") ?? [] { for (i, k) in p.kids.enumerated() where Equation.isMath(k) { p.kids[i] = m } } }
                resize(w / 0.75, h / 0.75)
            }
            return
        }
        let s = sheet
        var made: Int?
        edit("Формула") {
            let n = nextID(s)
            let x = XNode.make("<xdr:sp \(Book.drawNS) macro=\"\" textlink=\"\"><xdr:nvSpPr><xdr:cNvPr id=\"\(n)\" name=\"TextBox \(n - 1)\"/><xdr:cNvSpPr txBox=\"1\"/></xdr:nvSpPr><xdr:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(emu(w))\" cy=\"\(emu(h))\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></xdr:spPr><xdr:txBody><a:bodyPr vertOverflow=\"clip\" horzOverflow=\"clip\" wrap=\"none\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" rtlCol=\"0\" anchor=\"ctr\"/><a:lstStyle/><a:p/></xdr:txBody></xdr:sp>")
            x.first("txBody")?.first("p")?.kids = [m]
            made = put(s, .shape, "", Equation.wrap(x), middle(w, h, nil))
        }
        many = []; pickArt(made); focusGrid()
    }
}

/// Поле для текста прямо в фигуре
final class ShapeWriter: NSTextView {
    var done: ((String?) -> Void)?
    private func finish() { let f = done; done = nil; f?(string) }
    override func keyDown(with ev: NSEvent) { if ev.keyCode == 53 { finish(); return }; super.keyDown(with: ev) }
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); if ok { finish() }; return ok }
}

/// Вкладка выбранной фигуры или картинки
struct ObjectTab: View {
    @ObservedObject var e: Editor
    @State private var shapes = false
    init(e: Editor) { self.e = e }
    private var look: XNode? { ShapeText.look(e.figureNode) }
    var body: some View {
        if let x = e.figureNode {
            let line = x.local == "cxnSp", math = Equation.sole(x) != nil
            Group2(title: T(line ? "Линия" : "Фигура")) {
                if !line { ColorButton(e: e, icon: "paintbrush.fill", help: T("Заливка"), none: T("Без заливки"), text: T("Заливка"), key: "shape.fill.last", first: .theme("accent1", mod: 100, off: 0)) { e.figureFill($0) } }
                VStack(alignment: .leading, spacing: 0) {
                    ColorButton(e: e, icon: "pencil.line", help: T("Контур"), none: T("Без контура"), text: T("Контур"), key: "shape.line.last", first: .theme("tx1", mod: 100, off: 0)) { e.figureLine($0) }
                    Drop(icon: "lineweight", text: T("Толщина"), help: T("Толщина контура"), tint: Tint.violet) {
                        ForEach([0.25, 0.5, 1.0, 1.5, 2.25, 3.0, 4.5, 6.0], id: \.self) { v in DropRow(title: NumFmt.general(v) + " " + T("пт"), tint: Tint.violet, action: { e.figureWidth(v) }) { Rectangle().fill(Tint.violet).frame(width: 60, height: max(0.5, CGFloat(v))) } }
                    }
                    Drop(icon: "line.diagonal", text: T("Штрихи"), help: T("Вид линии"), tint: Tint.violet) {
                        ForEach(["solid", "sysDot", "sysDash", "dash", "lgDash", "dashDot"], id: \.self) { k in DropRow(title: T(ObjectTab.dashes[k] ?? k), tint: Tint.violet, action: { e.figureDash(k) }) { DashSample(k: k) } }
                    }
                }
                if line {
                    VStack(alignment: .leading, spacing: 0) {
                        Small(icon: "minus", help: T("Без стрелок"), text: T("Без стрелок"), tint: Tint.blue) { e.figureArrows(false, false) }
                        Small(icon: "arrow.right", help: T("Стрелка в конце"), text: T("Стрелка в конце"), tint: Tint.blue) { e.figureArrows(false, true) }
                        Small(icon: "arrow.left.and.right", help: T("Стрелки с двух сторон"), text: T("С двух сторон"), tint: Tint.blue) { e.figureArrows(true, true) }
                    }
                } else if !math {
                    Big(icon: "square.on.circle", title: T("Изменить фигуру"), tint: Tint.green) { shapes = true }.popover(isPresented: $shapes, arrowEdge: .bottom) { ShapeGallery(e: e) { e.changeFigure($0) } }
                }
            }
            if math { Group2(title: T("Формула")) { Big(icon: "function", title: T("Изменить формулу"), tint: Tint.blue) { e.editEquation() } } }
            if !line { words }
        } else {
            Group2(title: T("Правка")) {
                Big(icon: "slider.horizontal.3", title: T("Коррекция…"), tint: Tint.orange) { e.adjustPicture() }
                Big(icon: "crop", title: T("Обрезать…"), tint: Tint.orange) { e.adjustPicture(crop: true) }
                Big(icon: "person.crop.rectangle", title: T("Удалить фон…"), tint: Tint.pink) { e.removePictureBackground() }
            }
            pictureRoom
            Group2(title: T("Файл")) {
                Big(icon: "arrow.uturn.backward.circle", title: T("Вернуть исходный"), tint: Tint.red) { e.revertPicture() }.disabled(!e.canRevertPicture)
                Big(icon: "photo.on.rectangle", title: T("Заменить…"), tint: Tint.orange) { e.replacePicture() }
            }
        }
        Group2(title: T("Поворот")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rotate.right", help: T("На 90° вправо"), text: T("На 90° вправо"), tint: Tint.teal) { e.turnArt(90) }
                Small(icon: "rotate.left", help: T("На 90° влево"), text: T("На 90° влево"), tint: Tint.teal) { e.turnArt(-90) }
                Small(icon: "arrow.clockwise", help: T("Повернуть на 15°"), text: T("На 15°"), tint: Tint.teal) { e.turnArt(15) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: T("Отразить слева направо"), text: T("Слева направо"), tint: Tint.teal) { e.turnArt(0, flipH: true) }
                Small(icon: "arrow.up.and.down.righttriangle.up.righttriangle.down", help: T("Отразить сверху вниз"), text: T("Сверху вниз"), tint: Tint.teal) { e.turnArt(0, flipV: true) }
            }
        }
        Group2(title: T("Порядок")) {
            Big(icon: "square.3.layers.3d.top.filled", title: T("Вперёд"), tint: Tint.steel) { e.stackArt(front: true) }
            Big(icon: "square.3.layers.3d.bottom.filled", title: T("Назад"), tint: Tint.steel) { e.stackArt(front: false) }
            Big(icon: "trash", title: T("Удалить"), tint: Tint.red) { e.dropArt() }
        }
    }
    static let dashes = ["solid": "Сплошная", "sysDot": "Точки", "sysDash": "Короткие штрихи", "dash": "Штрихи", "lgDash": "Длинные штрихи", "dashDot": "Штрих и точка"]
    private struct DashSample: View {
        let k: String
        var body: some View { Path { p in p.move(to: CGPoint(x: 0, y: 7)); p.addLine(to: CGPoint(x: 60, y: 7)) }.stroke(Tint.violet, style: StrokeStyle(lineWidth: 2, dash: (Figure.dashes[k] ?? []).map { $0 * 2 })).frame(width: 60, height: 14) }
    }
    /// Размер в сантиметрах: пропорции сохраняются
    private var pictureRoom: some View {
        let z = e.pictureSize ?? CGSize(width: 1, height: 1), w = Double(z.width), h = Double(z.height), k = 2.54 / 96
        return Group2(title: T("Размер, см")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) { Sym("arrow.left.and.right").foregroundColor(Tint.orange).frame(width: 18); Text(T("Ширина")).font(.system(size: 11.5)).frame(width: 50, alignment: .leading); NumberField(value: w * k) { v in e.resizePicture(v / k, v / k * h / max(1, w)) }.frame(width: 56, height: 20) }
                HStack(spacing: 5) { Sym("arrow.up.and.down").foregroundColor(Tint.orange).frame(width: 18); Text(T("Высота")).font(.system(size: 11.5)).frame(width: 50, alignment: .leading); NumberField(value: h * k) { v in e.resizePicture(v / k * w / max(1, h), v / k) }.frame(width: 56, height: 20) }
            }
            Big(icon: "arrow.up.left.and.arrow.down.right", title: T("Настоящий размер"), tint: Tint.orange) { e.naturalSize() }
        }
    }
    private var words: some View {
        let r = look, size = (r?.dbl("sz") ?? 1100) / 100, bold = r?.flag("b") == true, italic = r?.flag("i") == true
        return Group2(title: T("Текст")) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Small(icon: "bold", help: T("Полужирный"), on: bold, tint: Tint.blue) { e.shapeFont("Полужирный") { $0["b"] = bold ? nil : "1" } }
                    Small(icon: "italic", help: T("Курсив"), on: italic, tint: Tint.blue) { e.shapeFont("Курсив") { $0["i"] = italic ? nil : "1" } }
                    Small(icon: "textformat.size.larger", help: T("Крупнее"), tint: Tint.blue) { e.shapeFont("Размер шрифта") { $0["sz"] = String(Int(min(400, size + (size >= 20 ? 4 : 1)) * 100)) } }
                    Small(icon: "textformat.size.smaller", help: T("Мельче"), tint: Tint.blue) { e.shapeFont("Размер шрифта") { $0["sz"] = String(Int(max(5, size - (size > 20 ? 4 : 1)) * 100)) } }
                    Text(NumFmt.general(size)).font(.system(size: 11)).foregroundColor(.secondary)
                    ColorButton(e: e, icon: "character", help: T("Цвет текста"), key: "shape.text", first: .theme("tx1", mod: 100, off: 0)) { c in e.shapeFont("Цвет текста") { n in n.remove("solidFill"); if let q = c { n.kids.insert(Figure.paint(q), at: 0) } } }
                }
                HStack(spacing: 2) {
                    ForEach([("l", "text.alignleft", "По левому краю"), ("ctr", "text.aligncenter", "По центру"), ("r", "text.alignright", "По правому краю")], id: \.0) { q in Small(icon: q.1, help: T(q.2), on: ShapeText.side(e.figureNode) == q.0, tint: Tint.blue) { e.shapeSide(q.0) } }
                    ForEach([("t", "arrow.up.to.line", "Сверху"), ("ctr", "arrow.up.and.down", "Посередине"), ("b", "arrow.down.to.line", "Снизу")], id: \.0) { q in Small(icon: q.1, help: T(q.2), tint: Tint.blue) { e.shapeAnchor(q.0) } }
                }
            }
        }
    }
}
