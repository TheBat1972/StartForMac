// Найти и заменить. «е» и «ё», обычный и неразрывный пробел считаются одинаковыми.
import AppKit
import SwiftUI

/// Найденное место: в основном тексте или в таблице, стоящей отдельно
struct Hit { let box: TBox?, r: NSRange }

final class FindModel: ObservableObject {
    @Published var query = "" { didSet { if oldValue != query { scan(true) } } }
    @Published var new = ""
    @Published var cased = Habit.flag("find.cased", false) { didSet { Habit.set("find.cased", cased); scan(true) } }
    @Published var whole = Habit.flag("find.whole", false) { didSet { Habit.set("find.whole", whole); scan(true) } }
    @Published private(set) var hits: [Hit] = []
    @Published private(set) var at = -1
    @Published private(set) var fixed = 0
    weak var e: Editor? { didSet { scan(false) } }

    private static func plain(_ s: String) -> NSString { s.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "Ё", with: "Е").replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ") as NSString }
    func scan(_ jump: Bool) {
        guard let e = e else { return }
        // Убранное, но ещё не принятое, не ищется: иначе замена находила бы прежнее слово снова и снова
        var out = look(e.scene.store.string, nil).filter { h in (e.scene.store.at(.dxIn, h.r.location) as InPath?)?.list.contains { $0.gone } != true }
        for s in e.pages.spots.sorted(by: { $0.par < $1.par }) { if let t = s.box.isle { out += look(t.story.store.string, t) } }
        hits = out
        paint()
        if jump {
            fixed = 0; at = -1
            let p = e.sel.location, b = e.last?.box
            let first = out.firstIndex(where: { $0.box === b && $0.r.location >= p }) ?? 0
            if !out.isEmpty { show(first) }
        } else { at = min(at, out.count - 1) }
    }
    private func look(_ s: String, _ box: TBox?) -> [Hit] {
        let t = FindModel.plain(s), q = FindModel.plain(query) as String
        var out: [Hit] = [], from = 0
        func letter(_ i: Int) -> Bool { i >= 0 && i < t.length && UnicodeScalar(t.character(at: i)).map { CharacterSet.alphanumerics.contains($0) } ?? false }
        while !q.isEmpty, from < t.length {
            let r = t.range(of: q, options: cased ? [.literal] : [.caseInsensitive, .literal], range: NSRange(location: from, length: t.length - from))
            if r.location == NSNotFound || r.length == 0 { break }
            if !whole || (!letter(r.location - 1) && !letter(NSMaxRange(r))) { out.append(Hit(box: box, r: r)) }
            from = NSMaxRange(r)
        }
        return out
    }
    /// Найденное подсвечивается поверх текста, в документ это не попадает
    private func paint() {
        guard let e = e else { return }
        for l in [e.pages.layout] + e.pages.spots.compactMap({ $0.box.isle?.layout }) { l.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: l.textStorage?.length ?? 0)) }
        for h in hits.prefix(3000) { (h.box?.layout ?? e.pages.layout).addTemporaryAttribute(.backgroundColor, value: NSColor(srgbRed: 1, green: 0.86, blue: 0.35, alpha: 0.75), forCharacterRange: h.r) }
    }
    func clear() { hits = []; paint() }
    private func show(_ i: Int) {
        guard let e = e, hits.indices.contains(i) else { return }
        at = i
        e.closeHead(); e.unpick()
        go(hits[i], e)
        guard let p = e.pane else { return }
        let r = hits[i].r
        p.setSelectedRange(r); p.scrollRangeToVisible(r); p.showFindIndicator(for: r)
    }
    func step(_ d: Int) { guard !hits.isEmpty else { NSSound.beep(); return }; show(at < 0 ? 0 : (at + d + hits.count) % hits.count) }
    private func go(_ h: Hit, _ e: Editor) { if let b = h.box { e.enter(b.pane(e)) } else { e.goHome() } }
    private func put(_ h: Hit) {
        guard let e = e else { return }
        go(h, e)
        let r = h.r
        var a = e.store.attributes(at: r.location, effectiveRange: nil)
        for k in [NSAttributedString.Key.dxObj, .dxMarks, .attachment, .dxSrc] { a[k] = nil }
        e.exchange(r, NSAttributedString(string: new, attributes: a), "Замена")
    }
    func replace(all: Bool) {
        guard let e = e, !hits.isEmpty else { NSSound.beep(); return }
        e.closeHead()
        if all {
            let n = hits.count
            e.undo?.beginUndoGrouping()
            for r in hits.reversed() { put(r) }
            e.undo?.endUndoGrouping()
            scan(false); fixed = n; at = -1
        } else {
            if at < 0 { step(1); return }
            let i = at, k = fixed
            put(hits[i]); scan(false); fixed = k + 1
            if !hits.isEmpty { show(min(i, hits.count - 1)) }
        }
    }
}

struct FindView: View {
    @ObservedObject var m: FindModel
    @FocusState private var typing: Bool
    init(m: FindModel) { self.m = m }
    private func action(_ icon: String, _ title: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack(spacing: 6) { Sym(icon).foregroundColor(Tint.green); Text(T(title)).font(.system(size: 11.5)) }.padding(.horizontal, 9).frame(maxWidth: .infinity).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(Tint.green.opacity(0.12)))
        }.buttonStyle(RibbonButton(tint: Tint.green))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Sym("magnifyingglass").foregroundColor(Tint.blue).frame(width: 18)
                TextField(T("Найти"), text: $m.query).textFieldStyle(.roundedBorder).focused($typing).onSubmit { m.step(1) }
                Small(icon: "chevron.up", help: T("Найти предыдущее"), tint: Tint.blue) { m.step(-1) }.disabled(m.hits.isEmpty)
                Small(icon: "chevron.down", help: T("Найти следующее"), tint: Tint.blue) { m.step(1) }.disabled(m.hits.isEmpty)
            }
            HStack(spacing: 7) { Sym("arrow.2.squarepath").foregroundColor(Tint.green).frame(width: 18); TextField(T("Заменить на"), text: $m.new).textFieldStyle(.roundedBorder) }
            HStack(spacing: 14) { Toggle(T("С учётом регистра"), isOn: $m.cased); Toggle(T("Слово целиком"), isOn: $m.whole) }.toggleStyle(.checkbox).font(.system(size: 11.5))
            HStack(spacing: 6) { action("checkmark.circle.fill", "Заменить") { m.replace(all: false) }; action("checkmark.circle", "Заменить везде") { m.replace(all: true) } }.disabled(m.hits.isEmpty)
            HStack {
                if !m.query.isEmpty { Text(m.hits.isEmpty ? T("Не найдено") : (m.at < 0 ? "–" : String(m.at + 1)) + " / " + String(m.hits.count)).font(.system(size: 11.5, weight: .semibold)).foregroundColor(m.hits.isEmpty ? Tint.red : .secondary) }
                Spacer()
                if m.fixed > 0 { Text(Tf("Заменено: %@", String(m.fixed))).font(.system(size: 11.5)).foregroundColor(Tint.green) }
            }
        }.padding(14).frame(width: 340).onAppear { typing = true }
    }
}

final class FindPanel: NSObject, NSWindowDelegate {
    private static let shared = FindPanel()
    private var window: NSPanel?
    private let model = FindModel()
    static func open(_ e: Editor) {
        let s = shared
        if s.window == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 190), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.isFloatingPanel = true; w.hidesOnDeactivate = true; w.delegate = s
            w.contentView = NSHostingView(rootView: LangRefresh { FindView(m: s.model) })
            s.window = w
        }
        s.window?.title = T("Найти и заменить")
        let word = e.sel.length > 0 && e.sel.length < 80 ? (e.store.string as NSString).substring(with: e.sel) : ""
        s.model.e = e
        if !word.isEmpty, !word.contains("\n") { s.model.query = word }
        if let h = e.pane?.window?.frame, let w = s.window, !w.isVisible { w.setFrameTopLeftPoint(NSPoint(x: h.maxX - 370, y: h.maxY - 160)) }
        s.window?.makeKeyAndOrderFront(nil)
    }
    static func step(_ e: Editor, _ d: Int) { if shared.model.e !== e || shared.model.query.isEmpty { open(e) } else { shared.model.scan(false); shared.model.step(d) } }
    func windowWillClose(_ n: Notification) { model.clear() }
}
