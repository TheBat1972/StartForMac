// Свои стили: новый из выделенного, правка в окне, обновление стиля по выделенному, удаление.
import AppKit
import SwiftUI

/// То, что меняется в окне стиля
struct StyleLook: Equatable {
    var name = "", based = "", next = "", font = "", size = 11.0, bold = false, italic = false, under = false, color: ColorSpec?, painted = false
    var align = "left", left = 0.0, first = 0.0, before = 0.0, after = 0.0, line = 1.0
}

extension Book {
    func isOwn(_ id: String) -> Bool { ["1", "true"].contains(styles[id]?["w:customStyle"] ?? "") }
    func styleName(_ id: String) -> String { gallery.first { $0.id == id }?.name ?? Book.title(styles[id]?.first("name")?.val ?? id) }
}

extension Editor {
    private static let tail = ["rPr", "tblPr", "trPr", "tcPr", "tblStylePr"]
    private static let foreign: Set<String> = ["pStyle", "sectPr", "pPrChange", "rPr", "numPr"], strange: Set<String> = ["rStyle", "lang", "noProof", "rPrChange", "ins", "del", "moveFrom", "moveTo"]
    private func inside(_ s: XNode, _ k: String) -> XNode {
        if let n = s.first(k) { return n }
        let n = W(k)
        s.insert(n, before: k == "pPr" ? Editor.tail : Array(Editor.tail.dropFirst()))
        return n
    }
    private func same(_ a: XNode, _ b: XNode) -> Bool { var x = "", y = ""; a.write(&x); b.write(&y); return x == y }
    /// Своё оформление абзаца и букв под курсором, которого нет в стиле
    private func ownLook() -> (para: [XNode], run: [XNode]) {
        let p = (store.at(.dxPara, store.par(sel.location).location) as XBox?)?.node, r = (typing[.dxRun] as? XBox)?.node
        return (para: (p?.elements ?? []).filter { !Editor.foreign.contains($0.local) }.map { $0.copy() }, run: (r?.elements ?? []).filter { !Editor.strange.contains($0.local) }.map { $0.copy() })
    }
    /// Абзацы получают стиль, а то, что перешло в него, из них уходит
    private func hand(_ id: String, _ r: NSRange, _ own: [XNode]) {
        para("Стиль", r) { n, _ in
            n.kids.removeAll { !Editor.foreign.contains($0.local) }
            n.set(id == self.book.normal ? nil : W("pStyle", id), "pStyle", Order.para)
        }
        let l = store.pars(r)
        guard !own.isEmpty, let a = l.first, let b = l.last else { return }
        let all = NSUnionRange(a, b)
        change(all, "Стиль") { s in
            var jobs: [(NSRange, XBox)] = []
            s.enumerateAttribute(.dxRun, in: all) { v, q, _ in
                guard let n = (v as? XBox)?.node.copy() else { return }
                let was = n.kids.count
                n.kids.removeAll { k in own.contains { $0.local == k.local && self.same($0, k) } }
                if n.kids.count != was { jobs.append((q, XBox(n))) }
            }
            for (q, b) in jobs { s.addAttribute(.dxRun, value: b, range: q) }
            self.now.dress(all)
        }
        update()
    }
    private func ask(_ title: String, _ text: String) -> String? {
        let a = NSAlert(), f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        a.messageText = title; a.informativeText = text
        f.placeholderString = T("Название стиля")
        a.accessoryView = f
        a.addButton(withTitle: T("Создать")); a.addButton(withTitle: T("Отмена"))
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
    /// Новый стиль с оформлением выделенного
    func newStyle() {
        guard let name = ask(T("Новый стиль"), T("Запомнится оформление абзаца, где стоит курсор: шрифт, размер, цвет, отступы и интервалы.")) else { return }
        guard !book.list.contains(where: { ($0.first("name")?.val ?? "").lowercased() == name.lowercased() }), !book.gallery.contains(where: { $0.name.lowercased() == name.lowercased() }) else { say(T("Стиль с таким названием уже есть")); return }
        guard let t = book.pack.tree(book.stylePart)?.copy() else { return }
        let look = ownLook(), taken = Set(t.all("style").compactMap { $0["w:styleId"] }), from = book.styleID((store.at(.dxPara, store.par(sel.location).location) as XBox?)?.node)
        var n = 1
        while taken.contains("Own\(n)") { n += 1 }
        let id = "Own\(n)", x = W("style", nil, [("type", "paragraph"), ("customStyle", "1"), ("styleId", id)], [W("name", name), W("basedOn", from), W("qFormat")])
        let p = W("pPr"), r = W("rPr")
        for k in look.para { p.set(k, k.local, Order.para) }
        for k in look.run { r.set(k, k.local, Order.run) }
        if !p.kids.isEmpty { x.kids.append(p) }
        if !r.kids.isEmpty { x.kids.append(r) }
        t.kids.append(x)
        let u = undo, at = sel
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Новый стиль")) }
        swapParts([(part: book.stylePart, tree: t)], "Новый стиль")
        hand(id, at, look.run)
    }
    /// Стиль перенимает оформление абзаца с курсором, и все абзацы этого стиля меняются
    func matchStyle(_ id: String) {
        let look = ownLook()
        guard !look.para.isEmpty || !look.run.isEmpty else { say(T("Абзац с курсором ничем не отличается от своего стиля")); return }
        guard let t = book.pack.tree(book.stylePart)?.copy(), let x = t.all("style").first(where: { $0["w:styleId"] == id }) else { return }
        for k in look.para { inside(x, "pPr").set(k, k.local, Order.para) }
        for k in look.run { inside(x, "rPr").set(k, k.local, Order.run) }
        let u = undo, at = sel
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Обновление стиля")) }
        swapParts([(part: book.stylePart, tree: t)], "Обновление стиля")
        hand(id, at, look.run)
    }
    func dropStyle(_ id: String) {
        guard book.isOwn(id), let t = book.pack.tree(book.stylePart)?.copy() else { NSSound.beep(); return }
        let a = NSAlert(), to = book.styles[id]?.first("basedOn")?.val ?? book.normal
        a.messageText = Tf("Удалить стиль «%@»?", book.styleName(id))
        a.informativeText = Tf("Текст останется. Абзацы с этим стилем получат стиль «%@».", book.styleName(to))
        a.addButton(withTitle: T("Удалить")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        closeHead(); unpick(); goHome()
        let u = undo
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Удаление стиля")) }
        let l = store.pars(NSRange(location: 0, length: store.length)).filter { (store.at(.dxPara, $0.location) as XBox?)?.node.first("pStyle")?.val == id }
        for p in l { para("Стиль", NSRange(location: p.location, length: 0)) { n, _ in n.set(to == self.book.normal ? nil : W("pStyle", to), "pStyle", Order.para) } }
        t.kids.removeAll { $0.local == "style" && $0["w:styleId"] == id }
        for x in t.all("style") { for k in ["basedOn", "next", "link"] { if x.first(k)?.val == id { if k == "link" { x.remove(k) } else { x.first(k)?["w:val"] = to } } } }
        swapParts([(part: book.stylePart, tree: t)], "Удаление стиля")
    }
    func say(_ s: String) { let a = NSAlert(); a.messageText = s; a.runModal() }

    // MARK: Окно

    private func readStyle(_ id: String) -> StyleLook {
        let p = W("pPr", nil, [], [W("pStyle", id)]), l = book.para(p), r = book.base(p), x = book.styles[id]
        var s = StyleLook()
        s.name = book.styleName(id); s.based = x?.first("basedOn")?.val ?? ""; s.next = x?.first("next")?.val ?? id
        s.font = r.font; s.size = r.size; s.bold = r.bold; s.italic = r.italic; s.under = r.under != nil
        s.color = r.color.map { .rgb($0.hex) }
        s.align = ["start": "left", "end": "right"][l.align] ?? l.align
        s.left = l.left; s.first = l.first; s.before = l.before; s.after = l.after; s.line = l.rule == "auto" ? l.line / 240 : 0
        return s
    }
    /// В стиль пишется только то, что изменили: остальное продолжает приходить от основы
    private func writeStyle(_ id: String, _ a: StyleLook, _ b: StyleLook) {
        guard a != b, let t = book.pack.tree(book.stylePart)?.copy(), let x = t.all("style").first(where: { $0["w:styleId"] == id }) else { return }
        let names = ["name", "aliases"], tw = { (v: Double) -> String in String(Int((v * 20).rounded())) }
        if a.name != b.name, book.isOwn(id), !b.name.isEmpty { x.first("name")?["w:val"] = b.name }
        func plain(_ k: String, _ v: String, after: [String]) {
            x.remove(k)
            guard !v.isEmpty else { return }
            let i = x.kids.lastIndex { after.contains($0.local) } ?? -1
            x.kids.insert(W(k, v), at: i + 1)
        }
        if a.based != b.based { plain("basedOn", b.based, after: names) }
        if a.next != b.next { plain("next", b.next, after: names + ["basedOn"]) }
        func run(_ n: XNode) { inside(x, "rPr").set(n, n.local, Order.run) }
        func par(_ k: String, _ v: [(String, String?)]) {
            let p = inside(x, "pPr"), n = p.first(k)?.copy() ?? W(k)
            for (q, w) in v { n["w:" + q] = w }
            p.set(n, k, Order.para)
        }
        if a.font != b.font { run(W("rFonts", nil, [("ascii", b.font), ("hAnsi", b.font), ("cs", b.font)])) }
        if a.size != b.size { let v = String(Int((b.size * 2).rounded())); run(W("sz", v)); run(W("szCs", v)) }
        if a.bold != b.bold { run(b.bold ? W("b") : W("b", "0")); run(b.bold ? W("bCs") : W("bCs", "0")) }
        if a.italic != b.italic { run(b.italic ? W("i") : W("i", "0")); run(b.italic ? W("iCs") : W("iCs", "0")) }
        if a.under != b.under { run(W("u", b.under ? "single" : "none")) }
        if b.painted { run(b.color.map { W("color", nil, colorAttrs($0, "val", "themeColor")) } ?? W("color", "auto")) }
        if a.align != b.align { inside(x, "pPr").set(W("jc", b.align), "jc", Order.para) }
        if a.left != b.left { par("ind", [("left", tw(b.left)), ("start", nil)]) }
        if a.first != b.first { par("ind", b.first < 0 ? [("hanging", tw(-b.first)), ("firstLine", nil)] : [("firstLine", tw(b.first)), ("hanging", nil)]) }
        if a.before != b.before { par("spacing", [("before", tw(b.before)), ("beforeAutospacing", nil)]) }
        if a.after != b.after { par("spacing", [("after", tw(b.after)), ("afterAutospacing", nil)]) }
        if a.line != b.line, b.line > 0 { par("spacing", [("line", String(Int((b.line * 240).rounded()))), ("lineRule", "auto")]) }
        swapParts([(part: book.stylePart, tree: t)], "Правка стиля")
    }
    func editStyle(_ id: String) {
        guard let win = pane?.window ?? scroll?.window, book.styles[id] != nil else { return }
        closeHead(); unpick(); goHome()
        let was = readStyle(id), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 470), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        // Основой не может быть сам стиль и те, что на нём построены
        let bases = book.gallery.filter { g in !book.chain(g.id).contains { $0["w:styleId"] == id } }
        w.contentView = NSHostingView(rootView: StyleSheet(e: self, was: was, own: book.isOwn(id), bases: bases) { [weak self] s in
            win.endSheet(w); DispatchQueue.main.async { w.contentView = nil }
            if let n = s { self?.writeStyle(id, was, n) }
        })
        win.beginSheet(w)
    }
}

private struct StyleSheet: View {
    @ObservedObject var e: Editor
    let own: Bool, bases: [(id: String, name: String)], done: (StyleLook?) -> Void
    @State private var s: StyleLook
    @State private var paint = false
    init(e: Editor, was: StyleLook, own: Bool, bases: [(id: String, name: String)], done: @escaping (StyleLook?) -> Void) { self.e = e; self.own = own; self.bases = bases; self.done = done; _s = State(initialValue: was) }
    private static let fonts = NSFontManager.shared.availableFontFamilies
    private let cm = 2.54 / 72
    private func line<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View { HStack(spacing: 8) { Text(T(t)).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 128, alignment: .trailing); v(); Spacer(minLength: 0) } }
    private func num(_ v: Double, _ digits: Int = 1, _ f: @escaping (Double) -> Void) -> some View { NumberField(value: v, digits: digits, set: f).frame(width: 62, height: 21) }
    private var tone: Color { s.color.map { Color(nsColor: e.book.rgb($0).ns) } ?? .black }
    private var sample: some View {
        let edge: Alignment = s.align == "center" ? .center : (s.align == "right" ? .trailing : .leading), f = Fonts.font(s.font, min(34, max(8, s.size)), bold: s.bold, italic: s.italic)
        return ZStack(alignment: edge) {
            RoundedRectangle(cornerRadius: 8).fill(Color.white)
            Text(T("Так будет выглядеть этот стиль")).font(Font(f as CTFont)).underline(s.under).foregroundColor(tone).lineLimit(1).padding(.horizontal, 14)
        }.frame(height: 66).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
    }
    private var letters: some View {
        Group {
            line("Шрифт") {
                Picker("", selection: $s.font) {
                    if !StyleSheet.fonts.contains(s.font) { Text(s.font).tag(s.font) }
                    ForEach(StyleSheet.fonts, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width: 200)
                num(s.size) { s.size = min(400, max(1, $0)) }
            }
            line("Начертание") {
                Small(icon: "bold", help: T("Полужирный"), on: s.bold, tint: Tint.blue) { s.bold.toggle() }
                Small(icon: "italic", help: T("Курсив"), on: s.italic, tint: Tint.blue) { s.italic.toggle() }
                Small(icon: "underline", help: T("Подчёркнутый"), on: s.under, tint: Tint.blue) { s.under.toggle() }
                Button { paint = true } label: { HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(tone).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line)).frame(width: 26, height: 14); Text(T("Цвет")).font(.system(size: 12)) }.padding(.horizontal, 6).frame(height: 22) }
                    .buttonStyle(RibbonButton(tint: Tint.blue)).popover(isPresented: $paint, arrowEdge: .bottom) { Palette(e: e, none: T("Автоматический")) { s.color = $0; s.painted = true } }
            }
        }
    }
    private var paras: some View {
        Group {
            line("Выравнивание") {
                ForEach([("left", "text.alignleft", "По левому краю"), ("center", "text.aligncenter", "По центру"), ("right", "text.alignright", "По правому краю"), ("both", "text.justify", "По ширине")], id: \.0) { a in Small(icon: a.1, help: T(a.2), on: s.align == a.0, tint: Tint.blue) { s.align = a.0 } }
            }
            line("Отступы, см") {
                Text(T("Слева")).font(.system(size: 11.5)); num(s.left * cm, 2) { s.left = $0 / cm }
                Text(T("Первая строка")).font(.system(size: 11.5)); num(s.first * cm, 2) { s.first = $0 / cm }
            }
            line("Интервалы, пт") {
                Text(T("Перед")).font(.system(size: 11.5)); num(s.before) { s.before = max(0, $0) }
                Text(T("После")).font(.system(size: 11.5)); num(s.after) { s.after = max(0, $0) }
                if s.line > 0 { Text(T("Строк")).font(.system(size: 11.5)); num(s.line, 2) { s.line = min(10, max(0.5, $0)) } }
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) { Sym("textformat").font(.system(size: 16)).foregroundColor(Tint.blue); Text(T("Стиль")).font(.system(size: 15, weight: .bold)); Text(s.name).font(.system(size: 15)).foregroundColor(.secondary).lineLimit(1) }
            sample
            if own { line("Название") { TextField("", text: $s.name).textFieldStyle(.roundedBorder).frame(width: 270) } }
            letters
            paras
            line("Основан на стиле") {
                Picker("", selection: $s.based) {
                    Text(T("Ни на каком")).tag("")
                    if !s.based.isEmpty, !bases.contains(where: { $0.id == s.based }) { Text(e.book.styleName(s.based)).tag(s.based) }
                    ForEach(bases, id: \.id) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(width: 270)
            }
            line("После Enter") {
                Picker("", selection: $s.next) {
                    if !e.book.gallery.contains(where: { $0.id == s.next }) { Text(e.book.styleName(s.next)).tag(s.next) }
                    ForEach(e.book.gallery, id: \.id) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(width: 270)
            }
            Spacer(minLength: 0)
            HStack {
                Text(T("Изменятся все абзацы с этим стилем")).font(.system(size: 11)).foregroundColor(.secondary)
                Spacer()
                Button(T("Отмена")) { done(nil) }.keyboardShortcut(.cancelAction)
                // Число, которое ещё набирают, сначала попадает в поле
                Button(T("Готово")) { NSApp.keyWindow?.makeFirstResponder(nil); DispatchQueue.main.async { done(s) } }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 520, height: 470)
    }
}
