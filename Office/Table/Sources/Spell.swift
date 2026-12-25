// Орфография: словари macOS, всё на этом Mac. Проверяются ячейки с текстом, формулы и числа пропускаются.
import AppKit
import SwiftUI

enum Spelling {
    static let tag = NSSpellChecker.uniqueSpellDocumentTag()
    private static var known: [String: Bool] = [:]          // слово → ошибка ли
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

    /// Неверные слова текста
    static func errors(_ s: String) -> [NSRange] {
        let ns = s as NSString, all = NSRange(location: 0, length: ns.length), skip = links.matches(in: s, range: all).map { $0.range }
        return words.matches(in: s, range: all).map { $0.range }.filter { r in !skip.contains { NSIntersectionRange($0, r).length > 0 } && isWrong(ns.substring(with: r)) }
    }
    static func guesses(_ w: String) -> [String] {
        NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: (w as NSString).length), in: w, language: language(w), inSpellDocumentWithTag: tag) ?? []
    }
    static func ignore(_ w: String) { NSSpellChecker.shared.ignoreWord(w, inSpellDocumentWithTag: tag); known = [:] }
    static func learn(_ w: String) { NSSpellChecker.shared.learnWord(w); known = [:] }
}

final class SpellModel: ObservableObject {
    struct Hit { let sheet: Sheet, pos: Pos, range: NSRange, word: String, text: String }
    weak var e: Editor?
    @Published var now: Hit?
    @Published var over = false
    @Published var fixed = 0
    private var at = (sheet: 0, r: 0, c: 0, from: 0), all: [String: String] = [:]
    init(_ e: Editor) { self.e = e; at.sheet = e.at; scan() }

    /// Следующая ошибка: текущий лист, потом остальные
    func scan() { while step() {} }
    /// true — слово исправлено само, нужно искать дальше
    private func step() -> Bool {
        guard let e = e else { return false }
        let n = e.book.sheets.count, first = e.at
        var seen = 0
        while seen <= n {
            let s = e.book.sheets[at.sheet]
            if !s.hidden {
                while at.r < s.d.rows.count {
                    let row = s.d.rows[at.r]
                    var i = row.find(at.c).i
                    while i < row.cells.count {
                        let x = row.cells[i], c = Int(x.c)
                        if c != at.c { at.from = 0 }
                        at.c = c
                        if x.f == nil, let t = x.v.string, e.pivotAt(s, Pos(at.r, c)) == nil {
                            for r in Spelling.errors(t) where r.location >= at.from {
                                let w = (t as NSString).substring(with: r)
                                if let k = all[w] { put(Hit(sheet: s, pos: Pos(at.r, c), range: r, word: w, text: t), k); return true }
                                now = Hit(sheet: s, pos: Pos(at.r, c), range: r, word: w, text: t)
                                if let k = e.book.sheets.firstIndex(where: { $0 === s }), k != e.at { e.open(k) }
                                e.go(Pos(at.r, c))
                                return false
                            }
                        }
                        i += 1; at.from = 0; at.c = c + 1
                    }
                    at.r += 1; at.c = 0; at.from = 0
                }
            }
            seen += 1
            at = (sheet: (at.sheet + 1) % n, r: 0, c: 0, from: 0)
            if at.sheet == first || seen >= n { break }
        }
        now = nil; over = true
        return false
    }
    private func put(_ h: Hit, _ w: String) {
        let t = (h.text as NSString).replacingCharacters(in: h.range, with: w)
        try? e?.enter(t.hasPrefix("=") ? "'" + t : t, h.sheet, h.pos)
        fixed += 1
        at.from = h.range.location + (w as NSString).length
    }
    func replace(_ w: String, all a: Bool) { guard let h = now else { return }; if a { all[h.word] = w }; put(h, w); scan() }
    func skip() { guard let h = now else { return }; at.from = h.range.location + h.range.length; scan() }
    func ignore() { guard let h = now else { return }; Spelling.ignore(h.word); scan() }
    func learn() { guard let h = now else { return }; Spelling.learn(h.word); scan() }
}

enum SpellPanel {
    private static var panel: NSPanel?
    static func open(_ e: Editor) {
        if let g = e.grid, g.editor != nil, !g.finish() { return }
        panel?.close()
        guard let win = e.grid?.window else { return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 330), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = T("Орфография"); p.isReleasedWhenClosed = false; p.hidesOnDeactivate = true
        p.contentView = NSHostingView(rootView: SpellView(m: SpellModel(e)) { [weak p] in p?.close() })
        p.setFrameTopLeftPoint(NSPoint(x: max(win.frame.minX + 20, win.frame.maxX - 450), y: win.frame.maxY - 190))
        p.makeKeyAndOrderFront(nil)
        panel = p
    }
}

struct SpellView: View {
    @ObservedObject var m: SpellModel
    let close: () -> Void
    @State private var text = ""
    init(m: SpellModel, close: @escaping () -> Void) { self.m = m; self.close = close }
    private func line(_ h: SpellModel.Hit) -> Text {
        let ns = h.text as NSString, a = max(0, h.range.location - 60), b = min(ns.length, NSMaxRange(h.range) + 60)
        return Text(ns.substring(with: NSRange(location: a, length: h.range.location - a))) + Text(h.word).bold().foregroundColor(Tint.red) + Text(ns.substring(with: NSRange(location: NSMaxRange(h.range), length: b - NSMaxRange(h.range))))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let h = m.now {
                HStack { Text(h.sheet.name + ", " + h.pos.text).font(.system(size: 11)).foregroundColor(.secondary); Spacer(); if m.fixed > 0 { Text(Tf("Исправлено: %@", String(m.fixed))).font(.system(size: 11)).foregroundColor(Tint.green) } }
                line(h).font(.system(size: 13)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).padding(9).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(Spelling.guesses(h.word), id: \.self) { w in Button { m.replace(w, all: false) } label: { Text(w).font(.system(size: 12.5)).lineLimit(1).frame(maxWidth: .infinity).frame(height: 26) }.buttonStyle(RibbonButton(on: true, tint: Tint.green)) }
                    }
                }.frame(height: 100)
                HStack { TextField(h.word, text: $text).textFieldStyle(.roundedBorder); Button(T("Заменить")) { m.replace(text, all: false); text = "" }.disabled(text.isEmpty); Button(T("Заменить везде")) { m.replace(text, all: true); text = "" }.disabled(text.isEmpty) }
                HStack { Button(T("Пропустить")) { m.skip() }; Button(T("Пропускать всегда")) { m.ignore() }; Button(T("В словарь")) { m.learn() }; Spacer() }
            } else {
                Spacer()
                HStack { Spacer(); VStack(spacing: 8) { Sym("checkmark.circle.fill").font(.system(size: 34)).foregroundColor(Tint.green); Text(T("Ошибок больше нет")).font(.system(size: 13, weight: .semibold)); if m.fixed > 0 { Text(Tf("Исправлено: %@", String(m.fixed))).foregroundColor(.secondary) } }; Spacer() }
                Spacer()
                HStack { Spacer(); Button(T("Готово")) { close() }.keyboardShortcut(.defaultAction) }
            }
        }.padding(14).frame(width: 420, height: 330)
    }
}
