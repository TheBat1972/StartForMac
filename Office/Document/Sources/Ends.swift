// Верх и низ листа: шапка таблицы повторяется, сноски стоят внизу, заголовок не остаётся без своего текста, а строка — без соседей.
import AppKit

/// Повтор шапки таблицы на листе, где таблица продолжается
struct Lid { let height: CGFloat, chars: NSRange, top: CGFloat }
struct Foot { let id: String, art: HeadArt }

extension PagesView {
    // MARK: Шапка таблицы

    /// char — первый знак листа
    func lid(_ char: Int, _ g: Geo) -> Lid? {
        let s = scene.store
        guard g.cols == 1, char > 0, char < s.length, let c = s.path(char).cells.first else { return nil }
        let t = c.table
        var n = 0
        while n < t.rows.count, t.rows[n].props?.first("tblHeader")?.isOn == true { n += 1 }
        guard n > 0, n < t.rows.count, c.row.index >= n else { return nil }
        var a = s.par(char).location
        while a > 0, s.path(a - 1).cells.first?.table === t { a = s.par(a - 1).location }
        var b = a
        while b < char, let k = s.path(b).cells.first, k.table === t, k.row.index < n { b = NSMaxRange(s.par(b)) }
        guard a < char, b > a else { return nil }
        let r = NSRange(location: a, length: b - a), gr = layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
        guard gr.length > 0, let box = layout.textContainer(forGlyphAt: gr.location, effectiveRange: nil), box === layout.textContainer(forGlyphAt: NSMaxRange(gr) - 1, effectiveRange: nil) else { return nil }
        var f = NSRect.null, i = a
        while i < b {
            let cell = s.path(i).cells.first
            var e = i
            while e < b, s.path(e).cells.first === cell { e = NSMaxRange(s.par(e)) }
            if let k = (s.at(.paragraphStyle, i) as NSParagraphStyle?)?.textBlocks.first { f = f.union(layout.boundsRect(for: k, glyphRange: layout.glyphRange(forCharacterRange: NSRange(location: i, length: e - i), actualCharacterRange: nil))) }
            i = max(e, i + 1)
        }
        guard !f.isNull, f.height > 1, Double(f.height) < (g.h - g.top - g.bottom) / 2 else { return nil }
        return Lid(height: f.height, chars: r, top: f.minY)
    }

    // MARK: Рисование

    func drawEnds(_ s: Sheet) {
        drawLines(s)
        if let l = s.lid, let v = s.views.first, NSMaxRange(l.chars) <= scene.store.length {
            let g = layout.glyphRange(forCharacterRange: l.chars, actualCharacterRange: nil), o = NSPoint(x: v.frame.minX, y: v.frame.minY - l.height - l.top)
            layout.drawBackground(forGlyphRange: g, at: o); layout.drawGlyphs(forGlyphRange: g, at: o)
        }
        guard !s.feet.isEmpty, let cg = NSGraphicsContext.current?.cgContext else { return }
        var y = footTop(s)
        cg.setFillColor(NSColor.black.cgColor); cg.fill(CGRect(x: s.geo.left, y: y + 5, width: min(144, s.geo.width / 3), height: 0.6))
        y += 11
        for f in s.feet { f.art.draw(at: NSPoint(x: s.geo.left, y: y), dim: false); y += f.art.height + 2 }
    }
    private func footTop(_ s: Sheet) -> Double { s.geo.h - lowEdge(s) - Double(s.foot) }
    /// Сноска под указателем
    func foot(_ s: Sheet, _ p: NSPoint) -> String? {
        var y = footTop(s) + 11
        for f in s.feet { if Double(p.y) >= y - 1, Double(p.y) < y + f.art.height + 2 { return f.id }; y += f.art.height + 2 }
        return nil
    }

    // MARK: Низ листа

    func endsSoon() {
        guard !ending else { return }
        ending = true
        DispatchQueue.main.async { [weak self] in
            guard let p = self else { return }
            p.ending = false
            let i = min(p.editor.home ? p.editor.sel.location : 0, max(0, p.scene.store.length - 1))
            p.sync()
            let k = p.sheets.lastIndex { $0.char <= i } ?? 0
            let ends = p.settleEnds(max(0, k - 1)), rows = p.straighten()
            if ends || rows { p.settleFloats(); p.place() }
        }
    }
    func feetChanged() { footArts = [:]; endsSoon() }

    /// Проходит листы по порядку: лист меняется — меняются и следующие. true — что-то сдвинулось
    @discardableResult func settleEnds(_ from: Int) -> Bool {
        let ids = editor.numberFeet()
        var any = false, i = from, quiet = 0
        while i < sheets.count, i < 5000 {
            let s = sheets[i]
            guard s.views.count == 1, let c = s.views[0].textContainer else { i += 1; continue }
            var moved = false
            for turn in 0..<4 {
                layout.ensureLayout(for: c)
                let g = layout.glyphRange(for: c)
                guard g.length > 0 else { break }
                var again = false
                if !ids.isEmpty || s.foot > 0 {
                    let r = layout.characterRange(forGlyphRange: g, actualGlyphRange: nil), l = feet(r, ids, s)
                    let h: CGFloat = l.isEmpty ? 0 : CGFloat(l.reduce(13) { $0 + $1.art.height + 2 })
                    // Сноска ушла вместе со словом на следующий лист: место под неё остаётся пустым, иначе они гоняли бы друг друга
                    if h > s.foot + 0.5 || (turn == 0 && h < s.foot - 0.5) { s.foot = min(h, CGFloat(s.geo.h) * 0.6); again = true }
                    s.feet = l
                }
                if !again {
                    let need = tail(s, c, g)
                    if s.keep == 0, need > 0.5 { s.keep = need; again = true } else if turn == 0, s.keep > 0, fits(s, i, g) { s.keep = 0; again = true }
                }
                guard again else { break }
                moved = true
                c.size = NSSize(width: s.geo.column, height: bodyHeight(s))
                let a = layout.characterIndexForGlyph(at: g.location)
                layout.invalidateLayout(forCharacterRange: NSRange(location: a, length: scene.store.length - a), actualCharacterRange: nil)
            }
            if moved { any = true; quiet = 0; s.needsDisplay = true } else { quiet += 1 }
            // Дальше ничего не менялось: у документа без сносок хватает нескольких соседних листов
            if from > 0, quiet > 3, ids.isEmpty { break }
            i += 1
        }
        return any
    }
    private func lines(_ g: NSRange) -> [(r: NSRange, y: NSRect)] {
        var out: [(r: NSRange, y: NSRect)] = []
        layout.enumerateLineFragments(forGlyphRange: g) { f, _, _, r, _ in if let l = out.last, abs(l.y.minY - f.minY) < 0.5 { out[out.count - 1].r = NSUnionRange(l.r, r) } else { out.append((r: r, y: f)) } }
        return out
    }
    /// Сколько внизу листа надо освободить, чтобы конец не оторвался от продолжения. 0 — всё хорошо
    private func tail(_ s: Sheet, _ c: NSTextContainer, _ g: NSRange) -> CGFloat {
        let next = NSMaxRange(g), t = scene.store
        guard next < layout.numberOfGlyphs else { return 0 }
        let end = layout.characterIndexForGlyph(at: next - 1), after = layout.characterIndexForGlyph(at: next), ch = (t.string as NSString).character(at: end)
        if ch == 0x0C || (t.at(.dxBreak, end) as Bool?) == true || t.path(end).cell != nil { return 0 }
        var p = t.par(end), look = scene.look(p.location)
        func inside(_ r: NSRange) -> [(r: NSRange, y: NSRect)] { lines(NSIntersectionRange(layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil), g)) }
        let here = inside(p), split = NSLocationInRange(after, p)
        guard !here.isEmpty else { return 0 }
        var top: CGFloat?, all = false
        if split {
            let rest = lines(NSIntersectionRange(layout.glyphRange(forCharacterRange: p, actualCharacterRange: nil), NSRange(location: next, length: min(400, layout.numberOfGlyphs - next)))).count
            if look.keepLines { top = here[0].y.minY; all = true }
            else if look.widow {
                if here.count == 1 || (here.count == 2 && rest == 1) { top = here[0].y.minY; all = true } else if rest == 1 { top = here[here.count - 1].y.minY }
            }
            // Начало абзаца ещё на прошлом листе — целиком его не перенести
            if all, layout.glyphRange(forCharacterRange: NSRange(location: p.location, length: 1), actualCharacterRange: nil).location < g.location { return 0 }
        } else if look.keepNext { top = here[0].y.minY; all = true }
        guard var y = top else { return 0 }
        while all, p.location > 0 {
            let q = t.par(p.location - 1)
            look = scene.look(q.location)
            guard look.keepNext, t.path(q.location).cell == nil, let l = inside(q).first, layout.glyphRange(forCharacterRange: NSRange(location: q.location, length: 1), actualCharacterRange: nil).location >= g.location else { break }
            y = l.y.minY; p = q
        }
        // Лист целиком не переносится
        return y > c.size.height * 0.25 ? c.size.height - y + 0.5 : 0
    }
    /// Перенесённое снова помещается: выше стало свободнее
    private func fits(_ s: Sheet, _ i: Int, _ g: NSRange) -> Bool {
        guard sheets.indices.contains(i + 1), let c = sheets[i + 1].views.first?.textContainer, let low = lines(NSRange(location: max(g.location, NSMaxRange(g) - 1), length: 1)).last else { return true }
        let n = layout.glyphRange(for: c), t = scene.store
        guard n.length > 0 else { return true }
        let room = bodyHeight(s) + s.keep - low.y.maxY
        var i = layout.characterIndexForGlyph(at: n.location), need: CGFloat = 0
        for _ in 0..<6 {
            guard i < t.length, t.path(i).cell == nil else { break }
            let p = t.par(i), l = lines(NSIntersectionRange(layout.glyphRange(forCharacterRange: p, actualCharacterRange: nil), n)), k = scene.look(p.location)
            if k.keepNext || k.keepLines { need += l.reduce(0) { $0 + $1.y.height } } else { need += l.prefix(l.count == 3 ? 3 : 2).reduce(0) { $0 + $1.y.height } }
            if !k.keepNext { break }
            i = NSMaxRange(p)
        }
        return need <= room
    }

    // MARK: Сноски

    private func feet(_ r: NSRange, _ ids: [String: Int], _ s: Sheet) -> [Foot] {
        var out: [Foot] = []
        scene.store.enumerateAttribute(.dxObj, in: r) { v, _, _ in
            guard let id = (v as? OBox)?.node.first("footnoteReference")?["w:id"], let n = ids[id], let a = footArt(id, n, s.geo.width) else { return }
            out.append(Foot(id: id, art: a))
        }
        return out
    }
    private func footArt(_ id: String, _ n: Int, _ w: Double) -> HeadArt? {
        let key = "\(id)|\(n)|\(w)"
        if let a = footArts[key] { return a }
        let b = scene.book
        guard let p = b.pack.related(b.pack.main, "footnotes"), let x = b.pack.tree(p)?.all("footnote").first(where: { $0["w:id"] == id }) else { return nil }
        let m = NSMutableAttributedString(attributedString: Story(b, p, x, room: w).store)
        var at: [NSRange] = []
        m.enumerateAttribute(.dxObj, in: NSRange(location: 0, length: m.length)) { v, r, _ in if (v as? OBox)?.node.first("footnoteRef") != nil { at.append(r) } }
        for r in at.reversed() { m.addAttribute(.attachment, value: Art.words(String(n), raised: true), range: r) }
        // Последний пустой абзац добавляет чтение, в сноске он лишний
        if m.length > 1, m.string.hasSuffix("\n\n"), x.all("p").count == 1 { m.deleteCharacters(in: NSRange(location: m.length - 1, length: 1)) }
        let a = HeadArt(m, w, b, p)
        footArts[key] = a
        return a
    }
}
