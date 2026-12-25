// Орфография: словари macOS (NSSpellChecker), всё на этом Mac. Язык выбирается по буквам слова:
// кириллица — русский, латиница — английский, поэтому смешанный текст не подчёркивается целиком.
import AppKit
import SwiftUI
import Combine

enum Spelling {
    static let tag = NSSpellChecker.uniqueSpellDocumentTag()
    private static var known: [String: Bool] = [:]          // слово → ошибка ли
    private static var texts: [String: [Flaw]] = [:]

    static var live: Bool {
        get { !UserDefaults.standard.bool(forKey: "noSpelling") }
        set { UserDefaults.standard.set(!newValue, forKey: "noSpelling"); refresh() }
    }
    static var fixes: Bool {
        get { UserDefaults.standard.bool(forKey: "autoSpelling") }
        set { UserDefaults.standard.set(newValue, forKey: "autoSpelling"); refresh() }
    }
    private static let languages = NSSpellChecker.shared.availableLanguages
    static let russian: String? = languages.first(where: { $0.hasPrefix("ru") })
    static let english: String? = languages.first(where: { $0 == "en" }) ?? languages.first(where: { $0.hasPrefix("en") })

    private static let words = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}\\d]+(?:[-‐‑'’][\\p{L}\\p{M}\\d]+)*")
    private static let links = try! NSRegularExpression(pattern: "[A-Za-z0-9_./:@%#?=&~+-]*(?:://|@|[A-Za-z0-9]\\.[A-Za-z0-9])[A-Za-z0-9_./:@%#?=&~+-]*")

    private static func isCyrillic(_ w: String) -> Bool { w.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } }
    static func language(_ w: String) -> String? { isCyrillic(w) ? russian : english }

    private static func wrong(_ w: String, _ lang: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: lang, wrap: false, inSpellDocumentWithTag: tag, wordCount: nil).length > 0
    }

    /// Слова отрасли, которых нет в словаре macOS. Проверяются с окончанием, поэтому опечатка в основе останется видна
    private static let terms = try! NSRegularExpression(pattern: "^(?:межсерверн|тепловизор|тепловизионн|извещател|оповещател|видеодомофон|вызывн|шлагбаум|драйвер|видеоаналитик|видеосервер|видеоархив|видеостен|видеопоток|видеокамер|видеорегистратор|видеонаблюдени|нейросет|нейроаналитик|детектор|биометри|домофон|турникет|контроллер|считывател|интегратор|вендор|импортозамещени|масштабируемост|отказоустойчивост|кибербезопасност|метаданн|мультиэкранн|кроссплатформенн|веб|онлайн|офлайн)[а-яё]{0,4}$", options: .caseInsensitive)
    private static func isTerm(_ w: String) -> Bool { terms.firstMatch(in: w, range: NSRange(location: 0, length: (w as NSString).length)) != nil }

    /// Добавленное в словарь годится и с заглавной буквы
    private static func isLearned(_ w: String) -> Bool {
        let c = NSSpellChecker.shared
        return c.hasLearnedWord(w) || c.hasLearnedWord(w.lowercased())
    }

    /// Стандартное меню текста («Запомнить правописание», «Игнорировать») пишет в словарь macOS само.
    /// После него слова проверяются заново, иначе черта оставалась бы до перезапуска
    static func watchMenus() {
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { _ in
            guard NSApp.keyWindow?.firstResponder is NSTextView else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { refresh() }
        }
    }

    static func isWrong(_ word: String) -> Bool {
        if let k = known[word] { return k }
        var bad = false
        // Обозначения вроде H265, сокращения и названия с заглавной внутри (iPhone) ошибками не считаются
        let plain = word.count < 2 || word.rangeOfCharacter(from: .decimalDigits) != nil || word == word.uppercased() || word.dropFirst().contains(where: { $0.isUppercase }) && !word.contains("-")
        if !plain, let lang = language(word) {
            bad = wrong(word, lang) && !isTerm(word) && !isLearned(word)
            let parts = word.split(whereSeparator: { "-‐‑".contains($0) }).map(String.init)
            if bad, parts.count > 1 { bad = parts.contains { isWrong($0) } }
        }
        known[word] = bad
        return bad
    }

    static func ready(_ s: String) -> [Flaw]? { texts[s] }

    /// Неверные слова
    static func errors(_ s: String) -> [NSRange] { flaws(s).filter { $0.kind == .word }.map { $0.range } }

    /// Все замечания к тексту. Абзацы проверяются порознь
    static func flaws(_ s: String) -> [Flaw] {
        if let r = texts[s] { return r }
        var out: [Flaw] = [], pos = 0
        for p in s.components(separatedBy: "\n") {
            let ns = p as NSString, all = NSRange(location: 0, length: ns.length)
            let skip = links.matches(in: p, range: all).map { $0.range }
            func free(_ r: NSRange) -> Bool { !skip.contains(where: { NSIntersectionRange($0, r).length > 0 }) }
            for m in words.matches(in: p, range: all) where free(m.range) {
                let w = ns.substring(with: m.range)
                if isWrong(w) { out.append(Flaw(kind: .word, range: NSRange(location: pos + m.range.location, length: m.range.length), word: w, title: "Ошибка в слове", fix: nil)) }
            }
            if Punctuation.on {
                for f in Punctuation.check(p) where free(f.range) {
                    out.append(Flaw(kind: f.kind, range: NSRange(location: pos + f.range.location, length: f.range.length), word: f.word, title: f.title, fix: f.fix, key: f.key))
                }
            }
            pos += ns.length + 1
        }
        out.sort { $0.range.location < $1.range.location }
        if texts.count > 3000 { texts = [:] }
        texts[s] = out
        return out
    }

    static func guesses(_ w: String) -> [String] {
        NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: (w as NSString).length), in: w, language: language(w), inSpellDocumentWithTag: tag) ?? []
    }

    static func ignore(_ w: String) { NSSpellChecker.shared.ignoreWord(w, inSpellDocumentWithTag: tag); refresh() }
    static func learn(_ w: String) { NSSpellChecker.shared.learnWord(w); refresh() }

    static func refresh() {
        known = [:]; texts = [:]
        for d in NSDocumentController.shared.documents {
            guard let c = (d as? PDoc)?.editor.canvas else { continue }
            c.applySpelling()
            c.needsDisplay = true
        }
    }

    // MARK: Абзац файла

    /// Текст абзаца. Поле (номер слайда, дата) занимает одно место и не проверяется
    static func text(_ p: XNode) -> String {
        var s = ""
        for k in p.elements {
            switch k.local {
            case "r": s += k.first("t")?.innerText ?? ""
            case "br": s += "\u{2028}"
            case "pPr", "endParaRPr": break
            default: s += "\u{FFFC}"
            }
        }
        return s
    }

    /// Замена с сохранением оформления: новое слово получает вид начала старого
    static func replace(_ p: XNode, _ range: NSRange, _ new: String) {
        var pos = 0, placed = false
        for k in p.elements where !["pPr", "endParaRPr"].contains(k.local) {
            guard k.local == "r", let t = k.first("t") else { pos += k.local == "r" ? 0 : 1; continue }
            let s = t.innerText as NSString
            let here = NSIntersectionRange(NSRange(location: pos, length: s.length), range)
            pos += s.length
            guard here.length > 0 else { continue }
            let own = NSRange(location: here.location - (pos - s.length), length: here.length)
            t.kids = [.textNode(s.replacingCharacters(in: own, with: placed ? "" : new))]
            placed = true
        }
        p.kids.removeAll { $0.local == "r" && $0.first("t")?.innerText.isEmpty == true }
    }

    /// Все абзацы части по порядку. Номер в этом списке одинаков у дерева и у его копии для правки
    static func paragraphs(_ root: XNode?) -> [XNode] {
        var r: [XNode] = []
        root?.walk { if $0.name == "a:p" { r.append($0) } }
        return r
    }
}

// MARK: - Подчёркивание на слайде

struct SpellMark {
    let path: [Int], cell: TextTarget.Cell?
    let para: Int, nth: Int, flaw: Flaw         // какое по счёту такое же замечание в абзаце
    let rect: CGRect, base: CGFloat
    let t: CGAffineTransform
}

extension Renderer {
    /// Ошибки в тексте слайда. fresh — тексты, которые ещё не проверялись
    func spellMarks() -> (marks: [SpellMark], fresh: [String]) {
        var out: [SpellMark] = [], fresh: [String] = []
        func collect(_ l: TextLayout, _ o: CGPoint, _ it: Item, _ cell: TextTarget.Cell?, _ t: CGAffineTransform) {
            let s = l.storage.string
            guard let bad = Spelling.ready(s) else { fresh.append(s); return }
            guard !bad.isEmpty, let tc = l.manager.textContainers.first, l.manager.textContainers.count == 1 else { return }
            let ns = s as NSString
            var seen: [String: Int] = [:]
            for w in bad {
                let p = ns.paragraphRange(for: NSRange(location: w.range.location, length: 0))
                let para = ns.substring(to: p.location).filter { $0 == "\n" }.count
                let id = "\(para)|" + w.title + "|" + w.word, nth = seen[id] ?? 0
                seen[id] = nth + 1
                // Пробел или запятую не разглядеть: подчёркиваются вместе с соседними буквами
                var r = w.range
                if w.kind != .word {
                    if r.location > p.location { r.location -= 1; r.length += 1 }
                    if NSMaxRange(r) < NSMaxRange(p) { r.length += 1 }
                }
                let g = l.manager.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
                guard g.length > 0 else { continue }
                // Не boundingRect: он добавляет запас шрифта, и черта вылезала за слово. Берётся первая строка, если место перенесено
                var box = CGRect.null
                l.manager.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { q, stop in box = q; stop.pointee = true }
                guard !box.isNull else { continue }
                box = box.offsetBy(dx: o.x, dy: o.y)
                let line = l.manager.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
                let base = o.y + line.minY + l.manager.location(forGlyphAt: g.location).y
                out.append(SpellMark(path: it.path, cell: cell, para: para, nth: nth, flaw: w, rect: box, base: base, t: t))
            }
        }
        for it in items() where it.part == ctx.part {
            if let tl = table(it) {
                for c in tl.cells {
                    let id = TextTarget.Cell(row: c.row, col: c.col)
                    if hidden?.path == it.path, hidden?.cell == id { continue }
                    if let x = c.text { collect(x, Renderer.cellTextRect(c, height: x.height).origin, it, id, it.outer) }
                }
                continue
            }
            guard it.node.local == "sp", let body = it.node.first("txBody"), !body.innerText.isEmpty else { continue }
            if let h = hidden, h.path == it.path { continue }
            if let s = Solid(it.node.first("spPr")), s.isTurned { continue }      // на повёрнутой плоскости черта не совпала бы с буквами
            let b = textBox(it, body), m = measure(b), f = it.frame
            var t = CGAffineTransform.identity
            if b.vertical != 0 { t = CGAffineTransform(translationX: b.area.midX, y: b.area.midY).rotated(by: CGFloat(b.vertical * .pi / 180)).translatedBy(x: -b.area.midX, y: -b.area.midY) }
            let turn = Frame(x: f.x, y: f.y, w: f.w, h: f.h, rot: f.rot + (f.flipV ? 180 : 0)).transform(flip: false)
            collect(m.0, m.1.origin, it, nil, t.concatenating(turn).concatenating(it.outer))
        }
        return (out, fresh)
    }

    static func draw(_ marks: [SpellMark], _ cg: CGContext) {
        for m in marks {
            cg.saveGState()
            cg.concatenate(m.t)
            let w = max(1.2, min(4, m.rect.height * 0.055))
            cg.setStrokeColor((m.flaw.kind == .word ? NSColor.systemRed : (m.flaw.kind == .form ? NSColor.systemOrange : NSColor.systemBlue)).cgColor)
            cg.setLineWidth(w); cg.setLineCap(.round); cg.setLineDash(phase: 0, lengths: [0, w * 1.9])
            let y = m.base + w * 2
            cg.strokeLineSegments(between: [CGPoint(x: m.rect.minX + w / 2, y: y), CGPoint(x: m.rect.maxX, y: y)])
            cg.restoreGState()
        }
    }
}

extension Editor {
    /// Исправление подчёркнутого слова прямо на слайде
    func fixWord(_ m: SpellMark, _ new: String) {
        guard let p = part else { return }
        edit("Орфография") {
            var n: XNode? = deck.edit(p).at("cSld/spTree")
            for i in m.path { n = n.flatMap { i < $0.kids.count ? $0.kids[i] : nil } }
            var body = n?.first("txBody")
            if let c = m.cell {
                let rows = n?.at("graphic/graphicData/tbl")?.all("tr") ?? []
                guard c.row < rows.count else { return }
                let cells = rows[c.row].all("tc")
                guard c.col < cells.count else { return }
                body = cells[c.col].first("txBody")
            }
            guard let ps = body?.all("p"), m.para < ps.count else { return }
            let same = Spelling.flaws(Spelling.text(ps[m.para])).filter { $0.title == m.flaw.title && $0.word == m.flaw.word }
            guard m.nth < same.count else { return }
            let at = same[m.nth].range
            Spelling.replace(ps[m.para], at, new)
        }
    }
}

// MARK: - Проверка всей презентации

struct Typo: Equatable {
    let part: String, slide: Int, notes: Bool, para: Int, flaw: Flaw, text: String
    var range: NSRange { flaw.range }
    var word: String { flaw.word }
    var place: [Int] { [slide, notes ? 1 : 0, para, range.location] }
}

final class SpellModel: ObservableObject {
    @Published var typos: [Typo] = []
    @Published var now: Typo?
    @Published var guesses: [String] = []
    @Published var custom = ""
    @Published var fixed = 0
    weak var e: Editor?
    private var from = [0, 0, 0, 0]
    private var move = false
    private var watch: AnyCancellable?

    init(_ e: Editor) {
        self.e = e
        watch = e.$revision.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.scan() }
    }

    func restart() { from = [0, 0, 0, 0]; fixed = 0; e?.commit(); move = true; scan() }

    func scan() {
        guard let e = e else { return }
        var out: [Typo] = []
        for (i, s) in e.slides.enumerated() {
            for (part, notes) in [(s, false), (e.deck.related(s, "notesSlide") ?? "", true)] where !part.isEmpty {
                for (k, p) in Spelling.paragraphs(e.deck.tree(part)).enumerated() {
                    let t = Spelling.text(p)
                    if t.isEmpty { continue }
                    for f in Spelling.flaws(t) { out.append(Typo(part: part, slide: i, notes: notes, para: k, flaw: f, text: t)) }
                }
            }
        }
        typos = out.filter { !$0.place.lexicographicallyPrecedes(from) }
        let next = !move && now != nil && typos.contains(now!) ? now : typos.first
        if next != now || move {
            now = next
            guesses = next.map { $0.flaw.kind == .word ? Array(Spelling.guesses($0.word).prefix(8)) : [] } ?? []
            custom = guesses.first ?? next?.word ?? ""
        }
        if move { move = false; reveal() }
    }

    /// Слайд с ошибкой открывается, объект выделяется
    private func reveal() {
        guard let e = e, let t = now else { return }
        e.go(t.slide)
        guard !t.notes, let kids = e.spTree?.kids, let tree = e.deck.tree(t.part) else { if t.notes { e.showNotes = true }; return }
        let ps = Spelling.paragraphs(tree)
        guard t.para < ps.count else { return }
        let p = ps[t.para]
        for (i, k) in kids.enumerated() {
            var found = false
            k.walk { if $0 === p { found = true } }
            if found { e.selection = [i]; break }
        }
        e.canvas?.needsDisplay = true
    }

    func skip() {
        guard let t = now else { return }
        from = [t.slide, t.notes ? 1 : 0, t.para, NSMaxRange(t.range)]
        move = true; scan()
    }

    /// new == nil — исправление, которое предлагает само замечание
    func replace(_ new: String?, all: Bool) {
        guard let e = e, let t = now, new != "", let mine = new ?? t.flaw.fix else { return }
        e.commit()
        // С конца к началу: замены не сдвигают друг друга
        let list = (all ? typos.filter { $0.flaw.title == t.flaw.title && (t.flaw.kind == .form || $0.word == t.word) } : [t]).reversed()
        var done = 0
        e.edit("Орфография") {
            for x in list {
                let ps = Spelling.paragraphs(e.deck.edit(x.part))
                guard x.para < ps.count else { continue }
                let s = Spelling.text(ps[x.para]) as NSString
                guard NSMaxRange(x.range) <= s.length, s.substring(with: x.range) == x.word, let y = new ?? x.flaw.fix else { continue }   // текст успели поменять
                Spelling.replace(ps[x.para], x.range, y)
                done += 1
            }
        }
        fixed += done
        from = [t.slide, t.notes ? 1 : 0, t.para, t.range.location + (mine as NSString).length]
        move = true; scan()
    }

    func hush() { if let t = now { Punctuation.skip(t.flaw); move = true; scan() } }
    func ignore() { if let t = now { Spelling.ignore(t.word); move = true; scan() } }
    func learn() { if let t = now { Spelling.learn(t.word); move = true; scan() } }
}

final class SpellPanel: NSPanel {
    private static var panel: SpellPanel?

    /// Закрытая панель больше не следит за презентацией
    override func close() {
        parent?.removeChildWindow(self)
        super.close()
        contentView = nil
        if SpellPanel.panel === self { SpellPanel.panel = nil }
    }

    static func open(_ e: Editor) {
        panel?.close()
        guard let win = e.canvas?.window else { return }
        let m = SpellModel(e)
        let p = SpellPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 440), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = T("Орфография")
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = true
        p.contentView = NSHostingView(rootView: SpellView(m: m) { [weak p] in DispatchQueue.main.async { p?.close() } })
        let f = win.frame
        p.setFrameTopLeftPoint(NSPoint(x: f.maxX - 430, y: f.maxY - 190))
        win.addChildWindow(p, ordered: .above)
        p.makeKeyAndOrderFront(nil)
        panel = p
        m.restart()
    }
}

struct SpellView: View {
    @ObservedObject var m: SpellModel
    let close: () -> Void

    private func context(_ t: Typo) -> Text {
        let s = t.text.replacingOccurrences(of: "\u{2028}", with: " ").replacingOccurrences(of: "\u{FFFC}", with: "#") as NSString
        let a = max(0, t.range.location - 60), b = min(s.length, NSMaxRange(t.range) + 60)
        let left = (a > 0 ? "…" : "") + s.substring(with: NSRange(location: a, length: t.range.location - a))
        let right = s.substring(with: NSRange(location: NSMaxRange(t.range), length: b - NSMaxRange(t.range))) + (b < s.length ? "…" : "")
        return Text(left) + Text(t.flaw.kind == .word ? t.word : t.word.replacingOccurrences(of: " ", with: "␣")).foregroundColor(tint(t)).bold().underline() + Text(right)
    }

    private func tint(_ t: Typo) -> Color { t.flaw.kind == .word ? Tint.red : (t.flaw.kind == .form ? Tint.orange : Tint.blue) }

    /// Как будет выглядеть место после исправления
    private func after(_ t: Typo) -> String? {
        guard let f = t.flaw.fix else { return nil }
        let s = t.text as NSString, a = max(0, t.range.location - 22), b = min(s.length, NSMaxRange(t.range) + 22)
        return "…" + s.substring(with: NSRange(location: a, length: t.range.location - a)) + f + s.substring(with: NSRange(location: NSMaxRange(t.range), length: b - NSMaxRange(t.range))) + "…"
    }

    @ViewBuilder private func marks(_ t: Typo) -> some View {
        if let x = after(t) {
            VStack(alignment: .leading, spacing: 3) {
                Text(T("Станет")).font(.system(size: 10.5)).foregroundColor(.secondary)
                Text(x).font(.system(size: 12.5)).foregroundColor(Tint.green)
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else { Text(T("Исправьте это место прямо на слайде")).font(.system(size: 11.5)).foregroundColor(.secondary) }
        if t.flaw.kind == .comma { Text(T("Это подсказка: программа видит союз, но не смысл фразы.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
        VStack(spacing: 5) {
            if t.flaw.fix != nil {
                HStack(spacing: 6) {
                    button("checkmark.circle.fill", t.flaw.kind == .comma ? "Поставить запятую" : "Исправить", Tint.green) { m.replace(nil, all: false) }
                    if t.flaw.kind == .form { button("checkmark.circle", "Исправить такие же", Tint.green) { m.replace(nil, all: true) } }
                }
            }
            HStack(spacing: 6) {
                button("arrow.right.circle", "Пропустить", Tint.gray) { m.skip() }
                button("eye.slash", "Больше не показывать", Tint.gray) { m.hush() }
            }
        }
    }

    private func button(_ icon: String, _ title: String, _ tint: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack(spacing: 6) { Sym(icon).foregroundColor(tint).frame(width: 18); Text(T(title)).font(.system(size: 11.5)); Spacer(minLength: 0) }
                .padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(0.10)))
        }.buttonStyle(RibbonButton(tint: tint))
    }

    @ViewBuilder private func work(_ t: Typo) -> some View {
        HStack {
            Label(Tf("Слайд %@", String(t.slide + 1)) + (t.notes ? " · " + T("Заметки") : ""), systemImage: t.notes ? "note.text" : "rectangle").font(.system(size: 11.5, weight: .semibold)).foregroundColor(Tint.steel)
            Spacer()
            Text(Tf("Осталось: %@", String(m.typos.count))).font(.system(size: 11)).foregroundColor(.secondary)
        }
        Label(T(t.flaw.title), systemImage: t.flaw.kind == .word ? "textformat.abc" : "textformat.alt").font(.system(size: 12.5, weight: .semibold)).foregroundColor(tint(t))
        context(t).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 0.75))
        if t.flaw.kind != .word { marks(t) } else { spelling(t) }
    }

    @ViewBuilder private func spelling(_ t: Typo) -> some View {
        if m.guesses.isEmpty { Text(T("Похожих слов нет. Впишите правильное или добавьте это в словарь.")).font(.system(size: 11)).foregroundColor(.secondary) } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 5) {
                ForEach(m.guesses, id: \.self) { g in
                    Button { m.replace(g, all: false) } label: { Text(g).font(.system(size: 12.5, weight: .medium)).foregroundColor(Tint.blue).lineLimit(1).frame(maxWidth: .infinity).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(Tint.blue.opacity(0.11))) }
                        .buttonStyle(RibbonButton(tint: Tint.blue)).help(T("Заменить на это слово"))
                }
            }
        }
        TextField(T("Заменить на"), text: $m.custom).textFieldStyle(.roundedBorder)
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                button("checkmark.circle.fill", "Заменить", Tint.green) { m.replace(m.custom, all: false) }
                button("checkmark.circle", "Заменить везде", Tint.green) { m.replace(m.custom, all: true) }
            }.disabled(m.custom.isEmpty || m.custom == t.word)
            HStack(spacing: 6) {
                button("arrow.right.circle", "Пропустить", Tint.gray) { m.skip() }
                button("forward.circle", "Пропускать везде", Tint.gray) { m.ignore() }
            }
            button("text.book.closed.fill", "Добавить в словарь", Tint.violet) { m.learn() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if Spelling.russian == nil {
                Label(T("В macOS не найден русский словарь: русские слова не проверяются"), systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundColor(Tint.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let t = m.now { work(t) } else {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 44)).foregroundColor(Tint.green)
                    Text(T("Проверка закончена")).font(.system(size: 15, weight: .semibold))
                    Text(Tf("Исправлено мест: %@", String(m.fixed))).font(.system(size: 12)).foregroundColor(.secondary)
                    HStack { Button(T("Проверить сначала")) { m.restart() }; Button(T("Закрыть"), action: close).keyboardShortcut(.defaultAction) }
                    Spacer()
                }.frame(maxWidth: .infinity)
            }
            Spacer(minLength: 0)
        }.padding(14).frame(width: 400, height: 440)
    }
}

extension NSFont {
    var bold: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
}
