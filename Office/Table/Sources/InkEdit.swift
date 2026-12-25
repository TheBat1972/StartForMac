// Действия с рукописным рисунком: добавить, стереть, перекрасить, превратить в ровную фигуру или в текст ячеек.
import AppKit
import Vision

extension Art {
    /// Поворот и отражение рисунка от руки
    func spin(_ f: Frame) -> Frame {
        guard let x = kind == .ink ? InkKit.content(anchor)?.first("xfrm") : (Figure.node(anchor) ?? anchor.first("pic"))?.first("spPr")?.first("xfrm") else { return f }
        var g = f
        g.rot = (x.dbl("rot") ?? 0) / 60000; g.flipH = x.flag("flipH") ?? false; g.flipV = x.flag("flipV") ?? false
        if kind != .ink, Art.sideways(g.rot) { g.x = f.x + (f.w - f.h) / 2; g.y = f.y + (f.h - f.w) / 2; g.w = f.h; g.h = f.w }
        return g
    }
}

extension Editor {
    /// Выделенное лассо
    var bunch: [Art] { many.isEmpty ? [] : sheet.d.arts.filter { many.contains($0.id) } }
    var chosenAny: Bool { art != nil || !bunch.isEmpty }
    /// Рисунки от руки: выбранные, а если не выбрано ничего — все, что сейчас видны
    var inks: [Art] {
        let l = sheet.d.arts.filter { $0.kind == .ink }
        if !many.isEmpty { return l.filter { many.contains($0.id) } }
        if let a = art { return l.filter { $0.id == a.id } }
        return l.filter { grid?.sees($0) ?? false }
    }
    var pickedInk: InkBrush? { chosenAny ? inks.first.flatMap { inkTraces($0)?.first?.brush } : nil }
    /// Взять в руку перо, ластик или лассо из меню; второй раз — положить
    func hold(_ t: String) {
        unpick()
        if tab != "draw" { tab = "draw" }
        tool = tool == t ? nil : t
    }
    func unpick() { if !many.isEmpty { many = [] }; pickArt(nil); grid?.needsDisplay = true }
    func focusGrid() { if !InkHand.on(tool), let g = grid { g.window?.makeFirstResponder(g) } }

    /// Линии рисунка в пунктах листа
    func inkTraces(_ a: Art) -> [InkTrace]? {
        guard a.kind == .ink, let f = grid?.home(a), let d = InkKit.drawing(book.pack, a.part) else { return nil }
        return d.placed(a.spin(Frame(x: Double(f.minX) * 0.75, y: Double(f.minY) * 0.75, w: Double(f.width) * 0.75, h: Double(f.height) * 0.75)))
    }

    // MARK: Запись

    /// Новый объект листа с линиями. id — номер прежнего, если это он же в новом виде
    private func inkArt(_ s: Sheet, _ t: [InkTrace], like old: Int? = nil, next: Int = 0) -> Art? {
        let f = InkKit.frame(t), pad = InkTrace.reach(t) + 1
        guard !t.isEmpty, let g = grid, let png = InkKit.picture(t, InkKit.wide(f, pad)) else { return nil }
        let home = book.drawingHome(s), data = book.pack.addPart(InkKit.write(t), "xl/ink/ink", "xml", InkKit.type)
        let n = 2 + next + s.d.arts.reduce(0) { max($0, $1.anchor.descend("cNvPr")?.int("id") ?? 0) }
        let rid = book.pack.addRel(home, kind: "customXml", target: data), image = book.pack.addRel(home, kind: "image", target: book.pack.addImage(png, "png"))
        var a = Art(InkKit.anchor(id: n, rid: rid, image: image, f, pad, at: g.peg(sheet: P(f.x / 0.75, f.y / 0.75)), emu(f.w), emu(f.h)), .ink, data, nil)
        if let i = old { a.id = i }
        return a
    }
    /// Одни рисунки уходят, другие приходят — одним шагом отмены. Тот же номер — тот же рисунок в новом виде
    private func swapInk(_ name: String, _ s: Sheet, _ gone: Set<Int>, _ add: [(id: Int?, t: [InkTrace])]) -> [Int] {
        var new: [Int] = []
        edit(name) {
            for (i, x) in add.enumerated() {
                guard let a = inkArt(s, x.t, like: x.id, next: i) else { continue }
                if let k = s.d.arts.firstIndex(where: { $0.id == a.id }) { s.d.arts[k] = a } else { s.d.arts.append(a) }
                new.append(a.id)
            }
            s.d.arts.removeAll { gone.contains($0.id) }
            s.d.touchArts()
        }
        return new
    }
    func addInk(_ t: [InkTrace]) { _ = swapInk("Рисование", sheet, [], [(id: nil, t: t)]) }

    /// Цвет, толщина или вид уже нарисованного
    func restyleInk(_ f: (inout InkBrush) -> Void) {
        guard chosenAny else { return }
        for a in inks {
            guard var t = styling[a.id] ?? inkTraces(a) else { continue }
            for k in t.indices { f(&t[k].brush) }
            styling[a.id] = t
            grid?.live[a.id] = t
        }
        grid?.needsDisplay = true
        stylist?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.styleNow() }
        stylist = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    /// Новый вид линий попадает в книгу одним шагом, а не на каждое движение ползунка
    func styleNow() {
        stylist?.cancel(); stylist = nil
        guard !styling.isEmpty else { return }
        let l = styling
        styling = [:]
        for k in l.keys { grid?.live[k] = nil }
        guard let s = book.sheets.first(where: { q in q.d.arts.contains { l[$0.id] != nil } }) else { return }
        let add = s.d.arts.compactMap { a in l[a.id].map { (id: Optional(a.id), t: $0) } }
        _ = swapInk("Изменить рисунок", s, [], add)
    }

    // MARK: Несколько сразу

    /// Лассо: рисунок выбран, если внутри большая часть линий, остальное — если внутри целиком
    func catchAll(_ p: [CGPoint]) {
        guard p.count > 3, let g = grid else { return }
        let area = CGMutablePath()
        area.addLines(between: p); area.closeSubpath()
        var l = Set<Int>()
        for a in sheet.d.arts where a.kind != .other && a.movable {
            if let t = inkTraces(a) {
                let all = t.flatMap { $0.pts }
                if all.filter({ area.contains($0.p) }).count * 10 >= all.count * 6 { l.insert(a.id) }
            } else {
                let r = g.home(a), b = CGRect(x: r.minX * 0.75, y: r.minY * 0.75, width: r.width * 0.75, height: r.height * 0.75)
                let c = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
                if c.allSatisfy({ area.contains($0) }) { l.insert(a.id) }
            }
        }
        guard !l.isEmpty else { return }
        tool = nil                          // выбранное сразу можно двигать
        if l.count == 1 { many = []; pickArt(l.first) } else { pickMany(l) }
    }
    func pickMany(_ l: Set<Int>) { pickArt(nil); many = l; grid?.needsDisplay = true; focusGrid() }
    func moveMany(_ to: [Int: Peg], _ ends: [Int: Peg]) {
        styleNow()
        let s = sheet
        guard !to.isEmpty else { return }
        edit("Переместить") {
            for i in s.d.arts.indices {
                guard let p = to[s.d.arts[i].id] else { continue }
                s.d.arts[i].from = p
                if s.d.arts[i].to != nil, let q = ends[s.d.arts[i].id] { s.d.arts[i].to = q }
            }
            s.d.touchArts()
        }
    }
    func deleteInk() {
        styleNow()
        let l = Set(bunch.map { $0.id }), s = sheet
        if l.isEmpty { if art != nil { dropArt() } else { NSSound.beep() }; return }
        many = []
        edit("Удалить") { s.d.arts.removeAll { l.contains($0.id) }; s.d.touchArts(); book.sweepFolds() }
        focusGrid()
    }

    // MARK: Ластик

    /// Отрезок пути ластика. whole — линия исчезает целиком, иначе только то, чего коснулись. Книга меняется один раз, когда ластик поднимут
    func eraseInk(_ a: CGPoint, _ b: CGPoint, _ r: Double, whole: Bool, _ rest: inout [Int: [InkTrace]]) {
        styleNow()
        let path = R(Double(min(a.x, b.x)), Double(min(a.y, b.y)), Double(abs(a.x - b.x)), Double(abs(a.y - b.y))).insetBy(dx: CGFloat(-r - 1), dy: CGFloat(-r - 1))
        for x in sheet.d.arts where x.kind == .ink {
            guard let list = rest[x.id] ?? inkTraces(x) else { continue }
            let far = CGFloat(-InkTrace.reach(list) - 1)
            guard InkTrace.bounds(list).insetBy(dx: far, dy: far).intersects(path) else { continue }
            var out: [InkTrace] = [], hit = false
            for t in list {
                let reach = r + t.brush.width / 2 * (whole ? 1 : 0.6)
                guard t.near(a, b, reach) else { out.append(t); continue }
                hit = true
                if !whole { out += Editor.cut(t, a, b, reach) }
            }
            if hit { rest[x.id] = out; grid?.live[x.id] = out; grid?.needsDisplay = true }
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
        for q in dense { if InkKit.distance(q.p, a, b) > r { now.append(q) } else { close() } }
        close()
        return out
    }

    /// Ластик подняли
    func finishErasing(_ rest: [Int: [InkTrace]]) {
        dropErasing(rest)
        let gone = Set(rest.filter { $0.value.isEmpty }.keys)
        _ = swapInk("Стереть", sheet, gone, rest.filter { !$0.value.isEmpty }.map { (id: Optional($0.key), t: $0.value) })
    }
    func dropErasing(_ rest: [Int: [InkTrace]]) { for k in rest.keys { grid?.live[k] = nil }; grid?.needsDisplay = true }

    // MARK: В фигуру

    /// true — линия узнана и вместо неё появилась ровная фигура
    func addShape(from t: InkTrace) -> Bool {
        guard let f = InkShape.find(t.pts.map { $0.p }) else { return false }
        _ = swapInk("Фигура", sheet, [], [(id: nil, t: InkShape.ideal(f, t.brush))])
        return true
    }

    func inkToShape() {
        styleNow()
        struct Line { var p: [CGPoint]; let ids: Set<Int>, brush: InkBrush }
        var left: [Int: Int] = [:], lines: [Line] = []
        let list = inks
        for a in list { let l = inkTraces(a) ?? [], i = a.id; left[i] = l.count; for t in l { lines.append(Line(p: t.pts.map { $0.p }, ids: [i], brush: t.brush)) } }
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
        guard !ok.isEmpty else { sorry("Фигура не узнана", "Обведите замкнутый контур, прямую или стрелку. Узнаются овал, прямоугольник, ромб, треугольник и многоугольник."); return }
        unpick()
        let new = Set(swapInk("Преобразовать в фигуру", sheet, gone, ok.map { (id: nil, t: InkShape.ideal($0.0, $0.1)) }))
        if new.count == 1 { pickArt(new.first) } else { pickMany(new) }
    }
    private func sorry(_ t: String, _ info: String) {
        let a = NSAlert()
        a.messageText = T(t); a.informativeText = T(info)
        a.runModal()
    }

    // MARK: В текст

    func inkToText() {
        styleNow()
        let list = inks, all = list.flatMap { inkTraces($0) ?? [] }, s = sheet
        guard !all.isEmpty else { return }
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
            cg.addPath(InkKit.outline(b)); cg.fillPath()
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
                guard let e = self, e.sheet === s, list.allSatisfy({ a in s.d.arts.contains { $0.id == a.id && $0.part == a.part } }) else { return }     // за это время рисунок изменили
                guard !lines.isEmpty else {
                    e.sorry("Текст не прочитан", can.contains("ru-RU") ? "Попробуйте писать крупнее и разборчивее, печатными буквами." : "Русский текст эта версия macOS не читает. Английский и цифры прочитаются, если писать крупно и разборчиво.")
                    return
                }
                e.putText(lines.map { $0.text }, Set(list.map { $0.id }), box, s)
            }
        }
    }

    /// Прочитанное встаёт в ячейки там, где было написано: каждая строка — в свою. Занятые ячейки не трогаются
    private func putText(_ lines: [String], _ gone: Set<Int>, _ box: CGRect, _ s: Sheet) {
        guard let g = grid else { return }
        let p = g.peg(sheet: CGPoint(x: (box.minX + 2) / 0.75, y: (box.minY + 2) / 0.75)), n = min(lines.count, maxRow - p.r)
        guard n > 0 else { return }
        var c = p.c
        while c < maxCol - 1, (0..<n).contains(where: { !(s.d.cell(p.r + $0, c)?.v.isEmpty ?? true) }) { c += 1 }
        unpick()
        together("Преобразовать в текст") {
            _ = swapInk("Преобразовать в текст", s, gone, [])
            for i in 0..<n { let t = lines[i].hasPrefix("=") ? "'" + lines[i] : lines[i]; try? enter(t, s, Pos(p.r + i, c)) }
        }
        select([Area(p.r, c, p.r + n - 1, c)], Pos(p.r, c))
        focusGrid()
    }
}
