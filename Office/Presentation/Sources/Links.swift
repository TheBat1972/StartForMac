// Ссылки на тексте и объектах: сайт, почта, файл, другой слайд. Записываются так же, как в PowerPoint.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum LinkTo: Equatable {
    case web(String), mail(String, String), file(String), slide(String), step(String), other

    static let steps: [(id: String, title: String, icon: String)] = [
        ("firstslide", "Первый слайд", "backward.end.fill"), ("previousslide", "Предыдущий слайд", "chevron.left"), ("nextslide", "Следующий слайд", "chevron.right"),
        ("lastslide", "Последний слайд", "forward.end.fill"), ("lastslideviewed", "Вернуться туда, откуда пришли", "arrow.uturn.backward"), ("endshow", "Завершить показ", "xmark.circle.fill")
    ]

    static func read(_ h: XNode, _ d: Deck, _ part: String) -> LinkTo? {
        let act = h["action"] ?? ""
        if act.hasPrefix("ppaction://media") || act.hasPrefix("ppaction://noaction") { return nil }
        if let r = act.range(of: "jump=") { return .step(String(act[r.upperBound...])) }
        guard let rel = d.rel(part, id: h.rAttr("id")) else { return nil }
        if rel.kind == "slide" { return .slide(rel.target) }
        guard rel.external else { return .other }
        let t = rel.target, low = t.lowercased()
        if low.hasPrefix("mailto:") {
            let b = String(t.dropFirst(7)), k = b.components(separatedBy: "?")
            let s = k.count > 1 ? k[1].components(separatedBy: "&").first { $0.lowercased().hasPrefix("subject=") }.map { String($0.dropFirst(8)) } ?? "" : ""
            return .mail(k[0].removingPercentEncoding ?? k[0], s.removingPercentEncoding ?? s)
        }
        if low.hasPrefix("file:") || act.hasPrefix("ppaction://hlinkfile") || act.hasPrefix("ppaction://hlinkpres") || !t.contains(":") { return .file(t) }
        return .web(t)
    }
    /// Узел для файла; нужная связь добавляется к слайду
    func node(_ d: Deck, _ part: String) -> XNode? {
        func ext(_ s: String) -> String { d.addRel(part, kind: "hyperlink", target: s, external: true) }
        switch self {
        case .web(let s): return XNode("a:hlinkClick", [(k: "r:id", v: ext(s))])
        case .mail(let a, let s):
            let q = s.isEmpty ? "" : "?subject=" + (s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            return XNode("a:hlinkClick", [(k: "r:id", v: ext("mailto:" + a + q))])
        case .file(let s): return XNode("a:hlinkClick", [(k: "r:id", v: ext(s)), (k: "action", v: "ppaction://hlinkfile")])
        case .slide(let p): return XNode("a:hlinkClick", [(k: "r:id", v: d.addRel(part, kind: "slide", target: p)), (k: "action", v: "ppaction://hlinksldjump")])
        case .step(let s): return XNode("a:hlinkClick", [(k: "r:id", v: ""), (k: "action", v: "ppaction://hlinkshowjump?jump=" + s)])
        case .other: return nil
        }
    }

    static func url(_ s: String) -> URL? { URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "%#"))).flatMap { URL(string: $0) } }
    /// Относительный путь отсчитывается от папки презентации
    static func path(_ s: String, _ base: URL?) -> URL? {
        if s.lowercased().hasPrefix("file:") { return url(s) }
        let p = s.removingPercentEncoding ?? s
        if p.hasPrefix("/") { return URL(fileURLWithPath: p) }
        return base.map { $0.deletingLastPathComponent().appendingPathComponent(p.replacingOccurrences(of: "\\", with: "/")).standardizedFileURL }
    }
    /// Открывает сайт, письмо или файл. Программы и сценарии по ссылке не запускаются: их только показывает Finder
    @discardableResult static func open(_ to: LinkTo, _ base: URL?) -> Bool {
        switch to {
        case .web(let s):
            guard let u = url(s), ["http", "https", "ftp", "tel", "facetime", "sms"].contains(u.scheme?.lowercased() ?? "") else { return false }
            return NSWorkspace.shared.open(u)
        case .mail(let a, let s):
            guard let u = url("mailto:" + a + (s.isEmpty ? "" : "?subject=" + (s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))) else { return false }
            return NSWorkspace.shared.open(u)
        case .file(let s):
            guard let u = path(s, base), FileManager.default.fileExists(atPath: u.path) else { return false }
            let type = (try? u.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            let risky = type.map { t in [UTType.executable, .script, .application, .applicationBundle, .diskImage].contains { t.conforms(to: $0) } } ?? true
            if risky || ["command", "tool", "terminal", "workflow", "scpt", "pkg", "mpkg", "app", "webloc", "inetloc", "fileloc"].contains(u.pathExtension.lowercased()) { NSWorkspace.shared.activateFileViewerSelecting([u]); return true }
            return NSWorkspace.shared.open(u)
        default: return false
        }
    }
}

// MARK: - Где на слайде ссылки

struct Spot {
    let id: String, rects: [CGRect], t: CGAffineTransform, node: XNode
    func contains(_ p: CGPoint) -> Bool { let q = p.applying(t.inverted()); return rects.contains { $0.insetBy(dx: -2, dy: -2).contains(q) } }
}

/// Готовый текст объекта: раскладка, где она начинается, ячейка и поворот
struct Words { let l: TextLayout, at: CGPoint, cell: TextTarget.Cell?, t: CGAffineTransform }

extension Renderer {
    func words(_ it: Item) -> [Words] {
        if let tl = table(it) {
            return tl.cells.compactMap { c in c.text.map { Words(l: $0, at: Renderer.cellTextRect(c, height: $0.height).origin, cell: TextTarget.Cell(row: c.row, col: c.col), t: it.outer) } }
        }
        guard it.node.local == "sp", let body = it.node.first("txBody"), !body.innerText.isEmpty else { return [] }
        let b = textBox(it, body), m = measure(b), f = it.frame
        var t = CGAffineTransform.identity
        if b.vertical != 0 { t = CGAffineTransform(translationX: b.area.midX, y: b.area.midY).rotated(by: CGFloat(b.vertical * .pi / 180)).translatedBy(x: -b.area.midX, y: -b.area.midY) }
        let turn = Frame(x: f.x, y: f.y, w: f.w, h: f.h, rot: f.rot + (f.flipV ? 180 : 0)).transform(flip: false)
        return [Words(l: m.0, at: m.1.origin, cell: nil, t: t.concatenating(turn).concatenating(it.outer))]
    }
    /// Прямоугольники, которые занимают буквы, — по одному на строку
    static func rects(_ w: Words, _ r: NSRange) -> [CGRect] {
        guard let tc = w.l.manager.textContainers.first, w.l.manager.textContainers.count == 1, r.length > 0 else { return [] }
        let g = w.l.manager.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
        var out: [CGRect] = []
        w.l.manager.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { q, _ in out.append(q.offsetBy(dx: w.at.x, dy: w.at.y)) }
        return out
    }
    func links() -> [Spot] {
        var out: [Spot] = []
        for it in items() {
            let nv = it.node.elements.first?.first("cNvPr"), id = nv?["id"] ?? "", f = it.frame
            if let h = nv?.first("hlinkClick"), LinkTo.read(h, ctx.deck, ctx.part) != nil {
                out.append(Spot(id: id, rects: [f.rect], t: f.transform(flip: false).concatenating(it.outer), node: h))
            }
            for w in words(it) {
                let s = w.l.storage
                s.enumerateAttribute(.pxRun, in: NSRange(location: 0, length: s.length), options: []) { v, r, _ in
                    guard let n = (v as? XBox)?.node, let h = n.first("hlinkClick") ?? n.first("rPr")?.first("hlinkClick"), LinkTo.read(h, ctx.deck, ctx.part) != nil else { return }
                    out.append(Spot(id: id, rects: Renderer.rects(w, r), t: w.t, node: h))
                }
            }
        }
        return out
    }
}

extension Deck {
    /// Связи для ссылок, на которые на слайде больше ничто не указывает
    func pruneLinks(_ part: String) {
        guard let t = tree(part) else { return }
        var used = Set<String>()
        t.walk { n in for a in n.attrs { used.insert(a.v) } }
        for r in rels(part) where ["hyperlink", "slide"].contains(r.kind) && !used.contains(r.id) { removeRel(part, id: r.id) }
    }
}

// MARK: - Окно ссылки

/// Цвет ссылки: не трогать, как в теме или свой
enum LinkTone { case keep, theme, own(ColorSpec) }

final class LinkModel: ObservableObject {
    enum Mode: String, CaseIterable { case web, slide, file, mail }
    @Published var mode = Mode.web
    @Published var web = ""
    @Published var mail = ""
    @Published var subject = ""
    @Published var file = ""
    @Published var text = ""
    @Published var slide: String?
    @Published var step: String?
    @Published var tone = LinkTone.keep
    var ctx: Ctx?                 // задан, только если красить есть что: ссылка стоит на словах
    var was: NSColor?             // цвет, который у ссылки сейчас
    let deck: Deck, had: Bool, withText: Bool
    var color: Color {
        let theme = ctx?.themeColor("hlink").ns ?? .linkColor
        switch tone {
        case .keep: return Color(nsColor: was ?? theme)
        case .theme: return Color(nsColor: theme)
        case .own(let c): return Color(nsColor: ctx?.color(in: XNode("x", [], [c.node]))?.ns ?? theme)
        }
    }

    init(_ d: Deck, _ now: LinkTo?, _ t: String?) {
        deck = d; had = now != nil; withText = t != nil; text = t ?? ""
        switch now {
        case .some(.web(let s)): web = s
        case .some(.mail(let a, let s)): mode = .mail; mail = a; subject = s
        case .some(.file(let s)): mode = .file; file = s
        case .some(.slide(let p)): mode = .slide; slide = p
        case .some(.step(let s)): mode = .slide; step = s
        default:
            // Адрес уже набран или лежит в буфере обмена
            let c = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let x = t, x.contains("@"), !x.contains(" ") { mode = .mail; mail = x } else if let x = t, LinkModel.looks(x) { web = x } else if c.lowercased().hasPrefix("http"), !c.contains(" "), c.count < 2000 { web = c }
        }
    }
    static func looks(_ s: String) -> Bool { !s.contains(" ") && (s.lowercased().hasPrefix("http") || s.lowercased().hasPrefix("www.")) }

    var result: LinkTo? {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch mode {
        case .web:
            let s = clean(web)
            if s.isEmpty { return nil }
            return .web(s.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil ? s : "https://" + s)
        case .mail: return clean(mail).contains("@") ? .mail(clean(mail), clean(subject)) : nil
        case .file: return clean(file).isEmpty ? nil : .file(file)
        case .slide: return step.map { .step($0) } ?? slide.map { .slide($0) }
        }
    }
    /// Что будет написано, если текст не задан
    var hint: String {
        switch result {
        case .some(.web(let s)): return s
        case .some(.mail(let a, _)): return a
        case .some(.file(let s)): return LinkTo.url(s)?.lastPathComponent ?? s
        case .some(.slide(let p)): return Tf("Слайд %@", String((deck.slides.firstIndex(of: p) ?? 0) + 1))
        case .some(.step(let s)): return T(LinkTo.steps.first { $0.id == s }?.title ?? "")
        default: return ""
        }
    }
    var label: String { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? hint : text }
    func choose() {
        let o = NSOpenPanel()
        o.message = T("Выберите файл, который откроется по ссылке")
        if o.runModal() == .OK, let u = o.url { file = u.absoluteString }
    }
}

struct LinkView: View {
    @ObservedObject var m: LinkModel
    let e: Editor
    let done: (LinkTo?) -> Void, cancel: () -> Void
    @State private var paint = false
    init(m: LinkModel, e: Editor, done: @escaping (LinkTo?) -> Void, cancel: @escaping () -> Void) { self.m = m; self.e = e; self.done = done; self.cancel = cancel }
    private var tone: some View {
        HStack(spacing: 10) {
            Text(T("Цвет ссылки")).font(.system(size: 11.5)).foregroundColor(.secondary)
            Button { paint = true } label: {
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 4).fill(m.color).overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line)).frame(width: 30, height: 16)
                    Text(m.label.isEmpty ? T("Ссылка") : m.label).underline().font(.system(size: 12.5)).foregroundColor(m.color).lineLimit(1).truncationMode(.middle).frame(maxWidth: 300, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundColor(.secondary)
                }.padding(.horizontal, 8).frame(height: 27).background(RoundedRectangle(cornerRadius: 7).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.line)).contentShape(Rectangle())
            }.buttonStyle(.plain).popover(isPresented: $paint, arrowEdge: .bottom) { Palette(e: e, none: T("Как в теме")) { c in if let x = c { m.tone = .own(x) } else { m.tone = .theme } } }
            Spacer(minLength: 0)
        }
    }
    private static let modes: [(LinkModel.Mode, String, String, Color)] = [(.web, "Сайт", "globe", Tint.blue), (.slide, "Слайд", "rectangle.stack.fill", Tint.steel), (.file, "Файл", "doc.fill", Tint.orange), (.mail, "Почта", "envelope.fill", Tint.teal)]

    private func tab(_ k: LinkModel.Mode, _ t: String, _ icon: String, _ c: Color) -> some View {
        let on = m.mode == k
        return Button { m.mode = k } label: {
            HStack(spacing: 7) { Sym(icon).foregroundColor(on ? .white : c); Text(T(t)).font(.system(size: 12.5, weight: .medium)).foregroundColor(on ? .white : .primary) }
                .frame(maxWidth: .infinity).frame(height: 34).background(RoundedRectangle(cornerRadius: 8).fill(on ? c : c.opacity(0.12))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func field(_ t: String, _ v: Binding<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(T(t)).font(.system(size: 11.5)).foregroundColor(.secondary); TextField(hint, text: v).textFieldStyle(.roundedBorder).font(.system(size: 13)) }
    }
    @ViewBuilder private var slides: some View {
        let z = m.deck.size
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
            ForEach(LinkTo.steps, id: \.id) { s in
                let on = m.step == s.id
                Button { m.step = s.id; m.slide = nil } label: {
                    HStack(spacing: 6) { Sym(s.icon).font(.system(size: 11)).foregroundColor(on ? .white : Tint.steel); Text(T(s.title)).font(.system(size: 11)).foregroundColor(on ? .white : .primary).lineLimit(1).minimumScaleFactor(0.75) }
                        .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 27).background(RoundedRectangle(cornerRadius: 6).fill(on ? Tint.steel : Tint.steel.opacity(0.12))).contentShape(Rectangle())
                }.buttonStyle(.plain).help(T(s.title))
            }
        }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 10)], spacing: 10) {
                ForEach(Array(m.deck.slides.enumerated()), id: \.element) { x in
                    let on = m.slide == x.element
                    Button { m.slide = x.element; m.step = nil } label: {
                        VStack(spacing: 4) {
                            Group { if let i = Thumbs.image(m.deck, x.element, x.offset + 1) { Image(nsImage: i).resizable().interpolation(.high) } else { Color.white } }
                                .aspectRatio(z.width / max(1, z.height), contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? Theme.accent : Theme.line, lineWidth: on ? 3 : 1))
                            Text(String(x.offset + 1)).font(.system(size: 11, weight: on ? .bold : .regular)).foregroundColor(on ? Theme.accent : .secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(8)
        }.background(RoundedRectangle(cornerRadius: 8).fill(Theme.side))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) { Sym("link").font(.system(size: 19, weight: .semibold)).foregroundColor(Tint.blue); Text(T(m.had ? "Изменить ссылку" : "Вставить ссылку")).font(.system(size: 15, weight: .bold)) }
            HStack(spacing: 8) { ForEach(LinkView.modes, id: \.0) { x in tab(x.0, x.1, x.2, x.3) } }
            if m.withText { field("Текст ссылки", $m.text, m.hint) }
            if m.ctx != nil { tone }
            switch m.mode {
            case .web: field("Адрес сайта", $m.web, "https://"); Spacer(minLength: 0)
            case .mail: field("Адрес почты", $m.mail, "name@example.ru"); field("Тема письма", $m.subject, ""); Spacer(minLength: 0)
            case .file:
                HStack(alignment: .bottom, spacing: 8) { field("Файл", $m.file, ""); Button(T("Выбрать…")) { m.choose() } }
                Label(T("Файл не вкладывается в презентацию: на другом компьютере ссылка его не найдёт."), systemImage: "info.circle").font(.system(size: 11.5)).foregroundColor(.secondary)
                Spacer(minLength: 0)
            case .slide: slides
            }
            HStack {
                if m.had { Button { done(nil) } label: { Label(T("Удалить ссылку"), systemImage: "trash").foregroundColor(Tint.red) } }
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово")) { done(m.result) }.keyboardShortcut(.defaultAction).disabled(m.result == nil)
            }
        }.padding(18).frame(width: 580, height: 500).background(Theme.bar)
    }
}

extension Editor {
    static func dialog(_ w: CGFloat, _ h: CGFloat) -> NSWindow {
        let s = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled], backing: .buffered, defer: false)
        s.isReleasedWhenClosed = false
        return s
    }
    private func linkable(_ ns: [XNode]) -> [XNode] { ns.flatMap { leaves($0) }.filter { ![.video, .sound, .cameo].contains(ObjectKind.of($0)) } }

    /// Ссылка на выделенных словах, а если текст не правится — на самом объекте
    func editLink() {
        guard let p = part, let win = canvas?.window else { return }
        let place = canvas?.linkPlace(), kids = spTree?.kids ?? []
        let objects = linkable(selection.sorted().filter { $0 < kids.count }.map { kids[$0] })
        let fresh = place == nil && objects.isEmpty          // ничего не выбрано: ссылка появится на слайде сама, обычным текстом
        let node = place != nil ? place?.link : objects.first?.elements.first?.at("cNvPr/hlinkClick")
        let m = LinkModel(deck, node.flatMap { LinkTo.read($0, deck, p) }, fresh ? "" : place?.text), w = Editor.dialog(580, 500)
        if fresh || place != nil {
            m.ctx = Ctx(deck, p)
            if place?.link != nil, let s = canvas?.textView?.textStorage, let i = place?.range.location, i < s.length { m.was = s.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor }
            else if let c = Habit.color("last.link") { m.tone = .own(c) } else { m.tone = .theme }          // новая ссылка — цветом прошлой
        }
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: LinkView(m: m, e: self, done: { [weak self] to in
            close()
            if to != nil, m.ctx != nil {
                switch m.tone {
                case .keep: break
                case .theme: Habit.set("last.link", ColorSpec?.none)
                case .own(let c): Habit.set("last.link", c)
                }
            }
            if fresh { if let t = to { self?.addLink(t, m.label, m.tone) } } else { self?.setLink(to, m.label, place?.range, m.tone) }
        }, cancel: { close() }))
        win.beginSheet(w)
    }
    /// Ссылка отдельной строкой: надпись без заливки и рамки
    func addLink(_ to: LinkTo, _ text: String, _ tone: LinkTone) {
        guard let p = part else { return }
        let z = deck.size
        edit("Ссылка") {
            guard let h = to.node(deck, p) else { return }
            let w = min(Double(z.width) * 0.8, Double((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 18)]).width) + 40)
            addShape("text", Frame(x: (Double(z.width) - w) / 2, y: Double(z.height) * 0.45, w: w, h: 29))
            if let i = selection.first, let n = deck.edit(p).at("cSld/spTree")?.kids[i], let b = n.first("txBody") {
                let look = b.first("p")?.first("endParaRPr")?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU")])
                look.name = "a:rPr"
                RunEdit.link(h).apply(look, currentSize: 18)
                if case .own(let c) = tone { RunEdit.linkColor(c).apply(look, currentSize: 18) }
                b.kids.removeAll { $0.local == "p" }
                b.kids.append(XNode("a:p", [], [XNode("a:r", [], [look, XNode("a:t", [], [.textNode(text)])])]))
                if let r = renderer { Editor.fit(r.ctx, n, b) }
            }
            selection = []
        }
    }
    func setLink(_ to: LinkTo?, _ text: String, _ range: NSRange?, _ tone: LinkTone) {
        guard let p = part else { return }
        edit("Ссылка") {
            let n = to?.node(deck, p)
            if let r = range, let c = canvas, c.isEditing { c.applyLink(n, text, r, tone); c.commitText(); selection = [] } else {
                withSelected("Ссылка") { ns in
                    for x in linkable(ns) {
                        guard let c = x.elements.first?.first("cNvPr") else { continue }
                        c.remove("hlinkClick")
                        if let l = n { c.kids.insert(l.copy(), at: 0) }
                    }
                }
            }
            deck.pruneLinks(p)
        }
    }
    /// Щелчок по ссылке из контекстного меню
    func follow(_ h: XNode) {
        guard let p = part, let to = LinkTo.read(h, deck, p) else { NSSound.beep(); return }
        switch to {
        case .slide(let s): if let i = slides.firstIndex(of: s) { go(i) } else { NSSound.beep() }
        case .step(let s):
            let to = ["firstslide": 0, "lastslide": slides.count - 1, "nextslide": index + 1, "previousslide": index - 1]
            if let i = to[s] { go(i) } else { NSSound.beep() }
        default: if !LinkTo.open(to, document?.fileURL) { NSSound.beep() }
        }
    }
}
