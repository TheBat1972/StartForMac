// Действия с рукописным рисунком: добавить, стереть, перекрасить, превратить в фигуру или в текст.
import AppKit
import Vision

extension FBox {
    /// Следующий номер объекта для Word: должны отличаться у всех рисунков документа
    static func fresh() -> Int { Int.random(in: 1000...9_999_999) }
}

extension Editor {
    /// Лист, который сейчас перед глазами
    private var seen: Int {
        let y = pages.visibleRect.midY
        return pages.sheets.indices.min { abs(pages.sheets[$0].frame.midY - y) < abs(pages.sheets[$1].frame.midY - y) } ?? 0
    }
    var chosenAny: Bool { picked != nil || !many.isEmpty }
    /// Рисунки от руки: выбранные, а если не выбрано ничего — все на листе перед глазами
    var inks: [FSpot] {
        guard pages != nil else { return [] }
        let l = pages.spots.filter { $0.box.ink }
        if !many.isEmpty { return l.filter { many.contains($0.box.uid) } }
        if let k = picked { return l.filter { $0.box.uid == k } }
        if l.isEmpty { return [] }
        let n = seen
        return l.filter { $0.sheet == n }
    }
    var pickedInk: InkBrush? { chosenAny ? inks.first.flatMap { inkTraces($0)?.first?.brush } : nil }

    /// Линии рисунка в координатах листа
    func inkTraces(_ s: FSpot) -> [InkTrace]? {
        guard s.box.ink, let c = Ink.content(s.box.node), let d = Ink.drawing(book.pack, scene.part, c) else { return nil }
        return d.placed(Frame(s.rect, s.place))
    }

    // MARK: Запись

    /// Место новой записи: абзац и расстояние до него — как у любого рисунка на листе
    func settle(_ n: XNode, _ f: Frame, _ sheet: Int, like s: FSpot?, up: Double = 0, wrap: Bool = false) -> (FBox, Int) {
        var p = s?.place ?? Place()
        if s == nil { p.kind = wrap ? "square" : "none"; p.z = (pages.spots.map { $0.place.z }.max() ?? 251657216) + 1024 * (up + 1) }
        p.w = f.w; p.h = f.h; p.angle = f.rot; p.flipH = f.flipH; p.flipV = f.flipV; p.hAlign = nil; p.vAlign = nil
        let r = NSRect(x: f.x, y: f.y, width: f.w, height: f.h)
        let (par, x, y) = anchor(FSpot(box: FBox(n), par: s?.par ?? 0, sheet: sheet, rect: r, place: p), sheet, r, p.moves || s == nil)
        if let a = x, let b = y { p.hRel = "column"; p.x = a; p.vRel = "paragraph"; p.y = b } else { p.hRel = "page"; p.vRel = "page"; p.x = f.x; p.y = f.y }
        p.write(n)
        return (FBox(n, uid: s?.box.uid, page: p.moves ? nil : sheet, note: s != nil ? s?.box.note : FBox.words(n).map { TBox(note: $0, book, scene.part) }), par)
    }
    private func inkBox(_ t: [InkTrace], _ sheet: Int, like s: FSpot? = nil) -> (FBox, Int)? {
        let f = Ink.frame(t), pad = InkTrace.reach(t) + 1, part = scene.part
        guard !t.isEmpty, let png = Ink.picture(t, Ink.wide(f, pad)) else { return nil }
        let data = book.pack.addPart(Ink.write(t), "word/ink/ink", "xml", Ink.type)
        let n = Ink.node(id: FBox.fresh(), rid: book.pack.addRel(part, kind: "customXml", target: data), image: book.pack.addRel(part, kind: "image", target: book.pack.addImage(png, "png")), f.w, f.h, pad)
        return settle(n, f, sheet, like: s)
    }
    private func shapeBox(_ f: InkShape.Found, _ b: InkBrush, _ sheet: Int, _ up: Double = 0) -> (FBox, Int) {
        let x = InkShape.node(f, id: FBox.fresh(), b)
        return settle(x.node, x.frame, sheet, like: nil, up: up)
    }
    /// Одни объекты листа уходят, другие приходят — одним шагом отмены. Тот же номер — тот же объект в новом виде
    func swapBoxes(_ name: String, _ gone: Set<Int>, _ add: [(FBox, Int)]) {
        let new = gone.union(add.map { $0.0.uid }), have = pages.boxes().filter { new.contains($0.box.uid) }
        var jobs: [Int: [FBox]] = [:]
        for p in Set(have.map { $0.par.location } + add.map { scene.store.par($0.1).location }) { jobs[p] = floats(p) }
        for h in have where !add.contains(where: { $0.0.uid == h.box.uid && scene.store.par($0.1).location == h.par.location }) { jobs[h.par.location]?.removeAll { $0.uid == h.box.uid } }
        for (b, p0) in add {
            let p = scene.store.par(p0).location
            if let i = jobs[p]?.firstIndex(where: { $0.uid == b.uid }) { jobs[p]?[i] = b } else { jobs[p]?.append(b) }
        }
        let u = undo
        u?.beginUndoGrouping()
        for (p, l) in jobs { put(l, p, name) }
        u?.endUndoGrouping()
        many = many.filter { k in pages.spots.contains { $0.box.uid == k } }
        if let k = picked, !pages.spots.contains(where: { $0.box.uid == k }) { picked = nil }
        inkTick += 1
        update()
    }

    func addInk(_ t: [InkTrace], _ sheet: Int) { if let b = inkBox(t, sheet) { swapBoxes("Рисование", [], [b]) } }

    /// Цвет, толщина или вид уже нарисованного
    func restyleInk(_ f: (inout InkBrush) -> Void) {
        guard chosenAny else { return }
        for s in inks {
            guard var t = styling[s.box.uid] ?? inkTraces(s) else { continue }
            for k in t.indices { f(&t[k].brush) }
            styling[s.box.uid] = t
            pages.floats[s.box.uid]?.live = t
        }
        stylist?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.styleNow() }
        stylist = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    /// Новый вид линий попадает в документ одним шагом, а не на каждое движение ползунка
    func styleNow() {
        stylist?.cancel(); stylist = nil
        guard !styling.isEmpty else { return }
        let l = styling
        styling = [:]
        let add = pages.spots.compactMap { s in l[s.box.uid].flatMap { inkBox($0, s.sheet, like: s) } }
        if !add.isEmpty { swapBoxes("Изменить рисунок", [], add) }
    }

    // MARK: Несколько сразу

    func pickMany(_ s: Set<Int>) {
        if picked != nil { picked = nil }
        many = s
        openTab("draw")
        update()
        group.sync()
        group.window?.makeFirstResponder(group)
    }
    func moveMany(_ dx: CGFloat, _ dy: CGFloat) {
        styleNow()
        var add: [(FBox, Int)] = []
        for s in pages.spots where many.contains(s.box.uid) {
            let r = s.rect.offsetBy(dx: dx, dy: dy), n = s.box.node.copy()
            add.append(settle(n, Frame(r, s.place), s.sheet, like: s))
        }
        if !add.isEmpty { swapBoxes("Перемещение рисунка", [], add) }
    }
    func deleteInk() {
        let l = chosenAny ? Set(pages.spots.filter { ($0.box.uid == picked || many.contains($0.box.uid)) && !$0.place.locked }.map { $0.box.uid }) : []
        guard !l.isEmpty else { NSSound.beep(); return }
        unpick()
        swapBoxes("Удаление рисунка", l, [])
        focusText()
    }

    // MARK: Ластик

    /// Отрезок пути ластика. whole — линия исчезает целиком, иначе только то, чего коснулись. Документ меняется один раз, когда ластик поднимут
    func eraseInk(_ a: CGPoint, _ b: CGPoint, _ r: Double, whole: Bool, _ sheet: Int, _ rest: inout [Int: [InkTrace]]) {
        let path = R(Double(min(a.x, b.x)), Double(min(a.y, b.y)), Double(abs(a.x - b.x)), Double(abs(a.y - b.y))), far = CGFloat(r + 40)
        for s in pages.spots where s.sheet == sheet && s.box.ink && !s.place.locked {
            guard s.hull.insetBy(dx: -far, dy: -far).intersects(path.insetBy(dx: -1, dy: -1)), let list = rest[s.box.uid] ?? inkTraces(s) else { continue }
            var out: [InkTrace] = [], hit = false
            for t in list {
                let reach = r + t.brush.width / 2 * (whole ? 1 : 0.6)
                guard t.near(a, b, reach) else { out.append(t); continue }
                hit = true
                if !whole { out += Editor.cut(t, a, b, reach) }
            }
            if hit { rest[s.box.uid] = out; pages.floats[s.box.uid]?.live = out }
        }
    }

    /// Остаток линии: куски, которых ластик не коснулся
    private static func cut(_ t: InkTrace, _ a: CGPoint, _ b: CGPoint, _ r: Double) -> [InkTrace] {
        // Между точками быстрой линии бывает большое расстояние: добавляем промежуточные, чтобы край был ровным
        var dense: [InkPoint] = []
        let step = max(0.5, r / 4)
        for (i, q) in t.pts.enumerated() {
            if i > 0 {
                let o = t.pts[i - 1], n = min(400, Int(hypot(q.x - o.x, q.y - o.y) / step))
                if n > 1 { for s in 1..<n { let u = Double(s) / Double(n); dense.append(InkPoint(P(o.x + (q.x - o.x) * u, o.y + (q.y - o.y) * u), o.f + (q.f - o.f) * u)) } }
            }
            dense.append(q)
        }
        var out: [InkTrace] = [], now: [InkPoint] = []
        func close() { if now.count > 1 { out.append(InkTrace(pts: now, brush: t.brush)) }; now = [] }
        for q in dense { if Ink.distance(q.p, a, b) > r { now.append(q) } else { close() } }
        close()
        return out
    }

    /// Ластик подняли
    func finishErasing(_ rest: [Int: [InkTrace]]) {
        var add: [(FBox, Int)] = [], gone = Set<Int>()
        for s in pages.spots {
            guard let l = rest[s.box.uid] else { continue }
            if l.isEmpty { gone.insert(s.box.uid) } else if let b = inkBox(l, s.sheet, like: s) { add.append(b) }
        }
        dropErasing(rest)
        swapBoxes("Стереть", gone, add)
    }
    func dropErasing(_ rest: [Int: [InkTrace]]) { for k in rest.keys { pages.floats[k]?.live = nil } }

    // MARK: В фигуру

    /// true — линия узнана и вместо неё появилась фигура
    func addShape(from t: InkTrace, _ sheet: Int) -> Bool {
        guard let f = InkShape.find(t.pts.map { $0.p }) else { return false }
        swapBoxes("Фигура", [], [shapeBox(f, t.brush, sheet)])
        return true
    }

    func inkToShape() {
        struct Line { var p: [CGPoint]; let ids: Set<Int>, brush: InkBrush }
        var left: [Int: Int] = [:], lines: [Line] = []
        let list = inks
        guard let sheet = list.first?.sheet else { return }
        for s in list where s.sheet == sheet { let l = inkTraces(s) ?? [], i = s.box.uid; left[i] = l.count; for t in l { lines.append(Line(p: t.pts.map { $0.p }, ids: [i], brush: t.brush)) } }
        // Стрелка из двух движений: прямая и уголок у её конца. Иначе уголок приклеился бы к прямой как её продолжение
        var found: [(InkShape.Found, InkBrush, [Line])] = [], used = Set<Int>()
        for (h, hook) in lines.enumerated() {
            guard let tip = InkShape.hook(hook.p) else { continue }
            let l = InkShape.length(hook.p)
            let near = lines.indices.filter { !used.contains($0) && $0 != h }.compactMap { s -> (Int, CGPoint, CGPoint)? in
                guard case .line(let a, let b, arrow: false)? = InkShape.find(lines[s].p), InkShape.gap(a, b) > l * 0.6 else { return nil }
                if InkShape.gap(b, tip) < l * 0.3 { return (s, a, b) }
                return InkShape.gap(a, tip) < l * 0.3 ? (s, b, a) : nil
            }
            if let (s, a, _) = near.first { found.append((.line(a, tip, arrow: true), lines[s].brush, [lines[s], hook])); used.insert(s); used.insert(h) }
        }
        // Фигура из нескольких движений: линии, у которых сходятся концы, сшиваются в одну
        var joined: [(line: Line, all: [Line])] = lines.indices.filter { !used.contains($0) }.map { (line: lines[$0], all: [lines[$0]]) }
        var again = true
        while again {
            again = false
            search: for i in joined.indices {
                for j in joined.indices where j > i {
                    let a = joined[i].line.p, b = joined[j].line.p
                    guard let a0 = a.first, let a1 = a.last, let b0 = b.first, let b1 = b.last else { continue }
                    let tol = max(6, 0.14 * min(InkShape.length(a), InkShape.length(b)))
                    var q: [CGPoint]?
                    if InkShape.gap(a1, b0) < tol { q = a + b } else if InkShape.gap(a1, b1) < tol { q = a + b.reversed() }
                    else if InkShape.gap(a0, b0) < tol { q = a.reversed() + b } else if InkShape.gap(a0, b1) < tol { q = b + a }
                    guard let p = q else { continue }
                    joined[i].line.p = p
                    joined[i].all += joined[j].all
                    joined.remove(at: j)
                    again = true
                    break search
                }
            }
        }
        for g in joined {
            if let f = InkShape.find(g.line.p) { found.append((f, g.line.brush, g.all)) }
            else if g.all.count > 1 { for l in g.all { if let f = InkShape.find(l.p) { found.append((f, l.brush, [l])) } } }   // вместе не похоже ни на что — пробуем по одной
        }
        for (_, _, l) in found { for x in l { for i in x.ids { left[i, default: 0] -= 1 } } }
        let gone = Set(left.filter { $0.value <= 0 }.keys)
        // Объект из нескольких линий меняется, только если узнаны все
        let ok = found.filter { $0.2.allSatisfy { $0.ids.isSubset(of: gone) } }
        guard !ok.isEmpty else { Editor.sorry("Фигура не узнана", "Обведите замкнутый контур, прямую или стрелку. Узнаются овал, прямоугольник, ромб, треугольник и многоугольники."); return }
        var add: [(FBox, Int)] = []
        for f in ok { add.append(shapeBox(f.0, f.1, sheet, Double(add.count))) }
        unpick()
        swapBoxes("Преобразовать в фигуру", gone, add)
        let new = Set(add.map { $0.0.uid })
        if new.count == 1 { pick(new.first) } else { pickMany(new) }
    }

    private static func sorry(_ t: String, _ info: String) {
        let a = NSAlert()
        a.messageText = T(t); a.informativeText = T(info)
        a.runModal()
    }

    // MARK: В текст

    func inkToText() {
        let list = inks.filter { $0.sheet == inks.first?.sheet }, all = list.flatMap { inkTraces($0) ?? [] }
        guard !all.isEmpty, let sheet = list.first?.sheet else { return }
        let box = InkTrace.bounds(all), pad = Double(max(box.width, box.height)) * 0.06 + 12
        let area = box.insetBy(dx: CGFloat(-pad), dy: CGFloat(-pad))
        // Чёрным по белому и крупно: так почерк читается лучше всего
        let k = min(6, max(1, 2000 / Double(max(area.width, area.height))))
        let w = Int(Double(area.width) * k), h = Int(Double(area.height) * k)
        guard w > 8, h > 8, let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        cg.setFillColor(gray: 1, alpha: 1); cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
        cg.translateBy(x: 0, y: CGFloat(h)); cg.scaleBy(x: CGFloat(k), y: CGFloat(-k)); cg.translateBy(x: -area.minX, y: -area.minY)
        cg.setFillColor(gray: 0, alpha: 1)
        for t in all {
            var b = t
            b.brush.look = .pen; b.brush.width = min(max(b.brush.width, 1.5), 4)
            cg.addPath(Ink.outline(b)); cg.fillPath()
        }
        guard let image = cg.makeImage() else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let q = VNRecognizeTextRequest()
            q.recognitionLevel = .accurate
            q.usesLanguageCorrection = true
            let can = (try? q.supportedRecognitionLanguages()) ?? []
            let want = ["ru-RU", "en-US"].filter { can.contains($0) }
            if !want.isEmpty { q.recognitionLanguages = want }
            try? VNImageRequestHandler(cgImage: image, options: [:]).perform([q])
            let lines = (q.results ?? []).compactMap { r in r.topCandidates(1).first.map { (text: $0.string, box: r.boundingBox) } }.sorted { $0.box.midY > $1.box.midY }
            DispatchQueue.main.async {
                guard let e = self, list.allSatisfy({ s in e.pages.spots.contains { $0.box === s.box } }) else { return }     // за это время рисунок изменили
                guard !lines.isEmpty else {
                    Editor.sorry("Текст не прочитан", can.contains("ru-RU") ? "Попробуйте писать крупнее и разборчивее, печатными буквами." : "Русский рукописный текст эта версия macOS читать не умеет, только латиницу."); return
                }
                e.putText(lines.map { $0.text }, Set(list.map { $0.box.uid }), box, sheet, all[0].brush)
            }
        }
    }

    /// Прочитанное становится обычными абзацами там, где было написано
    private func putText(_ lines: [String], _ gone: Set<Int>, _ box: CGRect, _ sheet: Int, _ b: InkBrush) {
        unpick(); goHome()
        let to = anchor(FSpot(box: FBox(XNode("w:r")), par: 0, sheet: sheet, rect: box, place: Place()), sheet, box, true).0
        let u = undo
        u?.beginUndoGrouping()
        swapBoxes("Преобразовать в текст", gone, [])
        focusText()
        let p = store.par(to), next = NSMaxRange(p), text = lines.joined(separator: "\n")
        var at = p.location, s = text
        if p.length > 1 {
            // Новые абзацы встают после того, у которого было написано
            if next < store.length, store.path(next).list.isEmpty, store.path(p.location).list.isEmpty { at = next; s = text + "\n" } else { at = next - 1; s = "\n" + text }
        }
        pane?.setSelectedRange(NSRange(location: at, length: 0))
        pane?.insertText(s, replacementRange: NSRange(location: at, length: 0))
        pane?.setSelectedRange(NSRange(location: at + (s.hasPrefix("\n") ? 1 : 0), length: (text as NSString).length))
        if !b.look.own, b.look != .marker, b.hex != "000000" { color(.rgb(b.hex)) }
        u?.endUndoGrouping()
        if let v = pane { v.scrollRangeToVisible(v.selectedRange()) }
    }
}
