// Состояние одного окна и все действия над презентацией.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Скопированные объекты вместе с картинками, на которые они ссылаются
private struct Clip {
    var nodes: [XNode]
    var rels: [String: (Rel, Blob?)]
    weak var deck: Deck?
    var change: Int
    static var current: Clip?
    static var slide: (deck: Deck, state: Deck.State, parts: [String], change: Int, cut: Bool)?
}

final class Editor: ObservableObject {
    let deck: Deck
    weak var document: PDoc?
    weak var canvas: CanvasView?
    weak var scroll: CanvasScroll?
    weak var notesView: NSTextView?

    @Published var index = 0
    @Published var selection = Set<Int>() { didSet { if oldValue != selection { followSelection(); if sorting, !selection.isEmpty { setSorting(false) } } } }
    @Published var sorting = false            // вместо рабочего поля — все слайды плитками
    @Published var picked = Set<String>()     // выбранные слайды: и в плитках, и в панели слева
    @Published var cutting = Set<String>()    // вырезанные слайды: помечены и переедут при вставке
    @Published var folded = Set<String>()     // свёрнутые разделы
    var home: String?                         // слайд, с которого ушли в образец
    @Published var masterMode = false         // вместо слайдов — образцы и макеты
    @Published var tile = Habit.number("tile", 230) { didSet { Habit.set("tile", tile) } }               // ширина плитки
    var anchor: String?                       // от какой плитки ⇧ выделяет подряд
    weak var grid: NSView?
    @Published var revision = 0
    @Published var zoom = 1.0
    @Published var tab = "home"
    @Published private(set) var savedAt: Date?      // «Сохранено» в нижней строке, гаснет через 10 секунд
    func noteSaved() {
        let now = Date()
        withAnimation(.easeOut(duration: 0.2)) { savedAt = now }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let e = self, e.savedAt == now else { return }      // сохранили ещё раз — отсчёт идёт заново
            withAnimation(.easeIn(duration: 0.5)) { e.savedAt = nil }
        }
    }
    @Published var formatOpen = false         // панель «Формат объекта»
    @Published var showNotes = Habit.flag("notes", true) { didSet { Habit.set("notes", showNotes) } }
    @Published var tool: String? { didSet { if tool != nil, sorting { setSorting(false) }; if let c = canvas { c.window?.invalidateCursorRects(for: c) } } }   // фигура, которую сейчас рисуют мышью
    @Published var cropping = false
    @Published var animPick: Int?             // эффект, выбранный в области анимации
    /// Область справа от слайда: анимация, примечания или проверка — одна за раз
    @Published var side: SidePane? = Habit.text("side").flatMap { SidePane(rawValue: $0) } { didSet { if oldValue != side { canvas?.needsDisplay = true; Habit.set("side", side?.rawValue) } } }
    var showAnims: Bool { get { side == .anims } set { if newValue { side = .anims } else if side == .anims { side = nil } } }
    @Published var remark: String? { didSet { canvas?.needsDisplay = true } }      // выбранное примечание
    @Published var writeRemark = false                                            // поставить курсор в поле нового примечания
    @Published var showDone = false { didSet { canvas?.needsDisplay = true } }
    @Published var liveCam = false { didSet { if oldValue != liveCam { canvas?.syncCam() } } }     // камео на слайде показывает камеру
    @Published var textMode = false { didSet { if oldValue != textMode { followSelection() } } }
    var baseTab = "home"                      // куда вернуться со вкладки объекта
    private(set) var painter: Painter?
    private var lockedPainter = false

    init(_ d: Deck) {
        deck = d
        Fonts.useEmbedded(d)
        NotificationCenter.default.addObserver(forName: .fontsReady, object: nil, queue: .main) { [weak self] _ in Renderer.flush(); Thumbs.flush(); self?.changed() }
    }

    var slides: [String] { masterMode ? deck.masters.flatMap { [$0] + deck.layouts($0) } : deck.slides }
    var part: String? { let s = slides; return s.isEmpty ? nil : s[min(max(index, 0), s.count - 1)] }
    var renderer: Renderer? {
        guard let p = part else { return nil }
        let r = Renderer(Ctx(deck, p), number: index + 1)
        r.editing = true
        return r
    }
    var spTree: XNode? { part.flatMap { deck.tree($0)?.at("cSld/spTree") } }

    func changed() {
        Ink.forget()
        let n = slides.count
        if index >= n { index = max(0, n - 1) }
        let k = spTree?.kids.count ?? 0
        selection = selection.filter { $0 < k }
        cutting.formIntersection(slides)
        if let p = part {      // новый или возвращённый отменой слайд становится выбранным
            picked.formIntersection(slides)
            if !picked.contains(p) { picked = [p] }
        }
        revision += 1
        canvas?.reload()
    }

    // MARK: Правка и отмена

    private var depth = 0
    var merging: String?
    private var lastMerge: String?
    func edit(_ name: String, _ body: () -> Void) {
        if depth > 0 { body(); return }
        depth += 1
        let before = deck.begin(), idx = index, sel = selection
        body()
        depth -= 1
        // Пока тянут ползунок, все его шаги — одна правка: «Отменить» возвращает к началу
        if merging == nil || merging != lastMerge { register(name, before, idx, sel) }
        lastMerge = merging
        changed()
    }

    private func register(_ name: String, _ s: Deck.State, _ idx: Int, _ sel: Set<Int>) {
        guard let u = document?.undoManager else { return }
        let mode = masterMode
        u.registerUndo(withTarget: self) { e in
            let now = e.deck.state, i = e.index, k = e.selection
            e.lastMerge = nil
            e.canvas?.cancelText()
            e.deck.restore(s)
            e.register(name, now, i, k)
            if e.masterMode != mode { e.side = nil; if mode { e.home = e.part }; e.masterMode = mode; e.picked = [] }
            e.index = idx; e.selection = sel
            e.changed()
        }
        u.setActionName(T(name))
    }

    /// keep — выбор нескольких слайдов остаётся
    func go(_ i: Int, keep: Bool = false) {
        commit()
        let n = min(max(i, 0), max(0, slides.count - 1))
        if !keep, n < slides.count { let p = slides[n]; if picked != [p] { picked = [p] }; anchor = p }
        guard n != index else { return }
        index = n; selection = []
        canvas?.reload()
    }
    func commit() { canvas?.commitText() }

    // MARK: Слайды

    func layoutsList() -> [(part: String, name: String)] {
        deck.masters.flatMap { deck.layouts($0) }.map { (part: $0, name: deck.layoutName($0)) }
    }

    func newSlide(_ layout: String? = nil) {
        if masterMode { NSSound.beep(); return }
        commit()
        let cur = part.flatMap { deck.related($0, "slideLayout") }
        var l = layout ?? cur
        // После титульного слайда обычно нужен слайд с содержимым
        if layout == nil, let c = cur, deck.tree(c)?["type"] == "title" {
            l = layoutsList().map { $0.part }.first(where: { deck.tree($0)?["type"] == "obj" }) ?? c
        }
        guard let use = l ?? layoutsList().first?.part else { return }
        edit("Создание слайда") {
            // Номер, дата и колонтитул — как у соседних слайдов; с титульного пример не берут
            let near = [index, index + 1, index - 1].filter { slides.indices.contains($0) }.map { slides[$0] }.first { !deck.isTitle($0) }
            let foot = near.map { n in FootKind.allCases.compactMap { k in FootPart.read(deck, k, n).map { (kind: k, part: $0) } } } ?? []
            deck.addSlide(layout: use, at: slides.isEmpty ? 0 : index + 1)
            index = min(index + 1, slides.count - 1); selection = []
            if let p = part { for f in foot { deck.setFoot(p, f.kind, f.part, true) } }
        }
    }
    func duplicateSlide() {
        if masterMode { NSSound.beep(); return }
        guard !slides.isEmpty else { return }
        commit()
        let ids = chosen
        edit("Дублирование слайда") {
            // Копии встают после последнего выбранного, в том же порядке
            let first = (ids.last ?? index) + 1
            for (k, i) in ids.enumerated() {
                deck.duplicateSlide(i)
                if i + 1 != first + k { deck.moveSlide(from: i + 1, to: first + k + 1) }
            }
            index = first; selection = []
            picked = Set(slides[first..<min(slides.count, first + ids.count)])
        }
    }
    func deleteSlide() {
        if masterMode { NSSound.beep(); return }
        guard !slides.isEmpty else { return }
        canvas?.cancelText()
        let ids = chosen
        edit("Удаление слайда") {
            for i in ids.reversed() { deck.removeSlide(i) }
            index = min(ids.first ?? index, max(0, slides.count - 1)); selection = []
            picked = Set([part].compactMap { $0 })
        }
    }
    func moveSlide(_ from: Int, _ to: Int) {
        commit()
        edit("Перемещение слайда") { deck.moveSlide(from: from, to: to); index = to > from ? to - 1 : to }
    }
    func setLayout(_ l: String) { guard part != nil, !masterMode else { return }; commit(); let s = slides; edit("Макет") { for i in chosen { deck.setLayout(s[i], l) }; selection = [] } }
    func toggleHidden() {
        if masterMode { NSSound.beep(); return }
        guard let p = part else { return }
        let hide = !deck.isHidden(p), s = slides
        edit("Скрытие слайда") { for i in chosen { deck.edit(s[i])["show"] = hide ? "0" : nil } }
    }

    /// Вырезанный слайд остаётся на месте помеченным и переезжает, когда его вставят. Esc снимает пометку
    func cutSlide() { if masterMode { NSSound.beep(); return }; copySlide(); Clip.slide?.cut = true; cutting = Set(Clip.slide?.parts ?? []) }

    func cancelCut() { cutting = []; if Clip.slide?.cut == true { Clip.slide = nil } }

    func copySlide() {
        if masterMode { NSSound.beep(); return }
        cutting = []
        guard part != nil else { return }
        commit()
        let pb = NSPasteboard.general, s = slides
        pb.clearContents(); pb.setString(T("Слайд") + " \(index + 1)", forType: .string)
        Clip.slide = (deck: deck, state: deck.state, parts: chosen.map { s[$0] }, change: pb.changeCount, cut: false)
    }

    // MARK: Объекты

    func nextID() -> Int {
        var m = 1
        spTree?.walk { if $0.local == "cNvPr", let i = $0.int("id") { m = max(m, i) } }
        return m + 1
    }

    func insert(_ name: String, _ make: (Int) -> XNode) {
        guard let p = part else { return }
        edit(name) {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            let n = make(nextID())
            let i = t.kids.firstIndex(where: { $0.local == "extLst" }) ?? t.kids.count
            t.kids.insert(n, at: i)
            selection = [i]
        }
    }

    func addShape(_ prst: String, _ f: Frame) {
        let look = renderer?.ctx
        if prst == "text" {
            insert("Надпись") { id in
                let n = Snip.textBox(id: id, name: "TextBox \(id - 1)", wrap: f.w > 12, f)
                if let r = n.at("txBody/p/endParaRPr") { Habit.dress(r, look) }
                return n
            }
            return
        }
        if let l = Shapes.line(prst) {
            insert("Линия") { id in
                let n = Snip.line(id: id, name: "Connector \(id - 1)", arrow: false, f)
                n.at("spPr/prstGeom")?["prst"] = l.prst
                let ln = n.at("spPr/ln")
                if l.head { ln?.kids.append(XNode("a:headEnd", [(k: "type", v: "triangle")])) }
                if l.tail { ln?.kids.append(XNode("a:tailEnd", [(k: "type", v: "triangle")])) }
                Habit.dress(shape: n, look, line: true, open: true, plain: false)
                return n
            }
            return
        }
        insert("Фигура") { id in
            let n = Snip.shape(id: id, name: "Shape \(id - 1)", prst: "rect", f)
            if let pr = n.first("spPr") {
                pr.remove("prstGeom")
                pr.kids.append(Shapes.geometry(prst))
                if Shapes.own[prst] != nil { pr.kids.append(XNode("a:ln", [], [XNode("a:noFill")])) }
            }
            if Geometry.openShapes.contains(prst) {      // скобки и дуги: только линия, текст тёмный
                n.at("style/fillRef")?["idx"] = "0"
                n.at("style/fontRef/schemeClr")?["val"] = "tx1"
            }
            Habit.dress(shape: n, look, line: false, open: Geometry.openShapes.contains(prst), plain: Shapes.own[prst] != nil)
            return n
        }
    }

    func addTable(_ rows: Int, _ cols: Int) {
        commit()
        let s = deck.size, w = Double(s.width) * 0.8, h = Double(rows) * 29.2
        insert("Таблица") { Snip.table(id: $0, name: "Table \($0 - 1)", rows: rows, cols: cols, Frame(x: (Double(s.width) - w) / 2, y: max(20, (Double(s.height) - h) / 2), w: w, h: h)) }
    }

    /// side — наибольшая сторона на слайде; alt — описание рисунка для PowerPoint
    func addPicture(_ data: Data, _ ext0: String, at pt: CGPoint? = nil, side: Double? = nil, alt: String? = nil) {
        guard let p = part else { return }
        commit()
        guard let ready = Editor.prepare(data, ext0) else { NSSound.beep(); return }
        let data = ready.0, ext = ready.1
        guard let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { NSSound.beep(); return }
        let s = deck.size
        var w = Double(rep.size.width), h = Double(rep.size.height)
        if w < 1 || h < 1 { w = Double(rep.pixelsWide) * 0.75; h = Double(rep.pixelsHigh) * 0.75 }
        let k = side.map { $0 / max(w, h) } ?? min(1, Double(s.width) * 0.9 / w, Double(s.height) * 0.9 / h)
        w *= k; h *= k
        let c = pt ?? CGPoint(x: s.width / 2, y: s.height / 2)
        edit("Вставка рисунка") {
            let m = deck.addImage(data, ext: ext)
            let rid = deck.addRel(p, kind: "image", target: m)
            insert("Вставка рисунка") { id in
                let n = Snip.picture(id: id, name: "Picture \(id - 1)", rid: rid, Frame(x: Double(c.x) - w / 2, y: Double(c.y) - h / 2, w: w, h: h))
                if let a = alt { n.at("nvPicPr/cNvPr")?["descr"] = a }
                return n
            }
        }
    }

    /// Форматы, которые PowerPoint не понимает, превращаются в PNG
    static func prepare(_ data: Data, _ ext0: String) -> (Data, String)? {
        let ext = ext0.lowercased()
        if ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff"].contains(ext), !(ext.hasPrefix("tif") && data.count > 4_000_000) { return (data, ext) }
        guard let img = NSImage(data: data), let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t), let png = r.representation(using: .png, properties: [:]) else { return nil }
        return (png, "png")
    }

    func choosePicture() {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]
        o.allowsMultipleSelection = true
        guard o.runModal() == .OK else { return }
        for u in o.urls { if let d = try? Data(contentsOf: u) { addPicture(d, u.pathExtension) } }
    }

    func withSelected(_ name: String, _ f: ([XNode]) -> Void) {
        guard let p = part, !selection.isEmpty else { return }
        let ids = selection.sorted()
        edit(name) {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            f(ids.filter { $0 < t.kids.count }.map { t.kids[$0] })
        }
    }

    /// Объекты, у которых меняются свойства: внутри группы и в обеих ветках AlternateContent
    func leaves(_ n: XNode) -> [XNode] {
        switch n.local {
        case "grpSp": return n.elements.flatMap { leaves($0) }
        case "AlternateContent" where Ink.isInk(n): return []        // у рисунка от руки своя настройка
        case "AlternateContent": return n.elements.flatMap { $0.elements.flatMap { leaves($0) } }
        case "sp", "pic", "cxnSp", "graphicFrame": return [n]
        default: return []
        }
    }

    func deleteSelected() {
        guard let p = part, !selection.isEmpty else { return }
        let ids = selection
        edit("Удаление") {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            // Анимация удалённых объектов должна уйти вместе с ними, иначе PowerPoint сочтёт файл повреждённым
            var gone = Set<String>()
            for i in ids where i < t.kids.count { t.kids[i].walk { if $0.local == "cNvPr", let id = $0["id"] { gone.insert(id) } } }
            for i in ids.sorted(by: >) where i < t.kids.count { t.kids.remove(at: i) }
            Editor.cleanTiming(deck.edit(p), gone)
            // Линия, прикреплённая к удалённой фигуре, остаётся на месте свободной
            t.walk { n in if n.local == "cNvCxnSpPr" { n.kids.removeAll { ["stCxn", "endCxn"].contains($0.local) && gone.contains($0["id"] ?? "") } } }
            deck.pruneImages(p)
            deck.pruneLinks(p)
            selection = []
        }
    }

    static func cleanTiming(_ slide: XNode, _ gone: Set<String>) {
        Anims.purge(slide, gone)
        guard let tm = slide.first("timing") else { return }
        var hit = false
        tm.walk { if $0.local == "spTgt" || $0.local.hasPrefix("bld"), let id = $0["spid"], gone.contains(id) { hit = true } }
        guard hit else { return }
        func uses(_ n: XNode) -> Bool { (n.local == "spTgt" && n["spid"].map { gone.contains($0) } == true) || n.kids.contains { uses($0) } }
        tm.first("bldLst")?.kids.removeAll { $0["spid"].map { gone.contains($0) } ?? false }
        if tm.first("bldLst")?.elements.isEmpty == true { tm.remove("bldLst") }
        /// Убирает самый мелкий шаг анимации и опустевшие обёртки над ним
        func prune(_ n: XNode) {
            for l in n.kids where l.local == "cTn" || l.local == "childTnLst" || ["par", "seq", "excl"].contains(l.local) { prune(l) }
            if n.local == "childTnLst" {
                n.kids.removeAll { k in
                    if !["par", "seq", "excl"].contains(k.local) { return uses(k) }
                    guard let c = k.first("cTn") else { return false }
                    return c.first("childTnLst") == nil && c["nodeType"] != "tmRoot"
                }
            }
            if n.local == "cTn", let c = n.first("childTnLst"), c.elements.isEmpty { n.remove("childTnLst") }
        }
        prune(tm.first("tnLst")?.first("par") ?? tm)
        // Если что-то осталось недочищенным, анимация слайда снимается целиком: это безопаснее битого файла
        if uses(tm) || tm.at("tnLst/par/cTn/childTnLst") == nil { slide.remove("timing") }
    }

    func setFrames(_ name: String, _ fs: [Int: Frame]) {
        guard let p = part, !fs.isEmpty else { return }
        let all = fs.merging(wires(fs)) { a, _ in a }          // прикреплённые линии идут следом
        edit(name) {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            for (i, f) in all where i < t.kids.count { Editor.setFrame(t.kids[i], f) }
        }
    }

    static func setFrame(_ n: XNode, _ f: Frame) {
        if Ink.isInk(n) { Ink.move(n, f); return }
        if n.local == "AlternateContent" { for b in n.elements { for k in b.elements { setFrame(k, f) } }; return }
        let holder: XNode, tag: String
        switch n.local {
        case "graphicFrame": holder = n; tag = "p:xfrm"
        case "grpSp": holder = n.ensure("p:grpSpPr"); tag = "a:xfrm"
        case "sp", "pic", "cxnSp": holder = n.ensure("p:spPr", before: ["style", "txBody", "extLst"]); tag = "a:xfrm"
        default: return
        }
        let new = XNode.make(Snip.xfrm(f, tag: tag))
        if let o = holder.first("xfrm") {
            o.attrs.removeAll { ["rot", "flipH", "flipV"].contains($0.k) }
            o.attrs = new.attrs + o.attrs
            for k in ["off", "ext"] {
                guard let v = new.first(k) else { continue }
                if let i = o.kids.firstIndex(where: { $0.local == k }) { o.kids[i].attrs = v.attrs } else { o.insert(v, before: k == "off" ? ["ext", "chOff", "chExt"] : ["chOff", "chExt"]) }
            }
        } else if n.local == "graphicFrame" { holder.insert(new, before: ["graphic", "extLst"]) }
        else { holder.kids.insert(new, at: 0) }
        // Таблица: рамка — это сумма столбцов и строк, поэтому меняется сама сетка
        if let tbl = n.at("graphic/graphicData/tbl") {
            let g = tbl.first("tblGrid")?.all("gridCol") ?? [], sum = g.reduce(0.0) { $0 + ($1.dbl("w") ?? 0) }
            if sum > 0, abs(sum / 12700 - f.w) > 0.5 { for c in g { c["w"] = String(Int(((c.dbl("w") ?? 0) * f.w * 12700 / sum).rounded())) } }
            let r = tbl.all("tr"), hs = r.reduce(0.0) { $0 + ($1.dbl("h") ?? 0) }
            if hs > 0, f.h * 12700 > hs + 6350 { for c in r { c["h"] = String(Int(((c.dbl("h") ?? 0) * f.h * 12700 / hs).rounded())) } }
        }
    }

    func nudge(_ dx: Double, _ dy: Double) {
        guard let r = renderer else { return }
        var fs: [Int: Frame] = [:]
        for i in selection { if var f = r.topFrame(i) { f.x += dx; f.y += dy; fs[i] = f } }
        setFrames("Перемещение", fs)
    }

    func align(_ how: String) {
        guard let r = renderer else { return }
        let fs = selection.compactMap { i in r.topFrame(i).map { (i, $0) } }
        guard !fs.isEmpty else { return }
        // Один объект выравнивается по слайду, несколько — друг по другу
        var box = CGRect(origin: .zero, size: deck.size)
        if fs.count > 1 { box = fs.dropFirst().reduce(fs[0].1.rect) { $0.union($1.1.rect) } }
        var out: [Int: Frame] = [:]
        for (i, f0) in fs {
            var f = f0
            switch how {
            case "l": f.x = Double(box.minX)
            case "c": f.x = Double(box.midX) - f.w / 2
            case "r": f.x = Double(box.maxX) - f.w
            case "t": f.y = Double(box.minY)
            case "m": f.y = Double(box.midY) - f.h / 2
            default: f.y = Double(box.maxY) - f.h
            }
            out[i] = f
        }
        setFrames("Выравнивание", out)
    }

    func distribute(horizontal: Bool) {
        guard let r = renderer else { return }
        var fs = selection.compactMap { i in r.topFrame(i).map { (i, $0) } }
        guard fs.count > 2 else { NSSound.beep(); return }
        fs.sort { horizontal ? $0.1.x < $1.1.x : $0.1.y < $1.1.y }
        let a = fs[0].1, z = fs[fs.count - 1].1
        let span = horizontal ? z.x + z.w - a.x : z.y + z.h - a.y
        let sum = fs.reduce(0.0) { $0 + (horizontal ? $1.1.w : $1.1.h) }, gap = (span - sum) / Double(fs.count - 1)
        var pos = horizontal ? a.x : a.y
        var out: [Int: Frame] = [:]
        for (i, f0) in fs { var f = f0; if horizontal { f.x = pos; pos += f.w + gap } else { f.y = pos; pos += f.h + gap }; out[i] = f }
        setFrames("Выравнивание", out)
    }

    func order(_ how: String) {
        guard let p = part, !selection.isEmpty else { return }
        edit("Порядок") {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            let sel = selection.sorted().map { t.kids[$0] }
            func isSel(_ n: XNode) -> Bool { sel.contains { $0 === n } }
            let movable = t.kids.indices.filter { ["sp", "pic", "grpSp", "graphicFrame", "cxnSp", "AlternateContent", "contentPart"].contains(t.kids[$0].local) }
            var l = movable.map { t.kids[$0] }
            switch how {
            case "front": l = l.filter { !isSel($0) } + sel
            case "back": l = sel + l.filter { !isSel($0) }
            case "up": for i in l.indices.reversed() where i + 1 < l.count && isSel(l[i]) && !isSel(l[i + 1]) { l.swapAt(i, i + 1) }
            default: for i in l.indices where i > 0 && isSel(l[i]) && !isSel(l[i - 1]) { l.swapAt(i, i - 1) }
            }
            for (k, i) in movable.enumerated() { t.kids[i] = l[k] }
            selection = Set(t.kids.indices.filter { isSel(t.kids[$0]) })
        }
    }

    func group() {
        guard let p = part, selection.count > 1, let r = renderer else { return }
        let ids = selection.sorted()
        let fs = ids.compactMap { r.topFrame($0) }
        guard fs.count == ids.count else { return }
        var box = fs[0].rect
        for f in fs { box = box.union(f.rect.applying(f.transform(flip: false))) }
        edit("Группировка") {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            let nodes = ids.map { t.kids[$0] }
            if nodes.contains(where: { Ctx.ph($0) != nil || $0.at("graphic/graphicData/tbl") != nil }) { NSSound.beep(); return }   // PowerPoint тоже не группирует заполнители и таблицы
            let id = nextID(), b = (emu(Double(box.minX)), emu(Double(box.minY)), emu(Double(box.width)), emu(Double(box.height)))
            let g = XNode.make("<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"\(id)\" name=\"Group \(id - 1)\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"\(b.0)\" y=\"\(b.1)\"/><a:ext cx=\"\(b.2)\" cy=\"\(b.3)\"/><a:chOff x=\"\(b.0)\" y=\"\(b.1)\"/><a:chExt cx=\"\(b.2)\" cy=\"\(b.3)\"/></a:xfrm></p:grpSpPr></p:grpSp>")
            g.kids += nodes
            let at = ids.last! - ids.count + 1
            for i in ids.reversed() { t.kids.remove(at: i) }
            t.kids.insert(g, at: at)
            // Внутри группы у объектов своей анимации быть не может, она остаётся только у группы целиком
            Editor.cleanTiming(deck.edit(p), Set(nodes.map { Editor.animID($0) }))
            selection = [at]
        }
    }

    func ungroup() {
        guard let p = part, let r = renderer else { return }
        let all = r.items()
        edit("Разгруппировка") {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            var new = Set<ObjectIdentifier>()
            for i in selection.sorted(by: >) where i < t.kids.count && t.kids[i].local == "grpSp" {
                let g = t.kids[i], gf = r.topFrame(i) ?? Frame(x: 0, y: 0, w: 1, h: 1)
                let x = g.at("grpSpPr/xfrm")
                let cw = (x?.first("chExt")?.dbl("cx") ?? 0) / 12700, ch = (x?.first("chExt")?.dbl("cy") ?? 0) / 12700
                let cx = (x?.first("chOff")?.dbl("x") ?? 0) / 12700, cy = (x?.first("chOff")?.dbl("y") ?? 0) / 12700
                let sx = cw > 0 ? gf.w / cw : 1, sy = ch > 0 ? gf.h / ch : 1
                var out: [XNode] = []
                for (j, k) in g.kids.enumerated() where ["sp", "pic", "cxnSp", "graphicFrame", "grpSp", "AlternateContent"].contains(k.local) {
                    var f: Frame?
                    if k.local == "grpSp", let c = Frame(k.at("grpSpPr/xfrm")) { f = Frame(x: gf.x + (c.x - cx) * sx, y: gf.y + (c.y - cy) * sy, w: c.w * sx, h: c.h * sy, rot: c.rot, flipH: c.flipH, flipV: c.flipV) }
                    else { f = all.first(where: { $0.path.starts(with: [i, j]) })?.frame }
                    if var v = f {
                        // Поворот и отражение группы переходят на её части
                        let c = v.center.applying(gf.transform(flip: true))
                        v.x = Double(c.x) - v.w / 2; v.y = Double(c.y) - v.h / 2
                        if gf.flipH != gf.flipV { v.rot = -v.rot }
                        v.rot += gf.rot; v.flipH = v.flipH != gf.flipH; v.flipV = v.flipV != gf.flipV
                        Editor.setFrame(k, v)
                    }
                    out.append(k); new.insert(ObjectIdentifier(k))
                }
                t.kids.replaceSubrange(i...i, with: out)
            }
            selection = Set(t.kids.indices.filter { new.contains(ObjectIdentifier(t.kids[$0])) })
        }
    }

    // MARK: Вид фигур

    private static let fillBefore = ["ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst"]

    func setFill(_ c: ColorSpec?) {
        remember("fill") { Habit.set($0, c) }
        withSelected("Заливка") { ns in
            for n in ns.flatMap({ leaves($0) }) {
                if n.local == "sp" || n.local == "pic" {
                    let pr = n.ensure("p:spPr", before: ["style", "txBody", "extLst"])
                    pr.kids.removeAll { Ctx.fillNames.contains($0.local) }
                    pr.insert(c.map { Snip.solid($0) } ?? XNode("a:noFill"), before: Editor.fillBefore)
                } else if let t = n.at("graphic/graphicData/tbl") {
                    for tr in t.all("tr") { for tc in tr.all("tc") {
                        let pr = tc.ensure("a:tcPr", before: ["extLst"])
                        pr.kids.removeAll { Ctx.fillNames.contains($0.local) }
                        pr.insert(c.map { Snip.solid($0) } ?? XNode("a:noFill"), before: ["headers", "extLst"])
                    } }
                }
            }
        }
    }

    func editLine(_ f: @escaping (XNode) -> Void) {
        withSelected("Контур") { ns in
            for n in ns.flatMap({ leaves($0) }) where ["sp", "pic", "cxnSp"].contains(n.local) {
                f(n.ensure("p:spPr", before: ["style", "txBody", "extLst"]).ensure("a:ln", before: Array(Editor.fillBefore.dropFirst())))
            }
        }
    }
    private static let lnAfterFill = ["prstDash", "custDash", "round", "bevel", "miter", "headEnd", "tailEnd", "extLst"]
    func setLineColor(_ c: ColorSpec?) {
        remember("line") { Habit.set($0, c) }
        editLine { ln in
            ln.kids.removeAll { Ctx.fillNames.contains($0.local) }
            ln.insert(c.map { Snip.solid($0) } ?? XNode("a:noFill"), before: Editor.lnAfterFill)
        }
    }
    func setLineWidth(_ w: Double) { remember("wide") { Habit.set($0, String(w)) }; editLine { $0["w"] = String(emu(w)) } }
    func setDash(_ d: String) {
        remember("dash") { Habit.set($0, d) }
        editLine { ln in
            ln.kids.removeAll { ["prstDash", "custDash"].contains($0.local) }
            ln.insert(XNode("a:prstDash", [(k: "val", v: d)]), before: Array(Editor.lnAfterFill.dropFirst(2)))
        }
    }
    func setArrow(_ head: Bool, _ tail: Bool) {
        editLine { ln in
            ln.remove("headEnd"); ln.remove("tailEnd")
            if head { ln.insert(XNode("a:headEnd", [(k: "type", v: "triangle")]), before: ["tailEnd", "extLst"]) }
            if tail { ln.insert(XNode("a:tailEnd", [(k: "type", v: "triangle")]), before: ["extLst"]) }
        }
    }
    /// Есть ли среди выбранных рисунок или видео с формой, отличной от обычного прямоугольника
    var hasShape: Bool {
        guard let k = spTree?.kids else { return false }
        return selection.filter { $0 < k.count }.flatMap { leaves(k[$0]) }.contains { n in
            guard n.local == "pic" else { return false }
            return n.at("spPr/custGeom") != nil || (n.at("spPr/prstGeom")?["prst"] ?? "rect") != "rect"
        }
    }
    /// Рисунок или видео снова прямоугольные; остальные выбранные фигуры не меняются
    func clearShape() {
        withSelected("Убрать форму") { ns in
            for n in ns.flatMap({ leaves($0) }) where n.local == "pic" {
                guard let pr = n.first("spPr") else { continue }
                pr.kids.removeAll { ["prstGeom", "custGeom"].contains($0.local) }
                pr.insert(Shapes.geometry("rect"), before: Array(Ctx.fillNames) + Editor.fillBefore)
            }
        }
    }

    func changeShape(_ prst: String) {
        withSelected("Изменить фигуру") { ns in
            for n in ns.flatMap({ leaves($0) }) where n.local == "sp" || n.local == "pic" {
                let pr = n.ensure("p:spPr", before: ["style", "txBody", "extLst"])
                pr.kids.removeAll { ["prstGeom", "custGeom"].contains($0.local) }
                pr.insert(Shapes.geometry(prst), before: Array(Ctx.fillNames) + Editor.fillBefore)
            }
        }
    }
    func setAnchor(_ a: String) {
        if let c = canvas, c.editingCell { c.commitText() }
        withSelected("Выравнивание текста") { ns in
            for n in ns.flatMap({ leaves($0) }) {
                n.first("txBody")?.ensure("a:bodyPr", before: ["lstStyle", "p"])["anchor"] = a
                for tr in n.at("graphic/graphicData/tbl")?.all("tr") ?? [] { for tc in tr.all("tc") { tc.ensure("a:tcPr", before: ["extLst"])["anchor"] = a } }
            }
        }
    }

    // MARK: Текст

    /// Все текстовые блоки выбранных объектов в изменяемом дереве
    private func bodies(_ ns: [XNode]) -> [(XNode, XNode)] {
        ns.flatMap { leaves($0) }.flatMap { n -> [(XNode, XNode)] in
            if let b = n.first("txBody") { return [(n, b)] }
            return (n.at("graphic/graphicData/tbl")?.all("tr") ?? []).flatMap { $0.all("tc").compactMap { c in c.first("txBody").map { (n, $0) } } }
        }
    }

    func run(_ e: RunEdit) {
        if restyle(run: e, para: nil) { return }
        if isFree { remember(e); objectWillChange.send(); return }          // выбор для будущего текста
        runNow(e)
        if !masterMode { remember(e) }
    }
    private func runNow(_ e: RunEdit) {
        if let c = canvas, c.isEditing { c.apply(run: e); return }
        guard let r = renderer else { return }
        var name = "Шрифт"
        if case .shadow = e { name = "Тень букв" }
        withSelected(name) { ns in
            for (n, b) in bodies(ns) {
                let st = n.local == "sp" ? TextStyle(r.ctx, shape: n, part: r.ctx.part) : TextStyle(r.ctx, cell: b, color: nil, bold: nil)
                st.scale = 1
                for p in b.all("p") {
                    let pPr = p.first("pPr")
                    func cur(_ x: XNode?) -> Double { Double((st.runAttributes(x, pPr)[.font] as? NSFont)?.pointSize ?? 18) }
                    for k in p.elements where ["r", "br", "fld"].contains(k.local) {
                        let x = k.ensure("a:rPr", before: ["pPr", "t"])
                        e.apply(x, currentSize: cur(x))
                    }
                    for (j, k) in p.kids.enumerated() where Equation.isMath(k) { p.kids[j] = Equation.changed(k, e, cur(Equation.plain(k))) }
                    let end = p.ensure("a:endParaRPr")
                    e.apply(end, currentSize: cur(end))
                }
                Editor.fit(r.ctx, n, b)
            }
        }
    }

    func para(_ e: ParaEdit) {
        if restyle(run: nil, para: e) { return }
        if let c = canvas, c.isEditing { c.apply(para: e); return }
        guard let r = renderer else { return }
        withSelected("Абзац") { ns in
            for (n, b) in bodies(ns) {
                for p in b.all("p") {
                    e.apply(p.ensure("a:pPr", before: ["r", "br", "fld", "m", "AlternateContent", "endParaRPr"]), inheritedIndent: Editor.isBody(n))
                    for (j, k) in p.kids.enumerated() where Equation.isMath(k) { p.kids[j] = Equation.sided(k, e) }
                }
                Editor.fit(r.ctx, n, b)
            }
        }
    }

    static func isBody(_ n: XNode) -> Bool { Ctx.ph(n).map { Ctx.role($0["type"]) == "body" && $0["type"] != "subTitle" } ?? false }

    /// Автоподбор как в PowerPoint: уменьшение текста в заполнителе или высота надписи по тексту
    static func fit(_ ctx: Ctx, _ n: XNode, _ body: XNode) {
        guard n.local == "sp", let f = ctx.frame(n, ctx.part) else { return }
        let r = Renderer(ctx, number: 1)
        let it = Item(node: n, path: [0], frame: f, outer: .identity, part: ctx.part, groupFill: nil)
        let box = r.textBox(it, body)
        guard box.vertical == 0, box.columns == 1 else { return }
        switch box.style.autofit {
        case "normAutofit":
            var best = (1.0, 0.0)
            var k = 1.0
            while k > 0.24 {
                let cut = k > 0.95 ? 0 : (k > 0.87 ? 0.1 : 0.2)
                box.style.scale = k; box.style.spaceCut = cut
                best = (k, cut)
                if TextLayout(box.style.string(body), width: box.width).height <= Double(box.area.height) + 0.5 { break }
                k -= 0.075
            }
            let bp = body.ensure("a:bodyPr", before: ["lstStyle", "p"])
            let own = TextStyle.fit(bp)
            if best.0 >= 1 && own == nil { return }
            let a = own ?? XNode("a:normAutofit")
            if own == nil { bp.insert(a, before: ["scene3d", "sp3d", "flatTx", "extLst"]) }
            a["fontScale"] = best.0 < 1 ? String(Int((best.0 * 100000).rounded())) : nil
            a["lnSpcReduction"] = best.1 > 0 ? String(Int((best.1 * 100000).rounded())) : nil
        case "spAutoFit":
            var w = box.width
            var g = f
            if !box.wrap {
                w = Double(box.style.string(body).boundingRect(with: NSSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading]).width.rounded(.up)) + 2
                let nw = w + (f.w - box.width)
                let al = box.style.paragraphStyle(body.first("p")?.first("pPr"), size: 18).0.alignment
                g.x += al == .center ? (f.w - nw) / 2 : (al == .right ? f.w - nw : 0)
                g.w = nw
            }
            let h = TextLayout(box.style.string(body), width: w).height
            let nh = f.h - Double(box.area.height) + h
            if box.anchor == "ctr" { g.y += (f.h - nh) / 2 } else if box.anchor == "b" { g.y += f.h - nh }
            g.h = nh
            if abs(g.h - f.h) > 0.3 || abs(g.w - f.w) > 0.3 { setFrame(n, g) }
        default: break
        }
    }

    /// Свойства текста для ленты: где стоит курсор или что выбрано
    struct TextState { var font = "", size = "", bold = false, italic = false, underline = false, strike = false, align = "l", bullet = false, numbered = false, anchor = "t", has = false, free = false, shadow = ShadowSpec(), mark = "", start = 1, markSize = 100 }
    var textState: TextState {
        var s = TextState()
        var at: [NSAttributedString.Key: Any]?, style: TextStyle?, pPr: XNode?
        if let c = canvas, c.isEditing { at = c.currentAttributes; style = c.style; pPr = (at?[.pxPara] as? XBox)?.node }
        else if let r = renderer, let i = selection.first, let n = spTree.flatMap({ i < $0.kids.count ? $0.kids[i] : nil }) {
            let leaf = leaves(n).first(where: { $0.first("txBody") != nil || $0.at("graphic/graphicData/tbl") != nil })
            if let l = leaf {
                let b = l.first("txBody") ?? l.at("graphic/graphicData/tbl/tr/tc/txBody")
                let st = l.local == "sp" ? TextStyle(r.ctx, shape: l, part: r.ctx.part) : TextStyle(r.ctx, cell: b ?? XNode("a:txBody"), color: nil, bold: nil)
                let p = b?.all("p").first(where: { $0.first("r") != nil }) ?? b?.first("p")
                pPr = p?.first("pPr")
                at = st.runAttributes(p?.first("r")?.first("rPr") ?? p?.first("endParaRPr"), pPr); style = st
            }
        }
        if isFree, !masterMode {
            s.has = true; s.free = true
            s.font = Habit.text("font").map { f in renderer?.ctx.typeface(f) ?? f } ?? renderer?.ctx.minor ?? ""
            s.size = Habit.text("size") ?? "18"
            s.bold = Habit.flag("bold", false); s.italic = Habit.flag("italic", false); s.underline = Habit.flag("under", false)
            return s
        }
        guard let a = at, let st = style else { return s }
        s.has = true
        if let f = a[.font] as? NSFont {
            s.font = f.familyName ?? ""
            let v = Double(f.pointSize) / max(0.01, st.scale)
            s.size = abs(v - v.rounded()) < 0.05 ? String(Int(v.rounded())) : String(format: "%.1f", v)
            let t = NSFontManager.shared.traits(of: f)
            s.bold = t.contains(.boldFontMask); s.italic = t.contains(.italicFontMask)
        }
        s.shadow = (a[.pxShadow] as? GlyphShadow)?.spec ?? ShadowSpec()
        s.underline = a[.underlineStyle] != nil; s.strike = a[.strikethroughStyle] != nil
        let ps = st.paragraphStyle(pPr, size: 18)
        s.align = ps.0.alignment == .center ? "ctr" : (ps.0.alignment == .right ? "r" : (ps.0.alignment == .justified ? "just" : "l"))
        if let k = mathSide { s.align = k == .left ? "l" : (k == .right ? "r" : "ctr") }
        s.numbered = ps.auto != nil; s.bullet = ps.1 != nil && !s.numbered
        let auto = (ps.auto ?? "").split(separator: "|").map(String.init)
        s.mark = auto.first ?? ps.1?.text ?? ""
        s.start = auto.count > 1 ? Int(auto[1]) ?? 1 : 1
        s.markSize = st.markSize(pPr)
        s.anchor = st.body("anchor") ?? "t"
        return s
    }

    // MARK: Буфер обмена

    func copy() {
        guard let p = part else { return }
        if selection.isEmpty { copySlide(); return }
        guard let t = spTree, let r = renderer else { return }
        let nodes = selection.sorted().map { t.kids[$0].copy() }
        // Заполнитель на новом месте должен помнить свой размер
        for (n, i) in zip(nodes, selection.sorted()) where Ctx.ph(n) != nil { if let f = r.topFrame(i) { Editor.setFrame(n, f) } }
        var rels: [String: (Rel, Blob?)] = [:]
        for n in nodes { n.walk { x in for a in x.attrs where a.k.hasPrefix("r:") { if let rel = deck.rel(p, id: a.v) { rels[a.v] = (rel, deck.blob(rel.target)) } } } }
        let pb = NSPasteboard.general
        pb.clearContents()
        let text = nodes.map { n in Editor.text(n) }.filter { !$0.isEmpty }.joined(separator: "\n")
        pb.setString(text.isEmpty ? " " : text, forType: .string)
        Clip.slide = nil
        cutting = []
        Clip.current = Clip(nodes: nodes, rels: rels, deck: deck, change: pb.changeCount)
    }
    private static func text(_ n: XNode) -> String {
        var l: [String] = []
        n.walk { if $0.local == "p", $0.name.hasPrefix("a:") { l.append($0.all("r").map { $0.first("t")?.innerText ?? "" }.joined()) } }
        return l.joined(separator: "\n")
    }
    func cut() { guard !selection.isEmpty else { cutSlide(); return }; copy(); deleteSelected() }

    func paste(_ shift: Double = 12) {
        let pb = NSPasteboard.general
        if let s = Clip.slide, s.change == pb.changeCount {
            if masterMode { NSSound.beep(); return }
            if s.deck !== deck { insertSlides(s.deck, s.parts.filter { s.deck.exists($0) }, keep: false); return }      // слайды из другой открытой презентации
            guard s.parts.allSatisfy({ slides.contains($0) }) else { NSSound.beep(); return }
            if s.cut {
                let l = slides
                moveSlides(s.parts.compactMap { l.firstIndex(of: $0) }, (chosen.last ?? index) + 1)
                Clip.slide?.cut = false        // следующая вставка сделает уже копию
                cutting = []
                picked = Set(s.parts)
                if let p = s.parts.first, let i = slides.firstIndex(of: p) { go(i, keep: true) }
                return
            }
            edit("Вставка слайда") {
                let first = (chosen.last ?? index) + 1
                for (k, p) in s.parts.enumerated() {
                    var memo: [String: String] = [:]
                    let new = deck.deepCopy(p, &memo)
                    deck.registerCopy(new, at: min(first + k, slides.count))
                }
                index = min(first, max(0, slides.count - 1)); selection = []
                picked = Set(slides[index..<min(slides.count, index + s.parts.count)])
            }
            return
        }
        if let c = Clip.current, c.change == pb.changeCount, let p = part {
            edit("Вставка") {
                var map: [String: String] = [:], bad = Set<String>()
                for (id, v) in c.rels {
                    let (rel, blob) = v
                    if rel.external { map[id] = deck.addRel(p, kind: rel.kind, target: rel.target, external: true, fullType: rel.type) }
                    else if ["image", "slide"].contains(rel.kind) {
                        if rel.kind == "slide" { if c.deck === deck, deck.exists(rel.target) { map[id] = deck.addRel(p, kind: "slide", target: rel.target) } else { bad.insert(id) } }
                        else if let b = blob, let d = try? b.bytes() { map[id] = deck.addRel(p, kind: "image", target: c.deck === deck && deck.exists(rel.target) ? rel.target : deck.addImage(d, ext: (rel.target as NSString).pathExtension.lowercased())) }
                        else { bad.insert(id) }
                    } else if rel.kind == "customXml", let b = blob, b.tree?.local == "ink" {
                        let ink = deck.freeName(like: Deck.dir(deck.presPart) + "ink/ink1.xml")
                        deck.put(ink, b, contentType: Ink.type)
                        map[id] = deck.addRel(p, kind: "customXml", target: ink)
                    } else if c.deck === deck, deck.exists(rel.target) {
                        var memo: [String: String] = [:]
                        map[id] = deck.addRel(p, kind: rel.kind, target: ["media", "audio", "video"].contains(rel.kind) ? rel.target : deck.deepCopy(rel.target, &memo), fullType: rel.type)
                    } else { bad.insert(id) }
                }
                guard let t = deck.edit(p).at("cSld/spTree") else { return }
                var sel = Set<Int>(), id = nextID()
                let layout = deck.related(p, "slideLayout")
                for src in c.nodes {
                    let n = src.copy()
                    var ok = true
                    n.walk { x in
                        for (k, a) in x.attrs.enumerated() where a.k.hasPrefix("r:") { if bad.contains(a.v) { ok = false } else if let m = map[a.v] { x.attrs[k].v = m } }
                    }
                    if !ok { NSSound.beep(); continue }
                    // Второй такой же заполнитель на слайде недопустим: копия становится обычной надписью
                    if let ph = Ctx.ph(n), t.elements.contains(where: { Ctx.ph($0).map { Ctx.samePh($0, ph) } ?? false }) || layout == nil { Editor.detach(n, renderer?.ctx) }
                    var ids: [String: String] = [:]
                    n.walk { x in if x.local == "cNvPr", let o = x["id"] { ids[o] = String(id); x["id"] = String(id); id += 1; x.first("extLst")?.kids.removeAll { $0.descend("creationId") != nil }; if x.first("extLst")?.elements.isEmpty == true { x.remove("extLst") } } }
                    n.walk { x in if ["stCxn", "endCxn"].contains(x.local), let o = x["id"], let v = ids[o] { x["id"] = v } }
                    Editor.shift(n, shift)
                    let at = t.kids.firstIndex(where: { $0.local == "extLst" }) ?? t.kids.count
                    t.kids.insert(n, at: at); sel.insert(at)
                }
                selection = sel
            }
            return
        }
        if let u = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            if VideoFile.fits(u) { addVideo(u); return }
            if SoundFile.fits(u) { insertSound(u); return }
            if let d = try? Data(contentsOf: u), NSImage(data: d) != nil { addPicture(d, u.pathExtension); return }
        }
        if let d = pb.data(forType: .png) { addPicture(d, "png"); return }
        if let x = pb.string(forType: FormulaModel.clip) { addFormula(Equation.node(OMML.read(XNode.make(x)), nil, alone: true)); return }
        if pb.string(forType: .string) == nil, let d = pb.data(forType: .tiff) { addPicture(d, "tiff_"); return }
        if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let z = deck.size, w = min(420, Double(z.width) * 0.8)
            edit("Вставка") {
                addShape("text", Frame(x: (Double(z.width) - w) / 2, y: Double(z.height) * 0.4, w: w, h: 29))
                guard let p = part, let i = selection.first, let n = deck.edit(p).at("cSld/spTree")?.kids[i], let b = n.first("txBody") else { return }
                let look = b.first("p")?.first("endParaRPr")?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU")])
                look.name = "a:rPr"
                b.kids.removeAll { $0.local == "p" }
                for l in s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines) {
                    b.kids.append(XNode("a:p", [], l.isEmpty ? [] : [XNode("a:r", [], [look.copy(), XNode("a:t", [], [.textNode(l)])])]))
                }
                if let r = renderer { Editor.fit(r.ctx, n, b) }
            }
            return
        }
        NSSound.beep()
    }

    private static func detach(_ n: XNode, _ ctx: Ctx?) {
        guard let nv = n.elements.first?.first("nvPr") else { return }
        nv.remove("ph")
        if let pr = n.first("spPr"), pr.first("prstGeom") == nil, pr.first("custGeom") == nil {
            pr.insert(XNode("a:prstGeom", [(k: "prst", v: "rect")], [XNode("a:avLst")]), before: Array(Ctx.fillNames) + fillBefore)
        }
        if n.local == "sp" { n.elements.first?.first("cNvSpPr")?.remove("spLocks") }
    }

    private static func shift(_ n: XNode, _ d: Double) {
        if n.local == "AlternateContent" { for b in n.elements { for k in b.elements { shift(k, d) } }; return }
        for o in [n.at("spPr/xfrm/off"), n.at("grpSpPr/xfrm/off"), n.at("xfrm/off")].compactMap({ $0 }) {
            o["x"] = String((o.int("x") ?? 0) + emu(d)); o["y"] = String((o.int("y") ?? 0) + emu(d))
        }
    }

    func duplicate() {
        if selection.isEmpty { duplicateSlide(); return }
        let pb = NSPasteboard.general, old = pb.string(forType: .string)
        copy(); paste()
        pb.clearContents(); if let o = old { pb.setString(o, forType: .string) }
    }

    func selectAll() {
        if sorting { picked = Set(slides); return }
        selection = Set((spTree?.kids ?? []).indices.filter { ["sp", "pic", "grpSp", "graphicFrame", "cxnSp", "AlternateContent"].contains(spTree!.kids[$0].local) })
        canvas?.needsDisplay = true
    }

    // MARK: Перенос стиля

    struct Painter { var shape: [XNode]; var run: XNode?; var fromText: Bool }
    /// Кисть остаётся в руке после первого мазка (двойной щелчок по кнопке)
    var painterLocked: Bool { get { lockedPainter } set { lockedPainter = newValue } }

    /// Стиль под курсором, у выделенных слов или у всего объекта
    private func grab() -> Painter? {
        if let c = canvas, c.isEditing, let at = c.currentAttributes, let st = c.style {
            let box = (at[.pxRun] as? XBox)?.node
            let r = box.flatMap { ["rPr", "endParaRPr"].contains($0.local) ? $0 : $0.first("rPr") }
            return Painter(shape: [], run: st.effectiveRun(r, (at[.pxPara] as? XBox)?.node), fromText: true)
        }
        guard let k = spTree?.kids, let i = selection.sorted().first, i < k.count, let r = renderer, let n = leaves(k[i]).first else { return nil }
        let body = n.first("txBody") ?? n.at("graphic/graphicData/tbl/tr/tc/txBody")
        var run: XNode?
        if let b = body {
            let st = n.local == "sp" ? TextStyle(r.ctx, shape: n, part: r.ctx.part) : TextStyle(r.ctx, cell: b, color: nil, bold: nil)
            let p = b.all("p").first(where: { $0.first("r") != nil }) ?? b.first("p")
            run = st.effectiveRun(p?.first("r")?.first("rPr") ?? p?.first("endParaRPr"), p?.first("pPr"))
        }
        let shape = n.local == "sp" ? [n.first("spPr")?.copy() ?? XNode("p:spPr"), n.first("style")?.copy() ?? XNode("none")] : []
        return Painter(shape: shape, run: run, fromText: false)
    }

    /// Кнопка-кисть: щелчок — взять стиль на один раз, двойной — красить, пока не нажмут Esc, ещё щелчок — убрать
    func pickFormat() {
        let double = (NSApp.currentEvent?.clickCount ?? 1) >= 2
        if tool == "painter" { if double { painterLocked = true } else { tool = nil }; return }
        guard let p = grab() else { NSSound.beep(); return }
        painter = p
        painterLocked = false
        tool = "painter"
    }
    func painted() { if !painterLocked { tool = nil } }

    func copyStyle() { if let p = grab() { painter = p } else { NSSound.beep() } }
    func pasteStyle() {
        guard let p = painter else { NSSound.beep(); return }
        if let c = canvas, c.isEditing { if let r = p.run { c.selectWordIfNeeded(); run(.replace(r)) } } else { applyFormat() }
    }

    /// На выбранные объекты целиком
    func applyFormat() {
        guard let f = painter, let r = renderer else { return }
        withSelected("Формат по образцу") { ns in
            if f.shape.count == 2 {
                for n in ns.flatMap({ leaves($0) }) where n.local == "sp" {
                    let pr = n.ensure("p:spPr", before: ["style", "txBody", "extLst"])
                    pr.kids.removeAll { Ctx.fillNames.contains($0.local) || ["ln", "effectLst", "scene3d", "sp3d"].contains($0.local) }
                    for k in f.shape[0].elements where Ctx.fillNames.contains(k.local) || ["ln", "effectLst", "scene3d", "sp3d"].contains(k.local) {
                        if k.local == "blipFill" { continue }
                        let b: [String]
                        switch k.local {
                        case "ln": b = Array(Editor.fillBefore.dropFirst())
                        case "effectLst": b = Array(Editor.fillBefore.dropFirst(3))
                        case "scene3d": b = ["sp3d", "extLst"]
                        case "sp3d": b = ["extLst"]
                        default: b = Editor.fillBefore
                        }
                        pr.insert(k.copy(), before: b)
                    }
                    n.remove("style")
                    if f.shape[1].local == "style" { n.insert(f.shape[1].copy(), before: ["txBody", "extLst"]) }
                }
            }
            guard let run = f.run else { return }
            for (n, b) in bodies(ns) {
                for p in b.all("p") {
                    for k in p.elements where ["r", "br", "fld"].contains(k.local) { RunEdit.replace(run).apply(k.ensure("a:rPr", before: ["pPr", "t"]), currentSize: 18) }
                    RunEdit.replace(run).apply(p.ensure("a:endParaRPr"), currentSize: 18)
                }
                Editor.fit(r.ctx, n, b)
            }
        }
        painted()
    }

    // MARK: Дизайн и переходы

    static let palettes: [(name: String, colors: [String])] = [
        ("Спокойная", ["000000", "FFFFFF", "22384F", "EEF1F4", "2F6DB5", "D9653B", "3E9C7A", "E0A82E", "7A5BA6", "4AA3B8", "1F5FBF", "7A5BA6"]),
        ("Морская", ["0B1F2A", "FFFFFF", "0F4C5C", "E8F3F3", "14808C", "F2A541", "5FAD8E", "E4572E", "356AA0", "8AC6D0", "0F6E8C", "6A5D8C"]),
        ("Лесная", ["1B2A1F", "FFFFFF", "2F4B36", "F2F4EA", "4B7F52", "C98B2B", "8FAE5D", "A5502F", "5B7C99", "C9B458", "2E6E4E", "7A6652"]),
        ("Закат", ["2B1B2E", "FFFFFF", "5B2A4B", "FBF1EC", "C8436B", "F08A4B", "7B4B94", "F3C04B", "4D7EA8", "E07A7A", "A8325A", "6D4C7D"]),
        ("Графит", ["1A1A1A", "FFFFFF", "3A3F44", "F0F0F0", "50575E", "2C7BE5", "8A9299", "E0A100", "5C9E6E", "B5483A", "2C6BC2", "6B5B95"]),
        ("Тёмная", ["F2F4F7", "1B1F27", "C9D2DE", "2A303B", "5AA2F2", "F2946B", "63C6A0", "F0C75E", "B08CE0", "6FC4D8", "8CC0FF", "C6A9EE"]),
    ]
    func setPalette(_ i: Int) {
        commit()
        let names = ["dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink"]
        edit("Цвета темы") {
            for m in deck.masters {
                guard let th = deck.related(m, "theme"), let cs = deck.edit(th).at("themeElements/clrScheme") else { continue }
                cs["name"] = T(Editor.palettes[i].name)
                cs.kids = zip(names, Editor.palettes[i].colors).map { XNode("a:" + $0.0, [], [XNode("a:srgbClr", [(k: "val", v: $0.1)])]) } + cs.kids.filter { $0.local == "extLst" }
            }
        }
    }
    func setFonts(_ major: String, _ minor: String) {
        commit()
        edit("Шрифты темы") {
            for m in deck.masters {
                guard let th = deck.related(m, "theme"), let fs = deck.edit(th).at("themeElements/fontScheme") else { continue }
                for (k, v) in [("majorFont", major), ("minorFont", minor)] {
                    guard let l = fs.at(k + "/latin") else { continue }
                    l.attrs = [(k: "typeface", v: v)]
                }
            }
        }
    }

    // MARK: Заметки
    var notes: String { part.map { deck.notesText($0) } ?? "" }
    func setNotes(_ s: String, slide: String) {
        guard !masterMode, deck.exists(slide), s != deck.notesText(slide) else { return }
        edit("Заметки") { deck.setNotes(slide, s) }
    }
}

extension Deck {
    func registerCopy(_ part: String, at i: Int) { registerSlidePublic(part, at: i) }
}

/// Миниатюры: деревья неизменяемы, поэтому картинка пересчитывается только при настоящем изменении
enum Thumbs {
    private struct Entry { let trees: [XNode]; let number: Int; let image: NSImage }
    private static var cache: [String: Entry] = [:]
    static func flush() { cache = [:] }
    static func image(_ d: Deck, _ part: String, _ number: Int, wide: Bool = false) -> NSImage? {
        let c = Ctx(d, part)
        let trees = [c.slide, c.layout, c.master, c.theme, d.pres.first("sldSz")].compactMap { $0 } + d.rels(part).filter { $0.kind == "chart" }.compactMap { d.tree($0.target) }
        let key = "\(UInt(bitPattern: ObjectIdentifier(d).hashValue))" + part + (wide ? "+" : "")
        if let e = cache[key], e.number == number, e.trees.count == trees.count, zip(e.trees, trees).allSatisfy({ $0 === $1 }) { return e.image }
        guard let i = Renderer.image(d, part, number: number, width: wide ? 420 : 190) else { return nil }
        if cache.count > 600 { cache = [:] }
        cache[key] = Entry(trees: trees, number: number, image: i)
        return i
    }
}
