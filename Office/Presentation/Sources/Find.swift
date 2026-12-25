// Найти и заменить: по всем слайдам, таблицам, группам и заметкам. «е» и «ё», обычный и неразрывный пробел считаются одинаковыми.
import AppKit
import SwiftUI
import Combine

struct Hit: Identifiable, Equatable {
    let part: String, slide: Int, notes: Bool, para: Int, range: NSRange, text: String
    var id: String { "\(slide)|\(notes)|\(para)|\(range.location)" }
    var place: [Int] { [slide, notes ? 1 : 0, para, range.location] }
}

final class FindModel: ObservableObject {
    @Published var query = "" { didSet { if oldValue != query { soon() } } }
    @Published var new = ""
    @Published var cased = Habit.flag("find.cased", false) { didSet { Habit.set("find.cased", cased); scan(true) } }
    @Published var whole = Habit.flag("find.whole", false) { didSet { Habit.set("find.whole", whole); scan(true) } }
    @Published var notes = Habit.flag("find.notes", true) { didSet { Habit.set("find.notes", notes); scan(true) } }
    @Published private(set) var hits: [Hit] = []
    @Published private(set) var now: Hit?
    @Published private(set) var fixed = 0
    weak var e: Editor?
    private var watch: AnyCancellable?, wait: DispatchWorkItem?

    init(_ e: Editor) {
        self.e = e
        watch = e.$revision.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.scan(false) }
    }

    private static func plain(_ s: String) -> NSString { s.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "Ё", with: "Е").replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ") as NSString }
    /// Где в строке встречается искомое
    func ranges(_ s: String) -> [NSRange] {
        let t = FindModel.plain(s), q = FindModel.plain(query) as String
        guard !q.isEmpty else { return [] }
        var out: [NSRange] = [], from = 0
        func letter(_ i: Int) -> Bool { i >= 0 && i < t.length && UnicodeScalar(t.character(at: i)).map { CharacterSet.alphanumerics.contains($0) } ?? false }
        while from < t.length {
            let r = t.range(of: q, options: cased ? [.literal] : [.caseInsensitive, .literal], range: NSRange(location: from, length: t.length - from))
            if r.location == NSNotFound || r.length == 0 { break }
            if !whole || (!letter(r.location - 1) && !letter(NSMaxRange(r))) { out.append(r) }
            from = NSMaxRange(r)
        }
        return out
    }
    private func soon() {
        wait?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.scan(true) }
        wait = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: w)
    }
    /// jump — перейти к ближайшему найденному начиная с открытого слайда
    func scan(_ jump: Bool) {
        guard let e = e else { return }
        var out: [Hit] = []
        if !query.isEmpty {
            for (i, s) in e.slides.enumerated() {
                for (part, n) in [(s, false), (notes ? e.deck.related(s, "notesSlide") ?? "" : "", true)] where !part.isEmpty {
                    for (k, p) in Spelling.paragraphs(e.deck.tree(part)).enumerated() {
                        let t = Spelling.text(p)
                        for r in ranges(t) { out.append(Hit(part: part, slide: i, notes: n, para: k, range: r, text: t)) }
                    }
                }
            }
        }
        hits = out
        if jump { now = out.first { $0.slide >= e.index } ?? out.first; reveal() } else if let h = now, !out.contains(h) { now = out.first { !$0.place.lexicographicallyPrecedes(h.place) } ?? out.first }
        e.canvas?.needsDisplay = true
    }
    func pick(_ h: Hit) { now = h; reveal() }
    func step(_ d: Int) {
        guard !hits.isEmpty else { NSSound.beep(); return }
        let i = now.flatMap { hits.firstIndex(of: $0) } ?? (d > 0 ? -1 : 0)
        now = hits[(i + d + hits.count) % hits.count]
        reveal()
    }
    private func object(_ h: Hit) -> Int? {
        guard let e = e, !h.notes, let kids = e.deck.tree(h.part)?.at("cSld/spTree")?.kids else { return nil }
        let ps = Spelling.paragraphs(e.deck.tree(h.part))
        guard h.para < ps.count else { return nil }
        let p = ps[h.para]
        return kids.firstIndex { k in var f = false; k.walk { if $0 === p { f = true } }; return f }
    }
    private func reveal() {
        guard let e = e, let h = now else { return }
        e.go(h.slide)
        if h.notes { e.showNotes = true } else if let i = object(h) { e.selection = [i] }
        e.canvas?.needsDisplay = true
    }
    /// all: false — только текущее место
    func replace(all: Bool) {
        guard let e = e, let h = now else { NSSound.beep(); return }
        e.commit()
        let list = all ? hits : [h]
        var done = 0
        e.edit("Замена") {
            for x in list.reversed() {
                let ps = Spelling.paragraphs(e.deck.edit(x.part))
                guard x.para < ps.count, Spelling.text(ps[x.para]) == x.text || all else { continue }
                let s = Spelling.text(ps[x.para]) as NSString
                guard NSMaxRange(x.range) <= s.length else { continue }
                Spelling.replace(ps[x.para], x.range, new)
                done += 1
            }
        }
        fixed += done
        scan(false)
        if !all { now = hits.first { !$0.place.lexicographicallyPrecedes([h.slide, h.notes ? 1 : 0, h.para, h.range.location + (new as NSString).length]) } ?? hits.first; reveal() }
    }

    /// Найденное на открытом слайде подсвечивается, текущее место — ярче
    func paint(_ cg: CGContext, _ r: Renderer) {
        guard !query.isEmpty, let e = e else { return }
        var main: (obj: Int, nth: Int)?
        if let h = now, h.slide == e.index, let o = object(h) {
            let same = hits.filter { $0.part == h.part && object($0) == o }
            if let n = same.firstIndex(of: h) { main = (obj: o, nth: n) }
        }
        var seen: [Int: Int] = [:]
        for it in r.items() {
            let o = it.path[0]
            for w in r.words(it) {
                for q in ranges(w.l.storage.string) {
                    let n = seen[o] ?? 0
                    seen[o] = n + 1
                    let on = main.map { $0.obj == o && $0.nth == n } ?? false
                    cg.saveGState()
                    cg.concatenate(w.t)
                    cg.setFillColor((on ? NSColor.systemOrange : NSColor.systemYellow).withAlphaComponent(on ? 0.55 : 0.38).cgColor)
                    for b in Renderer.rects(w, q) { cg.addPath(CGPath(roundedRect: b.insetBy(dx: -1, dy: 0), cornerWidth: min(2, b.width / 2 + 1), cornerHeight: min(2, b.height / 2), transform: nil)); cg.fillPath() }
                    cg.restoreGState()
                }
            }
        }
    }
}

final class FindPanel: NSPanel {
    private static var panel: FindPanel?
    private(set) var model: FindModel?
    static func model(_ e: Editor) -> FindModel? { panel?.model.flatMap { $0.e === e ? $0 : nil } }

    override func close() {
        let c = model?.e?.canvas
        parent?.removeChildWindow(self)
        super.close()
        contentView = nil; model = nil
        if FindPanel.panel === self { FindPanel.panel = nil }
        c?.needsDisplay = true
    }
    override func cancelOperation(_ sender: Any?) { close() }

    static func open(_ e: Editor) {
        // Выделенные слова сразу становятся искомыми
        var word = ""
        if let tv = e.canvas?.textView, tv.selectedRange().length > 0 { word = (tv.string as NSString).substring(with: tv.selectedRange()) }
        if word.contains("\n") || word.count > 80 { word = "" }
        e.commit()
        if let p = panel, let m = p.model, m.e === e { if !word.isEmpty { m.query = word }; p.makeKeyAndOrderFront(nil); return }
        panel?.close()
        guard let win = e.canvas?.window else { return }
        let m = FindModel(e)
        let p = FindPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 470), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = T("Найти и заменить")
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = true
        p.model = m
        p.contentView = NSHostingView(rootView: FindView(m: m))
        let f = win.frame
        p.setFrameTopLeftPoint(NSPoint(x: f.maxX - 430, y: f.maxY - 190))
        win.addChildWindow(p, ordered: .above)
        p.makeKeyAndOrderFront(nil)
        panel = p
        if !word.isEmpty { m.query = word }
    }
    static func step(_ e: Editor, _ d: Int) { if let m = model(e), !m.query.isEmpty { m.step(d) } else { open(e) } }
}

struct FindView: View {
    @ObservedObject var m: FindModel
    @FocusState private var typing: Bool
    init(m: FindModel) { self.m = m }

    private func snippet(_ h: Hit) -> Text {
        let s = h.text.replacingOccurrences(of: "\u{2028}", with: " ").replacingOccurrences(of: "\u{FFFC}", with: "#") as NSString
        let a = max(0, h.range.location - 26), end = NSMaxRange(h.range), b = min(s.length, end + 44)
        let left = (a > 0 ? "…" : "") + s.substring(with: NSRange(location: a, length: h.range.location - a)), right = s.substring(with: NSRange(location: end, length: b - end)) + (b < s.length ? "…" : "")
        return Text(left) + Text(s.substring(with: h.range)).bold().foregroundColor(Tint.orange) + Text(right)
    }
    private func action(_ icon: String, _ title: String, _ c: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack(spacing: 6) { Sym(icon).foregroundColor(c); Text(T(title)).font(.system(size: 11.5)) }.padding(.horizontal, 9).frame(maxWidth: .infinity).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(c.opacity(0.11)))
        }.buttonStyle(RibbonButton(tint: c))
    }
    private var count: String {
        if m.query.isEmpty { return "" }
        guard !m.hits.isEmpty else { return T("Не найдено") }
        let i = m.now.flatMap { m.hits.firstIndex(of: $0) }.map { String($0 + 1) } ?? "–"
        return i + " / " + String(m.hits.count)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Sym("magnifyingglass").foregroundColor(Tint.blue).frame(width: 18)
                TextField(T("Найти"), text: $m.query).textFieldStyle(.roundedBorder).focused($typing).onSubmit { m.step(1) }
                Small(icon: "chevron.up", help: T("Найти предыдущее"), tint: Tint.blue) { m.step(-1) }.disabled(m.hits.isEmpty)
                Small(icon: "chevron.down", help: T("Найти следующее"), tint: Tint.blue) { m.step(1) }.disabled(m.hits.isEmpty)
            }
            HStack(spacing: 7) {
                Sym("arrow.2.squarepath").foregroundColor(Tint.green).frame(width: 18)
                TextField(T("Заменить на"), text: $m.new).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 12) {
                Toggle(T("С учётом регистра"), isOn: $m.cased); Toggle(T("Слово целиком"), isOn: $m.whole); Toggle(T("Заметки"), isOn: $m.notes)
            }.toggleStyle(.checkbox).font(.system(size: 11.5))
            HStack(spacing: 6) {
                action("checkmark.circle.fill", "Заменить", Tint.green) { m.replace(all: false) }
                action("checkmark.circle", "Заменить везде", Tint.green) { m.replace(all: true) }
            }.disabled(m.hits.isEmpty)
            HStack {
                Text(count).font(.system(size: 11.5, weight: .semibold)).foregroundColor(m.hits.isEmpty ? Tint.red : .secondary)
                Spacer()
                if m.fixed > 0 { Text(Tf("Заменено: %@", String(m.fixed))).font(.system(size: 11.5)).foregroundColor(Tint.green) }
            }
            ScrollViewReader { sc in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(m.hits) { h in
                            let on = h == m.now
                            Button { m.pick(h) } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    HStack(spacing: 3) { if h.notes { Image(systemName: "note.text").font(.system(size: 9)) }; Text(String(h.slide + 1)).font(.system(size: 11, weight: .bold)) }.foregroundColor(.white).padding(.horizontal, 6).frame(height: 18).background(Capsule().fill(h.notes ? Tint.orange : Tint.steel))
                                    snippet(h).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                                }.padding(6).background(RoundedRectangle(cornerRadius: 6).fill(on ? Tint.blue.opacity(0.16) : Color.clear)).contentShape(Rectangle())
                            }.buttonStyle(.plain).id(h.id)
                        }
                    }.padding(4)
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 0.75))
                .onChange(of: m.now?.id) { i in if let i = i { sc.scrollTo(i) } }
            }
        }.padding(14).frame(width: 400, height: 470).onAppear { typing = true }
    }
}
