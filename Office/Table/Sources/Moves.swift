// Буфер, протягивание, сортировка, фильтры, поиск, автосумма, ссылки.
import AppKit

/// Скопированный кусок листа
final class Clip {
    let book: Book, sheet: Sheet, area: Area, cells: [[Cell?]], cut: Bool, stamp: Int, merges: [Area]
    init(_ b: Book, _ s: Sheet, _ a: Area, _ c: [[Cell?]], _ x: Bool, _ n: Int, _ m: [Area]) { book = b; sheet = s; area = a; cells = c; cut = x; stamp = n; merges = m }
    static var held: Clip?
    static var now: Clip? { held.flatMap { $0.stamp == NSPasteboard.general.changeCount ? $0 : nil } }
}

extension Editor {
    /// Область без пустого хвоста: выделенный целиком столбец копируется до последней заполненной строки
    private func trimmed(_ a: Area) -> Area {
        guard a.wholeCols || a.wholeRows, let u = sheet.d.used else { return a }
        return Area(a.r0, a.c0, a.wholeCols ? max(a.r0, u.r1) : a.r1, a.wholeRows ? max(a.c0, u.c1) : a.c1)
    }
    func shown(_ s: Sheet, _ r: Int, _ c: Int) -> String {
        guard let x = s.d.cell(r, c), !x.v.isEmpty else { return "" }
        return NumFmt.of(book.styles.look(Int(x.s)).code).show(x.v).text.trimmingCharacters(in: .whitespaces)
    }
    func take(cut: Bool = false) {
        guard sel.count == 1 else { note = T("Копировать можно только одну область"); NSSound.beep(); return }
        let s = sheet, a = trimmed(area)
        guard a.count <= 5_000_000 else { note = T("Выделено слишком много ячеек"); NSSound.beep(); return }
        // Строки, скрытые фильтром, не копируются
        let rows = (a.r0...a.r1).filter { cut || !($0 < s.d.rows.count && s.d.rows[$0].hidden) }
        var cells: [[Cell?]] = [], text = "", html = "<meta charset=\"utf-8\"><table style=\"border-collapse:collapse\">"
        let rich = a.count <= 50_000
        for r in rows {
            var l: [Cell?] = [], t: [String] = []
            if rich { html += "<tr>" }
            for c in a.c0...a.c1 {
                l.append(s.d.cell(r, c))
                let w = shown(s, r, c)
                t.append(w.contains("\t") || w.contains("\n") || w.contains("\"") ? "\"" + w.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : w)
                if rich {
                    let k = book.styles.look(s.d.style(r, c))
                    var css = "font-family:'\(k.font)';font-size:\(String(format: "%g", k.size))pt;"
                    if k.bold { css += "font-weight:bold;" }; if k.italic { css += "font-style:italic;" }; if let f = k.fill { css += "background:#\(f.hex);" }; if let q = k.color { css += "color:#\(q.hex);" }
                    for (n, e) in [("left", k.left), ("right", k.right), ("top", k.top), ("bottom", k.bottom)] { if let e = e { css += "border-\(n):\(Int(e.wide))px solid #\(e.color.hex);" } }
                    if k.h == "center" || k.h == "right" { css += "text-align:\(k.h);" } else if k.h == "general", s.d.cell(r, c)?.v.number != nil { css += "text-align:right;" }
                    var esc = ""
                    XNode.escape(w, attr: false, &esc)
                    html += "<td style=\"\(css)\">" + esc.replacingOccurrences(of: "\n", with: "<br>") + "</td>"
                }
            }
            if rich { html += "</tr>" }
            cells.append(l)
            text += t.joined(separator: "\t") + "\n"
        }
        let b = NSPasteboard.general
        b.clearContents()
        b.setString(text, forType: .string)
        if rich { b.setString(html + "</table>", forType: .html) }
        Clip.held = Clip(book, s, a, cells, cut, b.changeCount, rows.count == a.high ? s.d.merges.filter { a.has($0) }.map { $0.moved(-a.r0, -a.c0) } : [])
        grid?.needsDisplay = true
    }
    enum Paste { case all, values, formats, formulas, flip }
    func paste(_ how: Paste = .all) {
        if let c = Clip.now { pasteCells(c, how); return }
        let b = NSPasteboard.general
        if let u = (b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first, NSImage(contentsOf: u) != nil { insertPicture(u); return }
        guard let t = b.string(forType: .string), !t.isEmpty else {
            for k in [NSPasteboard.PasteboardType.png, .tiff] { if let d = b.data(forType: k) { insertPicture(d, k == .png ? "png" : "bin"); return } }
            NSSound.beep()
            return
        }
        pasteText(t)
    }
    /// Текст из других программ: табуляция — следующий столбец, новая строка — следующая строка
    static func split(_ t: String) -> [[String]] {
        var rows: [[String]] = [[]], cur = "", quoted = false, fresh = true
        let l = Array(t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var i = 0
        while i < l.count {
            let c = l[i]
            if quoted { if c == "\"" { if i + 1 < l.count, l[i + 1] == "\"" { cur.append("\""); i += 1 } else { quoted = false } } else { cur.append(c) } }
            else if c == "\"", fresh { quoted = true; fresh = false }
            else if c == "\t" { rows[rows.count - 1].append(cur); cur = ""; fresh = true }
            else if c == "\n" { rows[rows.count - 1].append(cur); cur = ""; fresh = true; rows.append([]) }
            else { cur.append(c); fresh = false }
            i += 1
        }
        if !cur.isEmpty || !rows[rows.count - 1].isEmpty { rows[rows.count - 1].append(cur) } else { rows.removeLast() }
        return rows
    }
    private func pasteText(_ t: String) {
        let l = Editor.split(t), s = sheet, p = area.start, w = l.map { $0.count }.max() ?? 0
        guard w > 0, p.r + l.count <= maxRow, p.c + w <= maxCol else { note = T("Данные не помещаются на лист"); NSSound.beep(); return }
        let to = Area(p.r, p.c, p.r + l.count - 1, p.c + w - 1)
        if locked(s, [to]) { return }
        edit("Вставить", [(s, to)]) {
            for (i, row) in l.enumerated() { for (j, x) in row.enumerated() {
                let r = p.r + i, c = p.c + j, st = s.d.style(r, c), code = book.styles.look(st).code
                var n = Cell(c, st, .str(x))
                if x.isEmpty { n.v = .empty } else if code != "@", let g = Typed.read(x) {
                    n.v = g.value
                    if let k = g.code, code == "General" { n.s = Int32(book.styles.change(st, .code(k))) }
                }
                s.d.set(r, c, n.blank && n.s == 0 ? nil : n)
            } }
            s.d.touch()
        }
        select([to], p)
    }
    private func pasteCells(_ k: Clip, _ how: Paste) {
        let s = sheet, flip = how == .flip, h = flip ? k.area.wide : k.cells.count, w = flip ? k.cells.count : k.area.wide, sel = area
        guard h > 0, w > 0 else { return }
        // В выделение, кратное скопированному, куски ложатся плиткой
        let up = !k.cut && sel.high % h == 0 && !sel.wholeCols ? sel.high / h : 1, across = !k.cut && sel.wide % w == 0 && !sel.wholeRows ? sel.wide / w : 1, p = sel.start
        guard p.r + h * up <= maxRow, p.c + w * across <= maxCol, h * up * w * across <= 5_000_000 else { note = T("Данные не помещаются на лист"); NSSound.beep(); return }
        let to = Area(p.r, p.c, p.r + h * up - 1, p.c + w * across - 1), same = k.book === book
        if locked(s, k.cut && same && k.sheet === s ? [to, k.area] : [to]) { return }
        if let a = book.arrays[s.id]?.first(where: { !$0.one && $0.meets(to) && !to.has($0) }) { note = Tf("Нельзя изменить часть массива: %@", a.text); NSSound.beep(); return }
        var styles: [Int: Int] = [:]
        func look(_ i: Int) -> Int { if same { return i }; if let x = styles[i] { return x }; let x = book.styles.bring(i, k.book.styles); styles[i] = x; return x }
        var touched = [(s, to)]
        if k.cut, same { touched.append((k.sheet, k.area)) }
        edit(k.cut ? "Переместить" : "Вставить", touched, all: k.cut && same) {
            if k.cut, same {
                for r in k.area.r0...k.area.r1 where r < k.sheet.d.rows.count { for c in k.area.c0...k.area.c1 { k.sheet.d.set(r, c, nil) } }
                k.sheet.d.merges.removeAll { k.area.has($0) }
                k.sheet.d.touch()
            }
            if how == .all { s.d.merges.removeAll { $0.meets(to) } }
            for u in 0..<up { for v in 0..<across { for i in 0..<h { for j in 0..<w {
                let r = p.r + u * h + i, c = p.c + v * w + j, src = flip ? k.cells[j][i] : k.cells[i][j], old = s.d.style(r, c)
                var x = Cell(c, src.map { look(Int($0.s)) } ?? 0)
                if let y = src {
                    let from = Pos(k.area.r0 + (flip ? j : i), k.area.c0 + (flip ? i : j))
                    switch y.v { case .text(let t) where !same: x.v = .text(Str(t.s, rich: t.rich)); default: x.v = y.v }
                    if let f = y.f, how != .values, how != .formats {
                        // Вырезанная формула продолжает ссылаться на прежние ячейки, скопированная — едет вместе с ними
                        if f.area != nil || !same { x.f = nil } else if k.cut { x.f = f.moved(from, Pos(r, c)) { n, a in (n == nil && k.sheet === s ? nil : n ?? (k.sheet === s ? nil : k.sheet.name), a) } } else { x.f = f }
                    }
                }
                if how == .values || how == .formulas { x.s = Int32(old) }
                if how == .formats { let o = s.d.cell(r, c); x.v = o?.v ?? .empty; x.f = o?.f }
                s.d.set(r, c, x.blank && x.s == 0 && s.d.colStyle(c) == 0 && s.d.rows.indices.contains(r) && (s.d.rows[r].info?.s ?? -1) < 0 ? nil : x)
                if let f = x.f { book.engine.learn(s, r, c, f) }
            } } } }
            if how == .all { for u in 0..<up { for v in 0..<across { s.d.merges += k.merges.map { $0.moved(p.r + u * h, p.c + v * w) } } } }
            if k.cut, same { follow(k, s, p) }
            s.d.touch()
        }
        if k.cut { Clip.held = nil }
        select([to], p)
        grid?.moved()
    }
    /// Формулы, ссылавшиеся на вырезанные ячейки, теперь смотрят на новое место
    private func follow(_ k: Clip, _ s: Sheet, _ p: Pos) {
        let from = k.sheet.name.lowercased(), dr = p.r - k.area.r0, dc = p.c - k.area.c0
        formulas { h, at, f in
            let hit = f.toks.contains { t -> Bool in
                switch t {
                case .ref(let n, let r): return (n?.lowercased() ?? h.name.lowercased()) == from && k.area.has(Area(r.at(at)))
                case .area(let n, let a, let b, _): let x = a.at(at), y = b.at(at); return (n?.lowercased() ?? h.name.lowercased()) == from && x.r >= 0 && y.r >= 0 && k.area.has(Area(x, y))
                default: return false
                }
            }
            guard hit else { return nil }
            return f.moved(at, at) { n, a in (n?.lowercased() ?? h.name.lowercased()) == from && k.area.has(a) ? (h === s ? nil : s.name, a.moved(dr, dc)) : (n, a) }
        }
    }

    // MARK: Протягивание

    /// Продолжает выделенное в сторону to: числа и даты — рядом, остальное — повтором
    func stretch(_ a: Area, _ to: Area, copy: Bool = false) {
        guard to.has(a), to != a else { return }
        if locked(sheet, [to]) { return }
        let s = sheet, down = to.wide == a.wide, back = down ? to.r0 < a.r0 : to.c0 < a.c0
        edit("Заполнить", [(s, to)]) {
            let lanes = down ? a.wide : a.high, n = down ? a.high : a.wide
            for q in 0..<lanes {
                let src = (0..<n).map { i -> (Pos, Cell?) in let p = down ? Pos(a.r0 + i, a.c0 + q) : Pos(a.r0 + q, a.c0 + i); return (p, s.d.cell(p.r, p.c)) }
                let next = copy ? nil : row(src.map { $0.1 })
                let total = down ? to.high : to.wide
                for i in 0..<total {
                    let k = back ? i - (total - n) : i               // номер относительно начала образца
                    if k >= 0, k < n { continue }
                    let m = ((k % n) + n) % n, p = down ? Pos(a.r0 + k, a.c0 + q) : Pos(a.r0 + q, a.c0 + k)
                    var x = src[m].1 ?? Cell(p.c, s.d.style(src[m].0.r, src[m].0.c))
                    x.c = Int32(p.c)
                    if x.f?.area != nil { x.f = nil }
                    if x.f == nil, let v = next?(k) { x.v = v }
                    s.d.set(p.r, p.c, x)
                    if let f = x.f { book.engine.learn(s, p.r, p.c, f) }
                }
            }
            s.d.touch()
        }
        select([to], a.start)
    }
    private static let lists: [[String]] = [Days.ru, Days.ruShort, Days.ruWeek, Days.ruWeekShort, Days.en, Days.enWeek]
    /// Правило ряда или nil, если продолжать нечего
    private func row(_ l: [Cell?]) -> ((Int) -> Value?)? {
        let c = l.compactMap { $0 }
        guard c.count == l.count, !c.contains(where: { $0.f != nil }) else { return nil }
        let n = c.compactMap { $0.v.number }
        if n.count == c.count {
            let date = NumFmt.of(book.styles.look(Int(c[0].s)).code).isDate
            if n.count == 1 {
                if !date { return nil }
                let v = n[0], part = v < 1 ? 24.0 : 1.0          // время растёт по часу, дата — по дню
                return { k -> Value? in Value.num(v + Double(k) / part) }
            }
            // Даты через месяц: 31 января, 28 февраля…
            if date {
                let p = n.map { Days.parts(Int($0)) }, m = p.map { $0.y * 12 + $0.m }, step = m[1] - m[0]
                if step != 0, p.allSatisfy({ $0.d == p[0].d }), zip(m, m.dropFirst()).allSatisfy({ $1 - $0 == step }) {
                    return { k -> Value? in let t = m[0] + k * step - 1, y = t / 12, mm = t % 12 + 1; return .num(Double(Days.serial(y, mm, min(p[0].d, Days.length(y, mm))))) }
                }
            }
            // Прямая по всем числам образца
            let k = Double(n.count), mx = (k - 1) / 2, my = n.reduce(0, +) / k
            var top = 0.0, low = 0.0
            for (i, v) in n.enumerated() { top += (Double(i) - mx) * (v - my); low += (Double(i) - mx) * (Double(i) - mx) }
            let b = top / low, a = my - b * mx
            return { k -> Value? in Value.num(Double(String(format: "%.12g", a + b * Double(k))) ?? 0) }
        }
        let t = c.compactMap { $0.v.string }
        guard t.count == c.count, let f = t.first else { return nil }
        for w in Editor.lists {
            let low = w.map { $0.lowercased() }, idx = t.map { x in low.firstIndex(of: x.lowercased()) }
            guard let i = idx[0], !idx.contains(where: { $0 == nil }) else { continue }
            let step = idx.count > 1 ? (idx[1]! - i) : 1, small = f == f.lowercased(), big = f == f.uppercased()
            return { k -> Value? in let q = w[(((i + k * step) % w.count) + w.count) % w.count]; if small { return .str(q.lowercased()) }; if big { return .str(q.uppercased()) }; return .str(q.prefix(1).uppercased() + String(q.dropFirst())) }
        }
        // «Этап 1» → «Этап 2»
        let tail = f.reversed().prefix { $0.isASCII && $0.isNumber }
        guard !tail.isEmpty, tail.count < 10, t.count == 1, let v = Int(String(tail.reversed())) else { return nil }
        let head = String(f.dropLast(tail.count)), pad = tail.last == "0" ? tail.count : 0
        return { k -> Value? in let q = String(max(0, v + k)); return .str(head + String(repeating: "0", count: max(0, pad - q.count)) + q) }
    }
    func fillDown(_ right: Bool) {
        let a = area
        if a.one || (right ? a.wide : a.high) == 1 {
            // Одна ячейка заполняется от соседней
            let p = a.start
            guard right ? p.c > 0 : p.r > 0 else { NSSound.beep(); return }
            let s = sheet, b = Area(right ? a.r0 : a.r0 - 1, right ? a.c0 - 1 : a.c0, a.r1, a.c1)
            stretch(right ? Area(b.r0, b.c0, b.r1, b.c0) : Area(b.r0, b.c0, b.r0, b.c1), b, copy: true)
            if s === sheet { select([a], p) }
            return
        }
        stretch(right ? Area(a.r0, a.c0, a.r1, a.c0) : Area(a.r0, a.c0, a.r0, a.c1), a, copy: true)
    }

    // MARK: Область данных вокруг курсора

    /// Непрерывный блок, как его видит человек: до пустых строк и столбцов
    func block(_ p: Pos) -> Area {
        let d = sheet.d
        var a = Area(p)
        func filled(_ x: Area) -> Bool { var hit = false; d.each(x) { _, c in if !c.v.isEmpty { hit = true } }; return hit }
        while true {
            let was = a
            if a.r1 + 1 < d.rows.count, filled(Area(a.r1 + 1, max(0, a.c0 - 1), a.r1 + 1, min(maxCol - 1, a.c1 + 1))) { a.r1 += 1 }
            if a.r0 > 0, filled(Area(a.r0 - 1, max(0, a.c0 - 1), a.r0 - 1, min(maxCol - 1, a.c1 + 1))) { a.r0 -= 1 }
            if a.c1 + 1 < maxCol, filled(Area(max(0, a.r0 - 1), a.c1 + 1, a.r1 + 1, a.c1 + 1)) { a.c1 += 1 }
            if a.c0 > 0, filled(Area(max(0, a.r0 - 1), a.c0 - 1, a.r1 + 1, a.c0 - 1)) { a.c0 -= 1 }
            if a == was { break }
        }
        return a
    }

    // MARK: Сортировка

    /// Первая строка — заголовок: в ней текст, а под ней другой вид значений или она оформлена иначе
    func headed(_ a: Area) -> Bool {
        guard a.high > 1 else { return false }
        let d = sheet.d
        var text = 0, all = 0, differs = false
        for c in a.c0...a.c1 {
            guard let x = d.cell(a.r0, c), !x.v.isEmpty else { continue }
            all += 1
            if x.v.string != nil { text += 1 }
            if let y = d.cell(a.r0 + 1, c), !y.v.isEmpty { if y.v.string == nil || book.styles.look(Int(x.s)).bold != book.styles.look(Int(y.s)).bold || book.styles.look(Int(x.s)).fill != book.styles.look(Int(y.s)).fill { differs = true } }
        }
        return all > 0 && text == all && differs
    }
    func sort(up: Bool) {
        let s = sheet, p = active
        var a: Area, key = p.c
        if let f = filterHere { a = Area(f.area.r0 + 1, f.area.c0, f.area.r1, f.area.c1); if let t = s.d.tables.first(where: { $0.area == f.area }), t.totals { a.r1 -= 1 } } else if let t = s.d.table(p.r, p.c) { a = Area(t.area.r0 + (t.head ? 1 : 0), t.area.c0, t.area.r1 - (t.totals ? 1 : 0), t.area.c1) }
        else {
            a = area.one || s.d.merge(p.r, p.c) != nil ? block(p) : trimmed(area)
            if headed(a) { a.r0 += 1 }
        }
        if key < a.c0 || key > a.c1 { key = a.c0 }
        sort(s, a, [(key, up)])
    }
    /// Строки переставляются целыми кусками внутри области
    func sort(_ s: Sheet, _ a: Area, _ keys: [(col: Int, up: Bool)], first: ((Int) -> Bool)? = nil, lists: [[String]?] = []) {
        guard a.r1 > a.r0, a.r0 < s.d.rows.count else { return }
        if locked(s, [a]) { return }
        if s.d.merges.contains(where: { $0.meets(a) }) { note = T("Сначала разъедините ячейки: с объединёнными сортировка невозможна"); NSSound.beep(); return }
        if book.arrays[s.id]?.contains(where: { !$0.one && $0.meets(a) }) == true { note = T("В области есть формула массива: сортировка невозможна"); NSSound.beep(); return }
        let end = min(a.r1, s.d.rows.count - 1), rows = Array(a.r0...end)
        let vals = keys.map { k in rows.map { s.d.cell($0, k.col)?.v ?? .empty } }
        let top = first.map { f in rows.map { f($0) } } ?? []
        // Свой порядок: место слова в списке; слова не из списка — после него
        let places = lists.enumerated().map { i, l -> [Int]? in l.map { w in vals[i].map { v in v.string.flatMap { w.firstIndex(of: $0.lowercased().trimmingCharacters(in: .whitespaces)) } ?? Int.max } } }
        let order = rows.indices.sorted { x, y -> Bool in
            if !top.isEmpty, top[x] != top[y] { return top[x] }
            for (i, k) in keys.enumerated() {
                let u = vals[i][x], v = vals[i][y]
                // Пустые всегда внизу
                if u.isEmpty != v.isEmpty { return v.isEmpty }
                if i < places.count, let q = places[i], q[x] != q[y] { return q[x] < q[y] }
                let o = Calc.order(u, v)
                if o != 0 { return k.up ? o < 0 : o > 0 }
            }
            return x < y
        }
        let whole = Area(a.r0, a.c0, end, a.c1)
        together("Сортировка") {
        edit("Сортировка", [(s, whole)]) {
            let part = rows.map { r -> [Cell] in s.d.rows[r].cells.filter { Int($0.c) >= a.c0 && Int($0.c) <= a.c1 } }
            for (i, r) in rows.enumerated() {
                let new = part[order[i]]
                var l = ContiguousArray<Cell>()
                l.append(contentsOf: s.d.rows[r].cells.prefix { Int($0.c) < a.c0 })
                l.append(contentsOf: new)
                l.append(contentsOf: s.d.rows[r].cells.suffix(from: s.d.rows[r].find(a.c1 + 1).i))
                s.d.rows[r].cells = l
                for x in new { if let f = x.f { book.engine.learn(s, r, Int(x.c), f) } }
            }
            s.d.touch()
        }
        refilter()
        }
    }

    // MARK: Фильтры

    var filterHere: Filter? {
        let d = sheet.d, p = active
        if let t = d.table(p.r, p.c) { return d.tableFilters[t.part] }
        // Фильтр в стороне от выделенного сюда не относится
        guard let f = d.filter, f.area.has(p.r, p.c) || sel.contains(where: { $0.meets(f.area) }) else { return nil }
        return f
    }
    /// Стрелки в заголовках: где они стоят
    func arrows(_ s: Sheet) -> [Filter] { ([s.d.filter].compactMap { $0 } + s.d.tableFilters.values).filter { f in f.area.r0 >= 0 } }
    func toggleFilter() {
        let s = sheet, p = active
        if let t = s.d.table(p.r, p.c) {
            guard t.head else { NSSound.beep(); return }
            edit("Фильтр") {
                if let f = s.d.tableFilters[t.part] { s.d.tableFilters[t.part] = nil; show(s, f.area) } else { s.d.tableFilters[t.part] = Filter(area: Area(t.area.r0, t.area.c0, t.area.r1 - (t.totals ? 1 : 0), t.area.c1), rules: [:], table: t.part) }
                s.d.touch()
            }
        } else if let f = filterHere {
            edit("Фильтр") { s.d.filter = nil; book.names.removeAll { $0.name == "_xlnm._FilterDatabase" && $0.sheet == s.name }; show(s, f.area); s.d.touch() }
        } else {
            let a = titled(area.one ? block(p) : trimmed(area))
            guard s.d.used != nil, a.high > 1 || !area.one else { note = T("Встаньте в таблицу с данными"); NSSound.beep(); return }
            // В файле Excel у листа один фильтр. Соседние столбцы той же строки к нему присоединяются, иначе он переезжает сюда
            if let f = s.d.filter, f.area.r0 == a.r0, a.c0 <= f.area.c1 + 1, a.c1 >= f.area.c0 - 1 {
                let w = Area(a.r0, min(a.c0, f.area.c0), max(a.r1, f.area.r1), max(a.c1, f.area.c1)), d = f.area.c0 - w.c0
                edit("Фильтр") {
                    var x = f
                    x.area = w; x.rules = [:]
                    for (i, v) in f.rules { x.rules[i + d] = v }
                    book.names.removeAll { $0.name == "_xlnm._FilterDatabase" && $0.sheet == s.name }
                    s.d.filter = x
                    s.d.touch()
                }
            } else {
                let old = s.d.filter
                edit("Фильтр") {
                    if let f = old, !f.rules.isEmpty { show(s, f.area) }
                    book.names.removeAll { $0.name == "_xlnm._FilterDatabase" && $0.sheet == s.name }
                    s.d.filter = Filter(area: a); s.d.touch()
                }
                if old != nil { note = T("На листе может быть один фильтр: прежний снят") }
            }
        }
        grid?.moved()
    }
    /// Шапка таблицы, отделённая от данных пустой строкой, — всё равно шапка: стрелки встают на неё
    private func titled(_ a: Area) -> Area {
        let d = sheet.d
        func blank(_ r: Int) -> Bool { (a.c0...a.c1).allSatisfy { d.cell(r, $0)?.v.isEmpty ?? true } }
        func words(_ r: Int) -> Bool { let l = (a.c0...a.c1).compactMap { d.cell(r, $0)?.v }.filter { !$0.isEmpty }; return !l.isEmpty && l.allSatisfy { $0.string != nil } }
        var x = a
        if blank(a.r0) { if a.r0 > 0, words(a.r0 - 1) { x.r0 -= 1 } } else if a.r0 > 1, !headed(a), blank(a.r0 - 1), words(a.r0 - 2) { x.r0 -= 2 }
        return x
    }
    /// Убирает фильтр вместе со стрелками; скрытые им строки возвращаются. part — «умная» таблица, nil — фильтр листа
    func removeFilter(_ s: Sheet, _ part: String?) {
        guard let f = part.map({ s.d.tableFilters[$0] }) ?? s.d.filter else { return }
        edit("Убрать фильтр") {
            if let p = part { s.d.tableFilters[p] = nil } else { s.d.filter = nil; book.names.removeAll { $0.name == "_xlnm._FilterDatabase" && $0.sheet == s.name } }
            if !f.rules.isEmpty { show(s, f.area) }
            s.d.touch()
        }
        grid?.moved()
    }
    private func show(_ s: Sheet, _ a: Area) { for r in a.r0...a.r1 where r < s.d.rows.count && s.d.rows[r].hidden { s.d.rows[r].info = s.d.rows[r].info?.with { $0.hidden = false } } }
    /// Правило одного столбца. nil — убрать
    func filter(_ s: Sheet, _ part: String?, _ col: Int, _ rule: Filter.Rule?) {
        edit("Фильтр") {
            if let p = part { s.d.tableFilters[p]?.rules[col] = rule } else { s.d.filter?.rules[col] = rule }
            hideRows(s, part)
        }
        after(s)
    }
    /// Заново применяет условия: после правки или сортировки
    func refilter() {
        let s = sheet
        guard arrows(s).contains(where: { !$0.rules.isEmpty }) else { return }
        edit("Применить фильтр") { hideRows(s, nil); for p in s.d.tableFilters.keys { hideRows(s, p) } }
        after(s)
    }
    func clearFilters() {
        let s = sheet
        edit("Сбросить фильтр") {
            if s.d.filter?.rules.isEmpty == false { s.d.filter?.rules = [:]; hideRows(s, nil) }
            for (p, f) in s.d.tableFilters where !f.rules.isEmpty { s.d.tableFilters[p]?.rules = [:]; hideRows(s, p) }
            // Строки, спрятанные расширенным фильтром
            if s.d.shell.first("sheetPr")?.flag("filterMode") == true {
                let n = s.d.shell.copy(); n.first("sheetPr")?["filterMode"] = nil; s.d.shell = n
                for r in s.d.rows.indices where s.d.rows[r].hidden { s.d.rows[r].info = s.d.rows[r].info?.with { $0.hidden = false } }
                s.d.touch()
            }
        }
        after(s)
    }
    /// После того как строки спрятаны не обычным фильтром
    func recount() { after(sheet) }
    private func after(_ s: Sheet) {
        // Итоги под фильтром считают только видимое
        var l: [(Sheet, Area)] = []
        for x in book.sheets { for r in x.d.rows.indices { for c in x.d.rows[r].cells { if let f = c.f, f.toks.contains(where: { if case .fn(let n) = $0 { return n == "SUBTOTAL" || n == "AGGREGATE" }; return false }) { l.append((x, Area(Pos(r, Int(c.c))))) } } } }
        if !l.isEmpty { book.engine.run(l) }
        refresh()
        grid?.moved()
    }
    private func hideRows(_ s: Sheet, _ part: String?) {
        guard let f = part == nil ? s.d.filter : s.d.tableFilters[part!] else { return }
        let last = min(f.area.r1, s.d.rows.count - 1)
        guard f.area.r0 < last else { s.d.touch(); return }
        let fits = passes(s, f, nil)
        // Правило, которого программа не знает, оставляет строки такими, какими их скрыл Excel
        let odd = f.rules.values.contains { if case .raw = $0 { return true }; return false }
        for r in (f.area.r0 + 1)...last {
            let ok = fits(r)
            let was = s.d.rows[r].hidden
            if odd, was, ok { continue }
            if was == ok { s.d.rows[r].info = (s.d.rows[r].info ?? RowInfo()).with { $0.hidden = !ok } }
        }
        s.d.touch()
    }
    static func test(_ r: Filter.Rule) -> ((Value, String) -> Bool)? {
        switch r {
        case .raw, .tone: return nil
        case .values(let set, let blank):
            let low = Set(set.map { $0.lowercased() })
            return { v, t in v.isEmpty || t.isEmpty ? blank : low.contains(t.lowercased()) || (v.number.map { set.contains(SheetWriter.num($0)) } ?? false) }
        case .test(let l, let and):
            let q = l.map { Crit(.str(($0.op == "=" ? "=" : $0.op) + $0.v)) }
            return { v, _ in and ? q.allSatisfy { $0.fits(v) } : q.contains { $0.fits(v) } }
        }
    }
    /// Проходит ли строка все условия фильтра; except — столбец, условие которого не считается
    private func passes(_ s: Sheet, _ f: Filter, _ except: Int?) -> (Int) -> Bool {
        var l: [(Int, (Value, String) -> Bool)] = [], tones: [(c: Int, hex: String?, font: Bool)] = []
        for (i, x) in f.rules where i != except {
            if case .tone(let d, let font) = x { tones.append((c: f.area.c0 + i, hex: hex(dxf: d, font), font: font)) } else if let t = Editor.test(x) { l.append((f.area.c0 + i, t)) }
        }
        let cond = f.area.high <= 50_000 ? CondSet.of(s, book) : nil
        return { [unowned self] r in
            for (c, t) in l { if !t(s.d.cell(r, c)?.v ?? .empty, self.shown(s, r, c)) { return false } }
            for q in tones { if self.tone(s, cond, r, q.c, q.font) != q.hex { return false } }
            return true
        }
    }

    // MARK: Цвета в столбце

    /// Цвет, как он виден: вместе с условным форматированием. nil — без заливки
    private func tone(_ s: Sheet, _ cond: CondSet?, _ r: Int, _ c: Int, _ font: Bool) -> String? {
        var l = book.styles.look(s.d.style(r, c))
        if let q = cond?.dress(r, c) { if !font { return (q.fill ?? l.fill)?.hex }; q.on(&l, book.styles) }
        return font ? l.color?.hex ?? "000000" : l.fill?.hex
    }
    func hex(dxf i: Int, _ font: Bool) -> String? {
        let n = book.styles.dxf(i)
        if font { return book.styles.color(n?.first("font")?.first("color"))?.hex ?? "000000" }
        let p = n?.at("fill/patternFill")
        return p?["patternType"] == "none" ? nil : (book.styles.color(p?.first("fgColor")) ?? book.styles.color(p?.first("bgColor")))?.hex
    }
    /// Какие цвета есть в столбце, частые первыми
    func tones(_ s: Sheet, _ f: Filter, _ col: Int, font: Bool) -> [(hex: String?, n: Int)] {
        let last = min(f.area.r1, s.d.rows.count - 1), c = f.area.c0 + col
        guard f.area.r0 < last else { return [] }
        let cond = f.area.high <= 50_000 ? CondSet.of(s, book) : nil, fits = passes(s, f, col)
        var l: [String: Int] = [:]
        for r in (f.area.r0 + 1)...last {
            // Пустая ячейка без заливки ничего не говорит о цвете текста
            if font, s.d.cell(r, c)?.v.isEmpty ?? true { continue }
            if fits(r) { l[tone(s, cond, r, c, font) ?? "", default: 0] += 1 }
        }
        return l.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(24).map { (hex: $0.key.isEmpty ? nil : $0.key, n: $0.value) }
    }
    func filter(_ s: Sheet, _ part: String?, _ col: Int, tone h: String?, font: Bool) {
        let n = XNode("dxf")
        if font { n.kids = [XNode("font", [], [XNode("color", [(k: "rgb", v: "FF" + (h ?? "000000"))])])] } else if let x = h {
            n.kids = [XNode("fill", [], [XNode("patternFill", [(k: "patternType", v: "solid")], [XNode("fgColor", [(k: "rgb", v: "FF" + x)]), XNode("bgColor", [(k: "rgb", v: "FF" + x)])])])]
        } else { n.kids = [XNode("fill", [], [XNode("patternFill", [(k: "patternType", v: "none")])])] }
        filter(s, part, col, .tone(dxf: book.styles.addDxf(n), font: font))
    }
    /// Строки с этим цветом переезжают наверх, порядок остальных прежний
    func lift(_ s: Sheet, _ f: Filter, _ col: Int, tone h: String?, font: Bool) {
        var a = Area(f.area.r0 + 1, f.area.c0, f.area.r1, f.area.c1)
        if let t = s.d.tables.first(where: { $0.part == f.table }), t.totals, a.r1 >= t.area.r1 { a.r1 = t.area.r1 - 1 }
        guard f.area.r1 > f.area.r0 else { return }
        let c = f.area.c0 + col, cond = f.area.high <= 50_000 ? CondSet.of(s, book) : nil
        sort(s, a, [], first: { self.tone(s, cond, $0, c, font) == h })
    }

    /// Разные значения столбца — для списка с галочками. Учитываются фильтры остальных столбцов
    func choices(_ s: Sheet, _ f: Filter, _ col: Int) -> (list: [(text: String, n: Int)], blanks: Int) {
        let last = min(f.area.r1, s.d.rows.count - 1)
        guard f.area.r0 < last else { return ([], 0) }
        let fits = passes(s, f, col)
        var seen: [String: (v: Value, n: Int)] = [:], blanks = 0
        for r in (f.area.r0 + 1)...last {
            if !fits(r) { continue }
            let v = s.d.cell(r, f.area.c0 + col)?.v ?? .empty, t = shown(s, r, f.area.c0 + col)
            if t.isEmpty { blanks += 1 } else { seen[t] = (v: v, n: (seen[t]?.n ?? 0) + 1) }
        }
        return (seen.sorted { Calc.order($0.value.v, $1.value.v) < 0 }.map { (text: $0.key, n: $0.value.n) }, blanks)
    }

    // MARK: Автосумма

    func total(_ fn: String) {
        let s = sheet, a = area, d = s.d
        func formula(_ x: Area, _ to: Pos) -> Formula { Formula.of([.fn(fn), .open, .area(nil, Ref.make(x.start, false, false, to), Ref.make(Pos(x.r1, x.c1), false, false, to), 0), .close]) }
        func num(_ r: Int, _ c: Int) -> Bool { r >= 0 && c >= 0 && d.cell(r, c)?.v.number != nil }
        var out: [(Pos, Formula)] = []
        if a.one || d.merge(a.r0, a.c0) == a {
            // Числа сверху, а если их нет — слева
            let p = a.start
            var r = p.r - 1
            while num(r, p.c) { r -= 1 }
            if r < p.r - 1 { grid?.type("=" + formula(Area(r + 1, p.c, p.r - 1, p.c), p).text(p, .local)); return }
            var c = p.c - 1
            while num(p.r, c) { c -= 1 }
            if c < p.c - 1 { grid?.type("=" + formula(Area(p.r, c + 1, p.r, p.c - 1), p).text(p, .local)); return }
            grid?.type("=" + (Loc.english ? fn : Names.local(fn)) + "(")
            return
        }
        // Итог встаёт под столбцами; если выделена одна строка — справа от неё
        let x = trimmed(a)
        if x.high == 1 { let p = d.cell(x.r0, x.c1)?.blank ?? true ? Pos(x.r0, x.c1) : Pos(x.r0, x.c1 + 1); out.append((p, formula(Area(x.r0, x.c0, x.r0, p.c - 1), p))) } else {
            let free = (x.c0...x.c1).allSatisfy { d.cell(x.r1, $0)?.blank ?? true }, r = free ? x.r1 : x.r1 + 1
            for c in x.c0...x.c1 where (x.r0..<r).contains(where: { num($0, c) }) { let p = Pos(r, c); out.append((p, formula(Area(x.r0, c, r - 1, c), p))) }
        }
        guard !out.isEmpty, out.allSatisfy({ $0.0.r < maxRow && $0.0.c < maxCol }) else { NSSound.beep(); return }
        edit("Автосумма", out.map { (s, Area($0.0)) }) {
            for (p, f) in out { let own = s.d.style(p.r, p.c); s.d.set(p.r, p.c, Cell(p.c, own == 0 && p.r > 0 ? s.d.style(p.r - 1, p.c) : own, .empty, f)); book.engine.learn(s, p.r, p.c, f) }
            s.d.touch()
        }
    }

    // MARK: Ссылки

    /// Куда ведёт ячейка: ссылка листа, формула ГИПЕРССЫЛКА или просто адрес, записанный текстом
    func address(_ p: Pos) -> String? {
        let s = sheet, x = s.d.cell(p.r, p.c)
        if let f = x?.f, f.link, case .call(let fn, let a)? = f.node, fn.name == "HYPERLINK", !a.isEmpty {
            let c = Ctx(sheet: s, p: p, arr: false, deep: 0)
            if let v = try? book.engine.one(book.engine.eval(a[0], c), c), let u = try? Calc.text(v), !u.isEmpty { return u }
            return nil
        }
        if let l = s.d.links.first(where: { $0.key.has(p.r, p.c) })?.value {
            if let r = book.pack.rel(s.part, l.rAttr("id")) { return r.target + (l["location"].map { "#" + $0 } ?? "") }
            return l["location"].map { "#" + $0 }
        }
        return x?.f == nil ? x?.v.string.flatMap { Editor.web($0) } : nil
    }
    /// Похоже ли набранное на адрес страницы или почты
    static func web(_ t0: String) -> String? {
        let t = t0.trimmingCharacters(in: .whitespacesAndNewlines), l = t.lowercased()
        guard t.count > 5, t.count < 2000, !t.contains(where: { $0.isWhitespace }) else { return nil }
        for h in ["http://", "https://", "ftp://", "mailto:"] where l.hasPrefix(h) && t.count > h.count { return t }
        if l.hasPrefix("www."), t.count > 7 { return "https://" + t }
        let p = t.components(separatedBy: "@")
        if p.count == 2, !p[0].isEmpty, let d = p[1].lastIndex(of: "."), d != p[1].startIndex, p[1][d...].count > 2, t.allSatisfy({ $0.isLetter || $0.isNumber || "._-+@".contains($0) }) { return "mailto:" + t }
        return nil
    }
    @discardableResult func follow(_ p: Pos) -> Bool { address(p).map { visit($0) } ?? false }
    private func visit(_ u: String) -> Bool {
        if u.hasPrefix("#") {
            guard let t = try? Lexer.read(String(u.dropFirst()), Pos(0, 0), loc: false), let k = t.first else { return false }
            var n: String? = nil, a: Area? = nil
            switch k {
            case .ref(let w, let r): n = w; a = Area(r.at(Pos(0, 0)))
            case .area(let w, let x, let y, _): n = w; a = Area(x.at(Pos(0, 0)), y.at(Pos(0, 0)))
            case .name(_, let w): if let f = book.name(w, sheet.name), let q = book.engine.sources(f, sheet, Pos(0, 0)).first { n = q.sheet.name; a = q.area }
            default: break
            }
            guard let to = a else { return false }
            if let w = n, let i = book.sheets.firstIndex(where: { $0.name.lowercased() == w.lowercased() }) { if book.sheets[i].hidden { return false }; open(i) }
            select([to], to.start)
            return true
        }
        if let f = file(u) { return openFile(f) }
        let s = u.contains(":") ? u : (u.contains("@") ? "mailto:" + u : "https://" + u)
        guard let l = URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap({ URL(string: $0) }), ["http", "https", "mailto", "ftp"].contains(l.scheme?.lowercased() ?? "") else { note = Tf("Ссылка не открывается: %@", u); return false }
        NSWorkspace.shared.open(l)
        return true
    }
    /// Ссылка на файл: полный путь или путь от папки, где лежит книга
    private func file(_ u: String) -> URL? {
        if u.lowercased().hasPrefix("file:") { return URL(string: u) ?? u.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap { URL(string: $0) } }
        if u.contains("://") || u.lowercased().hasPrefix("mailto:") { return nil }
        let p = (u.components(separatedBy: "#").first ?? u).replacingOccurrences(of: "\\", with: "/"), plain = p.removingPercentEncoding ?? p
        if plain.hasPrefix("/") || plain.hasPrefix("~") { return URL(fileURLWithPath: (plain as NSString).expandingTildeInPath) }
        guard !plain.isEmpty, let home = document?.fileURL?.deletingLastPathComponent() else { return nil }
        let f = home.appendingPathComponent(plain).standardizedFileURL
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }
    private func openFile(_ f: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: f.path) else { note = Tf("Файл не найден: %@", f.path); return true }
        let q = NSAlert()
        q.messageText = Tf("Открыть файл «%@»?", f.lastPathComponent); q.informativeText = f.path
        q.addButton(withTitle: T("Открыть")); q.addButton(withTitle: T("Показать в Finder")); q.addButton(withTitle: T("Отмена"))
        let r = q.runModal()
        if r == .alertThirdButtonReturn { return true }
        // Программы и сценарии по ссылке из книги не запускаются, только показываются
        let risky = ["app", "command", "sh", "zsh", "tool", "pkg", "mpkg", "dmg", "terminal", "workflow", "scpt", "applescript", "jar", "py", "exe", "action", "prefpane"].contains(f.pathExtension.lowercased())
        if r == .alertSecondButtonReturn || risky { NSWorkspace.shared.activateFileViewerSelecting([f]) } else { NSWorkspace.shared.open(f) }
        return true
    }
    func copyLink(_ p: Pos) {
        guard let u = address(p) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u, forType: .string)
    }
    /// Ссылка на ячейку и её вид: синий цвет и подчёркивание
    func attach(_ s: Sheet, _ p: Pos, _ t: String, _ words: String) {
        let old = s.d.links.first { $0.key.has(p.r, p.c) }?.key, i = s.d.style(p.r, p.c), n = XNode("hyperlink")
        if t.hasPrefix("#") { n["location"] = String(t.dropFirst()) } else {
            let u = t.contains(":") || t.hasPrefix("/") || file(t) != nil ? t : (t.contains("@") ? "mailto:" + t : "https://" + t)
            n.attrs.append((k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"))
            n["r:id"] = book.pack.addRel(s.part, kind: "hyperlink", target: u, external: true)
        }
        s.d.links[old ?? Area(p)] = n
        var x = s.d.cell(p.r, p.c) ?? Cell(p.c, i)
        if x.f == nil, !words.isEmpty, words != shown(s, p.r, p.c) { x.v = .str(words) } else if x.blank { x.v = .str(t) }
        x.s = Int32(book.styles.change(book.styles.change(i, .color(.theme("hlink", mod: 100, off: 0))), .under("single")))
        s.d.set(p.r, p.c, x)
        s.d.touch()
    }
    func dropLink(_ s: Sheet, _ p: Pos) {
        if let o = s.d.links.first(where: { $0.key.has(p.r, p.c) })?.key { s.d.links[o] = nil }
        if var x = s.d.cell(p.r, p.c) { x.s = Int32(book.styles.change(book.styles.change(Int(x.s), .color(nil)), .under(nil))); s.d.set(p.r, p.c, x) }
        s.d.touch()
    }
    func editLink() {
        let s = sheet, p = active, old = s.d.links.first { $0.key.has(p.r, p.c) }
        let was = old.map { k in book.pack.rel(s.part, k.value.rAttr("id"))?.target ?? k.value["location"].map { "#" + $0 } ?? "" } ?? ""
        let q = NSAlert(), words = NSTextField(string: shown(s, p.r, p.c)), f = NSTextField(string: was)
        let fixed = s.d.cell(p.r, p.c)?.f != nil || s.d.cell(p.r, p.c)?.v.number != nil
        q.messageText = T("Ссылка"); q.informativeText = T("Адрес страницы, почта, файл или место в книге, например #Лист2!A1")
        q.icon = NSImage(systemSymbolName: "link.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 40, weight: .regular).applying(NSImage.SymbolConfiguration(hierarchicalColor: Tint.blueNS)))
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 100))
        func caption(_ t: String, _ y: CGFloat) { let l = NSTextField(labelWithString: t); l.font = .systemFont(ofSize: 11); l.textColor = .secondaryLabelColor; l.frame = NSRect(x: 0, y: y, width: 340, height: 16); box.addSubview(l) }
        caption(T("Текст"), 82); words.frame = NSRect(x: 0, y: 58, width: 340, height: 24); words.isEnabled = !fixed; box.addSubview(words)
        caption(T("Адрес"), 32); f.frame = NSRect(x: 0, y: 8, width: 340, height: 24); f.placeholderString = "https://"; box.addSubview(f)
        words.nextKeyView = f; f.nextKeyView = words
        q.accessoryView = box
        q.addButton(withTitle: T("Готово")); q.addButton(withTitle: T("Отмена"))
        if old != nil { q.addButton(withTitle: T("Убрать ссылку")) }
        q.window.initialFirstResponder = f
        let r = q.runModal()
        if r == .alertSecondButtonReturn { return }
        let t = f.stringValue.trimmingCharacters(in: .whitespaces)
        edit("Ссылка", [(s, Area(p))]) {
            if r == .alertFirstButtonReturn, !t.isEmpty { attach(s, p, t, fixed ? "" : words.stringValue) } else if old != nil { dropLink(s, p) }
        }
    }
}
