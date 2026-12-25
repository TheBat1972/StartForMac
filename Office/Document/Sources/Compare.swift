// Сравнение двух документов: получается новый, где отличия записаны исправлениями — их можно принять или отклонить по одному.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

private final class Differ {
    let a: NSAttributedString, b: NSTextStorage, oldBook: Book, book: Book, looks: Bool
    /// Правки нового текста: место, порядок на одном месте и само действие. Выполняются с конца
    private var jobs: [(at: Int, rank: Int, f: () -> Void)] = []
    private(set) var count = 0

    private enum Unit { case par(NSRange), table(DTable, NSRange)
        var range: NSRange { switch self { case .par(let r): return r; case .table(_, let r): return r } }
    }
    init(_ old: NSAttributedString, _ ob: Book, _ new: NSTextStorage, _ nb: Book, looks l: Bool) { a = old; b = new; oldBook = ob; book = nb; looks = l }

    func run() {
        pair(units(a, NSRange(location: 0, length: a.length), 0), units(b, NSRange(location: 0, length: b.length), 0), NSRange(location: 0, length: b.length), 0)
        for j in jobs.sorted(by: { $0.at == $1.at ? $0.rank < $1.rank : $0.at > $1.at }) { j.f() }
    }

    // MARK: Из чего состоит текст

    /// Абзацы и таблицы на этой глубине; depth — сколько таблиц снаружи
    private func units(_ s: NSAttributedString, _ r: NSRange, _ depth: Int) -> [Unit] {
        var out: [Unit] = []
        guard r.length > 0 else { return out }
        for p in s.pars(r) {
            let c = s.path(p.location).cells
            guard c.count > depth else { out.append(.par(p)); continue }
            let t = c[depth].table
            if case .table(let was, let q)? = out.last, was === t { out[out.count - 1] = .table(t, NSUnionRange(q, p)) } else { out.append(.table(t, p)) }
        }
        return out
    }
    private func text(_ s: NSAttributedString, _ r: NSRange) -> String { (s.string as NSString).substring(with: r) }
    private func key(_ s: NSAttributedString, _ u: Unit) -> String { if case .table = u { return "\u{1}" + text(s, u.range) }; return text(s, u.range).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Сопоставляет два ряда: сначала одинаковые, потом похожие между ними. nil — пары нет
    private func match(_ x: [String], _ y: [String], _ fits: (Int, Int) -> Bool) -> [(Int?, Int?)] {
        var gone = Set<Int>(), fresh = Set<Int>()
        for c in y.difference(from: x) { switch c { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): fresh.insert(i) } }
        var out: [(Int?, Int?)] = [], i = 0, j = 0
        while i < x.count || j < y.count {
            var l: [Int] = [], r: [Int] = []
            while i < x.count, gone.contains(i) { l.append(i); i += 1 }
            while j < y.count, fresh.contains(j) { r.append(j); j += 1 }
            out += near(l, r, x, y, fits)
            if i < x.count, j < y.count { out.append((i, j)); i += 1; j += 1 }
        }
        return out
    }
    private static func words(_ s: String) -> Set<String> { Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }) }
    private func near(_ l: [Int], _ r: [Int], _ x: [String], _ y: [String], _ fits: (Int, Int) -> Bool) -> [(Int?, Int?)] {
        if l.isEmpty { return r.map { (nil, $0) } }
        if r.isEmpty { return l.map { ($0, nil) } }
        // Огромный переписанный кусок сопоставлять не с чем: старое убрано, новое вписано
        if l.count * r.count > 160_000 {
            var all: [(Int?, Int?)] = []
            for i in l { all.append((i, nil)) }
            for j in r { all.append((nil, j)) }
            return all
        }
        let p = l.map { Differ.words(x[$0]) }, q = r.map { Differ.words(y[$0]) }, n = l.count, m = r.count
        func like(_ i: Int, _ j: Int) -> Double {
            guard fits(l[i], r[j]) else { return 0 }
            if x[l[i]].hasPrefix("\u{1}"), n == 1, m == 1 { return 1 }
            let all = p[i].union(q[j]).count
            let k = all == 0 ? 0 : Double(p[i].intersection(q[j]).count) / Double(all)
            return k >= 0.3 ? k : 0
        }
        var best = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1), got = best
        for i in stride(from: n - 1, through: 0, by: -1) { for j in stride(from: m - 1, through: 0, by: -1) {
            let k = like(i, j)
            got[i][j] = k
            best[i][j] = max(best[i + 1][j], best[i][j + 1], k > 0 ? k + best[i + 1][j + 1] : 0)
        } }
        var out: [(Int?, Int?)] = [], i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, got[i][j] > 0, best[i][j] == got[i][j] + best[i + 1][j + 1] { out.append((l[i], r[j])); i += 1; j += 1 }
            else if i < n, j >= m || best[i][j] == best[i + 1][j] { out.append((l[i], nil)); i += 1 }
            else { out.append((nil, r[j])); j += 1 }
        }
        return out
    }

    // MARK: Сравнение

    /// home — место нового текста, внутри которого всё происходит
    private func pair(_ x: [Unit], _ y: [Unit], _ home: NSRange, _ depth: Int) {
        func table(_ u: Unit) -> Bool { if case .table = u { return true }; return false }
        let l = match(x.map { key(a, $0) }, y.map { key(b, $0) }) { table(x[$0]) == table(y[$1]) }
        var at = home.location, rank = 0
        for (i, j) in l {
            if let j = j {
                if let i = i { both(x[i], y[j], depth) } else { insert(y[j]) }
                at = NSMaxRange(y[j].range); rank = 0
            } else if let i = i { rank += 1; remove(x[i], at, home, depth, rank) }
        }
    }
    private func both(_ u: Unit, _ v: Unit, _ depth: Int) {
        switch (u, v) {
        case (.par(let p), .par(let q)): inside(p, q)
        case (.table(let s, let p), .table(let t, let q)): tables(s, p, t, q, depth)
        default: break
        }
    }
    private func cells(_ s: NSAttributedString, _ t: DTable, _ r: NSRange, _ depth: Int) -> [[(cell: DCell, r: NSRange)]] {
        var out = t.rows.map { _ in [(cell: DCell, r: NSRange)]() }
        for p in s.pars(r) {
            let l = s.path(p.location).cells
            guard l.count > depth, l[depth].table === t else { continue }
            let c = l[depth], y = c.row.index
            guard out.indices.contains(y) else { continue }
            if let k = out[y].last, k.cell === c { out[y][out[y].count - 1].r = NSUnionRange(k.r, p) } else { out[y].append((cell: c, r: p)) }
        }
        return out
    }
    private func tables(_ s: DTable, _ p: NSRange, _ t: DTable, _ q: NSRange, _ depth: Int) {
        let x = cells(a, s, p, depth), y = cells(b, t, q, depth)
        func line(_ s: NSAttributedString, _ l: [(cell: DCell, r: NSRange)]) -> String { l.map { text(s, $0.r).trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\t") }
        var lost: [String] = []
        for (i, j) in match(x.map { line(a, $0) }, y.map { line(b, $0) }, { _, _ in true }) {
            if let i = i, let j = j {
                let n = min(x[i].count, y[j].count)
                for k in 0..<n { pair(units(a, x[i][k].r, depth + 1), units(b, y[j][k].r, depth + 1), y[j][k].r, depth + 1) }
                for k in n..<max(n, y[j].count) { insert(.par(y[j][k].r)) }
                if x[i].count > n { lost.append(x[i][n...].map { text(a, $0.r).trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\t")) }
            } else if let j = j { for c in y[j] { insert(.par(c.r)) } } else if let i = i { lost.append(line(a, x[i])) }
        }
        // Убранной строки в новой таблице уже нет: её текст стоит зачёркнутым сразу под таблицей
        let l = lost.map { $0.replacingOccurrences(of: "\n", with: " ") }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for (k, s) in l.enumerated() { gone([(s, XBox.run)], XBox.para, NSMaxRange(q), q, depth, k + 1) }
    }

    // MARK: Вписанное и убранное

    private func later(_ at: Int, _ rank: Int, _ f: @escaping () -> Void) { jobs.append((at: at, rank: rank, f: f)) }
    private func sign(_ r: NSRange, _ box: InBox) {
        var l: [(NSRange, [InBox])] = []
        b.enumerateAttribute(.dxIn, in: r) { v, q, _ in l.append((q, (v as? InPath)?.list ?? [])) }
        for (q, x) in l { b.addAttribute(.dxIn, value: InPath(x + [box]), range: q) }
    }
    private func insert(_ u: Unit) {
        count += 1
        for p in b.pars(u.range) {
            let tail = NSRange(location: NSMaxRange(p) - 1, length: 1), body = NSRange(location: p.location, length: p.length - 1), next = NSMaxRange(p)
            // Последний абзац ячейки или документа убрать нельзя, поэтому его конец не отмечается
            let whole = next < b.length && b.path(next).isEqual(b.path(p.location))
            later(p.location, 0) { [self] in
                if body.length > 0 { sign(body, Review.box("ins")) }
                if whole { stamp(tail, "ins") }
            }
        }
    }
    private func stamp(_ r: NSRange, _ k: String) {
        let n = (b.at(.dxRun, r.location) as XBox?)?.node.copy() ?? XNode("w:rPr")
        n.kids.removeAll { ["ins", "del"].contains($0.local) }
        n.kids.insert(W(k, nil, Review.attrs()), at: 0)
        b.addAttribute(.dxRun, value: XBox(n), range: r)
    }
    /// Куски прежнего текста с их видом. Рисунки и формулы из другого файла не переносятся
    private func pieces(_ r: NSRange) -> [(String, XBox)] {
        var out: [(String, XBox)] = []
        a.enumerateAttribute(.dxRun, in: r) { v, q, _ in
            let s = text(a, q).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{0C}", with: "").replacingOccurrences(of: "\n", with: "")
            guard !s.isEmpty else { return }
            let n = (v as? XBox)?.node.copy() ?? XNode("w:rPr")
            if let k = n.first("rStyle")?.val, book.styles[k] == nil { n.remove("rStyle") }
            out.append((s, XBox(n)))
        }
        return out
    }
    private func paraBox(_ i: Int) -> XBox {
        let n = (a.at(.dxPara, i) as XBox?)?.node.copy() ?? XNode("w:pPr")
        for k in ["sectPr", "pPrChange", "rPr"] { n.remove(k) }
        if let k = n.first("pStyle")?.val, book.styles[k] == nil { n.remove("pStyle") }
        if let k = n.at("numPr/numId")?.int("w:val"), k != 0, book.abstract(k) == nil { n.remove("numPr") }
        return XBox(n)
    }
    private func remove(_ u: Unit, _ at: Int, _ home: NSRange, _ depth: Int, _ rank: Int) {
        switch u {
        case .par(let r):
            let l = pieces(r)
            if !l.isEmpty { gone(l, paraBox(r.location), at, home, depth, rank) }
        case .table(let t, let r):
            let rows = cells(a, t, r, depth).map { l in l.map { text(a, $0.r).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t") }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if !rows.isEmpty { gone([(rows.joined(separator: "\u{2028}"), XBox.run)], XBox.para, at, home, depth, rank) }
        }
    }
    /// Убранный абзац встаёт целиком перед местом at
    private func gone(_ l: [(String, XBox)], _ para: XBox, _ at: Int, _ home: NSRange, _ depth: Int, _ rank: Int) {
        count += 1
        // Соседние убранные идут в прежнем порядке: последний вставляется первым
        later(at, 1_000_000 - rank) { [self] in
            let near = at < b.length && at < NSMaxRange(home) ? at : max(0, at - 1)
            var list = b.path(near).list
            // Рядом таблица: абзац встаёт снаружи неё
            var tables = 0
            if let cut = list.firstIndex(where: { x in if x is DCell { tables += 1 }; return tables > depth }) { list = Array(list[..<cut]) }
            let path = BPath(list), box = Review.box("del"), m = NSMutableAttributedString()
            for (s, r) in l { m.append(NSAttributedString(string: s, attributes: [.dxRun: r, .dxPara: para, .dxPath: path, .dxIn: InPath([box])])) }
            // Конец последнего абзаца ячейки или документа убранным не бывает
            let end = at >= b.length || !b.path(at).isEqual(path)
            m.append(NSAttributedString(string: "\n", attributes: [.dxRun: end ? XBox.run : XBox(W("rPr", nil, [], [W("del", nil, Review.attrs())])), .dxPara: para, .dxPath: path]))
            b.insert(m, at: min(at, b.length))
        }
    }

    // MARK: Внутри абзаца

    private func cut(_ s: String) -> [(text: String, r: NSRange)] {
        var out: [(text: String, r: NSRange)] = [], n = 0, was = -1
        for c in s where c != "\n" {
            let k = c.isLetter || c.isNumber ? 0 : (c.isWhitespace ? 1 : 2), len = c.utf16.count
            if k == was, k < 2 { out[out.count - 1].text.append(c); out[out.count - 1].r.length += len } else { out.append((text: String(c), r: NSRange(location: n, length: len))) }
            was = k; n += len
        }
        return out
    }
    private func inside(_ p: NSRange, _ q: NSRange) {
        let x = cut(text(a, p)), y = cut(text(b, q))
        var gone = Set<Int>(), fresh = Set<Int>()
        for c in y.map({ $0.text }).difference(from: x.map { $0.text }) { switch c { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): fresh.insert(i) } }
        var same: [(Int, Int)] = [], i = 0, j = 0
        while i < x.count || j < y.count {
            if i < x.count, gone.contains(i) { i += 1 } else if j < y.count, fresh.contains(j) { j += 1 } else { if i < x.count, j < y.count { same.append((i, j)) }; i += 1; j += 1 }
        }
        // Одинокий пробел между двумя правками читать мешает: он входит в них
        for (i, j) in same where x[i].text.allSatisfy({ $0.isWhitespace }) {
            let left = gone.contains(i - 1) || fresh.contains(j - 1), right = gone.contains(i + 1) || fresh.contains(j + 1)
            if left, right { gone.insert(i); fresh.insert(j) }
        }
        i = 0; j = 0
        // Одинаковый текст подряд сверяется по виду одним куском
        var held: (NSRange, NSRange)?
        func flush() { if looks, let h = held { look(h.0, h.1) }; held = nil }
        while i < x.count || j < y.count {
            let i0 = i, j0 = j
            while i < x.count, gone.contains(i) { i += 1 }
            while j < y.count, fresh.contains(j) { j += 1 }
            if i > i0 || j > j0 { flush(); alter(x[i0..<i].map { $0.r }, y[j0..<j].map { $0.r }, p, j0 < y.count ? y[j0].r.location : NSMaxRange(q) - 1 - q.location, q); continue }
            if i < x.count, j < y.count {
                let u = NSRange(location: p.location + x[i].r.location, length: x[i].r.length), v = NSRange(location: q.location + y[j].r.location, length: y[j].r.length)
                if let h = held { held = (NSUnionRange(h.0, u), NSUnionRange(h.1, v)) } else { held = (u, v) }
            }
            i += 1; j += 1
        }
        flush()
        if looks { look(para: p, q) }
    }
    private func alter(_ old: [NSRange], _ new: [NSRange], _ p: NSRange, _ at: Int, _ q: NSRange) {
        count += 1
        if let f = new.first, let l = new.last { let r = NSRange(location: q.location + f.location, length: NSMaxRange(l) - f.location); later(r.location, 0) { [self] in sign(r, Review.box("ins")) } }
        guard let f = old.first, let l = old.last else { return }
        let s = pieces(NSRange(location: p.location + f.location, length: NSMaxRange(l) - f.location)), place = q.location + at
        guard !s.isEmpty else { return }
        later(place, 500) { [self] in
            let para: XBox = b.at(.dxPara, place) ?? XBox.para, path = b.path(place), box = Review.box("del"), m = NSMutableAttributedString()
            for (t, r) in s { m.append(NSAttributedString(string: t, attributes: [.dxRun: r, .dxPara: para, .dxPath: path, .dxIn: InPath([box])])) }
            b.insert(m, at: place)
        }
    }

    // MARK: Оформление

    private func plain(_ n: XNode?, _ skip: [String]) -> [XNode] { (n?.kids ?? []).filter { !skip.contains($0.local) }.map { $0.copy() } }
    private static let marks = ["rPrChange", "ins", "del", "moveFrom", "moveTo"]
    private func look(_ p: NSRange, _ q: NSRange) {
        var spots: [(NSRange, XNode?, XNode?)] = []
        a.enumerateAttribute(.dxRun, in: p) { v, r, _ in
            let k = NSRange(location: q.location + r.location - p.location, length: r.length)
            b.enumerateAttribute(.dxRun, in: NSIntersectionRange(k, q)) { w, z, _ in spots.append((z, (v as? XBox)?.node, (w as? XBox)?.node)) }
        }
        let one = oldBook.base((a.at(.dxPara, p.location) as XBox?)?.node), two = book.base((b.at(.dxPara, q.location) as XBox?)?.node)
        for (r, m, n) in spots where r.length > 0 {
            let u = oldBook.run(m, one), v = book.run(n, two)
            let fits = u.font == v.font && u.size == v.size && u.bold == v.bold && u.italic == v.italic && u.under == v.under && u.strike == v.strike && u.vert == v.vert && u.high == v.high && u.color?.hex == v.color?.hex && u.caps == v.caps
            if fits { continue }
            let c = n?.copy() ?? XNode("w:rPr"), old = plain(m, Differ.marks)
            guard c.first("rPrChange") == nil else { continue }
            c.kids.append(W("rPrChange", nil, Review.attrs(), [XNode("w:rPr", [], old)]))
            count += 1
            later(r.location, 0) { [self] in b.addAttribute(.dxRun, value: XBox(c), range: r) }
        }
    }
    private func look(para p: NSRange, _ q: NSRange) {
        let m = (a.at(.dxPara, p.location) as XBox?)?.node, n = (b.at(.dxPara, q.location) as XBox?)?.node, u = oldBook.para(m), v = book.para(n)
        let names = oldBook.styles[oldBook.styleID(m)]?.first("name")?.val == book.styles[book.styleID(n)]?.first("name")?.val
        let near = u.align == v.align && abs(u.left - v.left) < 0.1 && abs(u.right - v.right) < 0.1 && abs(u.first - v.first) < 0.1
        let gaps = abs(u.before - v.before) < 0.1 && abs(u.after - v.after) < 0.1 && u.line == v.line && u.rule == v.rule
        if names && near && gaps { return }
        let c = n?.copy() ?? XNode("w:pPr"), old = plain(m, ["rPr", "sectPr", "pPrChange"])
        guard c.first("pPrChange") == nil else { return }
        c.kids.append(W("pPrChange", nil, Review.attrs(), [XNode("w:pPr", [], old)]))
        count += 1
        // Свойства у всего абзаца одни, поэтому пишутся последними, когда вставки в него уже сделаны
        later(q.location, 700) { [self] in b.addAttribute(.dxPara, value: XBox(c), range: b.par(q.location)) }
    }
}

extension Editor {
    /// Записывает в этот документ отличия от прежнего. Возвращает, сколько их
    func absorb(_ old: Pack, looks: Bool) -> Int {
        let l = findEdits()
        if !l.isEmpty { resolve(l, accept: true, "Сравнение") }
        let ob = Book(old)
        book.load()                                 // замены шрифтов — снова этого документа
        let body = old.tree(old.main)?.first("body") ?? XNode("w:body")
        let was = Review.washed(Story(ob, old.main, body, room: Geo(body.first("sectPr")).width).store)
        let d = Differ(was, ob, scene.store, book, looks: looks)
        Story.quiet += 1
        scene.store.beginEditing(); d.run(); scene.store.endEditing()
        Story.quiet -= 1
        scene.dress(NSRange(location: 0, length: scene.store.length)); scene.settle()
        pages.sectionsChanged(); pages.flowAll(); pages.headsChanged()
        document?.undoManager?.removeAllActions(); open = nil
        reviewNow(); recount(); update()
        return d.count
    }

    func compare() {
        guard let win = pane?.window ?? scroll?.window else { return }
        let o = NSOpenPanel()
        o.message = T("Выберите другую версию этого документа")
        o.allowedContentTypes = ["docx", "docm", "dotx", "doc", "rtf", "odt"].compactMap { UTType(filenameExtension: $0) }
        o.beginSheetModal(for: win) { [weak self] r in
            guard r == .OK, let u = o.url else { return }
            DispatchQueue.main.async { self?.compare(u, win) }
        }
    }
    private func compare(_ u: URL, _ win: NSWindow) {
        let name = document?.displayName ?? T("Документ")
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 292), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: CompareSheet(mine: name, other: u.lastPathComponent) { [weak self] k in
            win.endSheet(w); DispatchQueue.main.async { w.contentView = nil }
            guard let k = k, let e = self else { return }
            DispatchQueue.main.async { e.compare(u, mineNew: k.mineNew, looks: k.looks, name) }
        })
        win.beginSheet(w)
    }
    private func compare(_ u: URL, mineNew: Bool, looks: Bool, _ name: String) {
        do {
            let raw = try Data(contentsOf: u), other = raw.starts(with: [0x50, 0x4B]) ? raw : try WDoc.modern(raw, UTType(filenameExtension: u.pathExtension)?.identifier ?? "com.microsoft.word.doc"), mine = try snapshot()
            let d = WDoc()
            try d.read(from: mineNew ? mine : other, ofType: WDoc.docx)
            d.fileType = WDoc.docx
            guard let e = d.editor else { return }
            guard e.absorb(try Pack(data: mineNew ? other : mine), looks: looks) > 0 else { say(T(looks ? "Документы одинаковые" : "Текст документов одинаковый")); return }
            NSDocumentController.shared.addDocument(d)
            d.makeWindowControllers()
            d.displayName = Tf("Сравнение: %@", (name as NSString).deletingPathExtension)
            d.showWindows()
            d.updateChangeCount(.changeDone)
            e.tab = "review"; e.side = true
        } catch { NSAlert(error: error).runModal() }
    }
}

private struct CompareSheet: View {
    let mine: String, other: String, done: ((mineNew: Bool, looks: Bool)?) -> Void
    @State private var mineNew = true
    @State private var looks = true
    init(mine: String, other: String, done: @escaping ((mineNew: Bool, looks: Bool)?) -> Void) { self.mine = mine; self.other = other; self.done = done }
    private func card(_ t: String, _ file: String, _ icon: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) { Sym(icon).foregroundColor(c); Text(T(t)).font(.system(size: 11, weight: .semibold)).foregroundColor(c) }
            Text(file).font(.system(size: 12.5)).lineLimit(2).frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
        }.padding(11).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 9).fill(c.opacity(0.10))).overlay(RoundedRectangle(cornerRadius: 9).stroke(c.opacity(0.4)))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) { Sym("arrow.left.arrow.right.square.fill").font(.system(size: 17)).foregroundColor(Tint.blue); Text(T("Сравнение документов")).font(.system(size: 15, weight: .bold)) }
            HStack(spacing: 9) {
                card("Прежняя версия", mineNew ? other : mine, "clock.arrow.circlepath", Tint.orange)
                Button { mineNew.toggle() } label: { Image(systemName: "arrow.left.arrow.right").font(.system(size: 13, weight: .semibold)).foregroundColor(Tint.blue).frame(width: 30, height: 30) }.buttonStyle(RibbonButton(tint: Tint.blue)).help(T("Поменять местами"))
                card("Новая версия", mineNew ? mine : other, "doc.text.fill", Tint.green)
            }
            Toggle(T("Отмечать и смену оформления"), isOn: $looks).font(.system(size: 12))
            Text(T("Откроется новый документ: вписанное и убранное будет показано исправлениями. Сами файлы не изменятся. Колонтитулы, сноски и рисунки не сравниваются.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack { Spacer(); Button(T("Отмена")) { done(nil) }.keyboardShortcut(.cancelAction); Button(T("Сравнить")) { done((mineNew: mineNew, looks: looks)) }.keyboardShortcut(.defaultAction) }
        }.padding(18).frame(width: 480, height: 292)
    }
}
