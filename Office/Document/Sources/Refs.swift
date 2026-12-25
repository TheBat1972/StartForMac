// Ссылки внутри документа: оглавление, сноски, подписи с номерами, закладки и ссылки на место.
import AppKit
import SwiftUI

struct Place2: Identifiable { let kind: String, title: String, range: NSRange, level: Int, name: String?; var id: String { "\(kind)\(range.location)" } }

extension InBox { var target: String { let l = code.split(separator: " ").map { String($0) }; return l.count > 1 ? l[1].replacingOccurrences(of: "\"", with: "") : "" } }

extension Editor {
    private var all: NSRange { NSRange(location: 0, length: store.length) }

    // MARK: Закладки

    /// Имя закладки и место, которое она охватывает
    func bookmarks() -> [String: NSRange] {
        var from: [String: (String, Int)] = [:], out: [String: NSRange] = [:]
        let s = scene.store
        s.enumerateAttribute(.dxMarks, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            for n in (v as? Marks)?.nodes ?? [] {
                guard let i = n["w:id"] else { continue }
                if n.local == "bookmarkStart", let k = n["w:name"] { from[i] = (k, r.location); out[k] = NSRange(location: r.location, length: 0) }
                else if n.local == "bookmarkEnd", let f = from[i] { out[f.0] = NSRange(location: f.1, length: max(0, r.location - f.1)) }
            }
        }
        return out
    }
    private func freeID() -> Int {
        var m = 0
        store.enumerateAttribute(.dxMarks, in: all) { v, _, _ in for n in (v as? Marks)?.nodes ?? [] where n.local.hasPrefix("bookmark") { m = max(m, Int(n["w:id"] ?? "") ?? 0) } }
        return m + 1
    }
    private func mark(_ i: Int, _ n: XNode, first: Bool) {
        let r = NSRange(location: i, length: 1)
        change(r, "Закладка") { s in
            let l = (s.at(.dxMarks, i) as Marks?)?.nodes ?? []
            s.addAttribute(.dxMarks, value: Marks(first ? [n] + l : l + [n]), range: r)
        }
    }
    func setBookmark(_ name: String, _ r: NSRange) {
        let id = String(freeID())
        mark(r.location, W("bookmarkStart", nil, [("id", id), ("name", name)]), first: false)
        mark(min(NSMaxRange(r), store.length - 1), W("bookmarkEnd", nil, [("id", id)]), first: true)
    }
    /// Скрытая закладка на месте: прежняя, если уже есть
    private func anchor(_ r: NSRange, _ prefix: String) -> String {
        if let k = bookmarks().first(where: { $0.key.hasPrefix(prefix) && $0.value.location == r.location })?.key { return k }
        let n = prefix + String(Int.random(in: 100_000_000...999_999_999))
        setBookmark(n, r)
        return n
    }
    func addBookmark(_ s: String) {
        closeHead(); goHome()
        // В имени закладки Word допускает только буквы, цифры и подчёркивание
        var n = String(s.trimmingCharacters(in: .whitespaces).map { $0.isLetter || $0.isNumber ? $0 : "_" }.prefix(40))
        if n.isEmpty { return }
        if n.first?.isNumber == true { n = "_" + n }
        let u = undo
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Закладка")) }
        dropBookmark(n)
        setBookmark(n, sel)
        restyled()
    }
    func dropBookmark(_ n: String) {
        var ids = Set<String>(), l: [(NSRange, [XNode])] = []
        store.enumerateAttribute(.dxMarks, in: all) { v, _, _ in for x in (v as? Marks)?.nodes ?? [] where x.local == "bookmarkStart" && x["w:name"] == n { if let i = x["w:id"] { ids.insert(i) } } }
        guard !ids.isEmpty else { return }
        func hit(_ x: XNode) -> Bool { x.local.hasPrefix("bookmark") && ids.contains(x["w:id"] ?? "") }
        store.enumerateAttribute(.dxMarks, in: all) { v, r, _ in if let m = v as? Marks, m.nodes.contains(where: hit) { l.append((r, m.nodes.filter { !hit($0) })) } }
        for (r, x) in l { change(r, "Закладка") { s in if x.isEmpty { s.removeAttribute(.dxMarks, range: r) } else { s.addAttribute(.dxMarks, value: Marks(x), range: r) } } }
        restyled()
    }
    func jump(to name: String) { if let r = bookmarks()[name] { jump(r) } else { NSSound.beep() } }

    // MARK: Что есть в документе

    func headings(_ deep: Int = 9) -> [Place2] {
        let s = scene.store, t = s.string as NSString
        var out: [Place2] = []
        for p in s.pars(NSRange(location: 0, length: s.length)) where p.length > 1 {
            let l = scene.look(p.location)
            guard let k = l.outline, k < deep, tocBox(p.location) == nil else { continue }
            let w = t.substring(with: p).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{2028}", with: " ").replacingOccurrences(of: "\u{0C}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.isEmpty else { continue }
            let m: Mark? = s.at(.dxMark, p.location)
            out.append(Place2(kind: "head", title: (m.map { $0.text + " " } ?? "") + w, range: NSRange(location: p.location, length: p.length - 1), level: k, name: nil))
        }
        return out
    }
    /// Подписи с номерами: место — слово и номер, «Рисунок 3»
    func captions() -> [Place2] {
        let s = scene.store, t = s.string as NSString
        return fields(s).filter { $0.box.command == "SEQ" }.map { f in
            let p = s.par(f.range.location)
            return Place2(kind: "cap", title: t.substring(with: p).trimmingCharacters(in: .whitespacesAndNewlines), range: NSRange(location: p.location, length: NSMaxRange(f.range) - p.location), level: 0, name: nil)
        }
    }

    // MARK: Поля

    func fields(_ s: NSAttributedString) -> [(box: InBox, range: NSRange)] {
        var out: [(box: InBox, range: NSRange)] = []
        s.enumerateAttribute(.dxIn, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            guard let b = (v as? InPath)?.list.last(where: { $0.field }) else { return }
            if let l = out.last, l.box === b, NSMaxRange(l.range) == r.location { out[out.count - 1].range.length += r.length } else { out.append((box: b, range: r)) }
        }
        return out
    }
    private func tocBox(_ i: Int) -> InBox? { (scene.store.at(.dxIn, i) as InPath?)?.list.first { $0.command == "TOC" } }
    func put(_ text: String, in r: NSRange) {
        guard (store.string as NSString).substring(with: r) != text else { return }
        var a = store.attributes(at: r.location, effectiveRange: nil)
        for k in [NSAttributedString.Key.attachment, .dxObj, .dxMarks, .dxSrc] { a[k] = nil }
        replace(r, NSAttributedString(string: text, attributes: a), "Обновление ссылок")
    }
    /// Номер листа, на котором стоит этот знак
    private func pageNumber(_ i: Int) -> String {
        pages.sync()
        return pages.sheets.last { $0.char <= i }.map { String(pages.number($0)) } ?? "1"
    }
    /// Всё, что считается по документу: номера подписей, ссылки, оглавление и страницы
    func updateRefs() {
        closeHead(); unpick(); goHome()
        let u = undo, at = sel.location, was = tracking
        u?.beginUndoGrouping()
        tracking = false
        defer { tracking = was; u?.endUndoGrouping(); u?.setActionName(T("Обновление ссылок")); pane?.setSelectedRange(NSRange(location: min(at, max(0, store.length - 1)), length: 0)) }
        if hasMath { reckonAll() }
        renumber()
        let marks = bookmarks(), t = store.string as NSString
        for f in fields(store).reversed() where f.box.command == "REF" { if let r = marks[f.box.target], r.length > 0, NSMaxRange(r) <= t.length { put(t.substring(with: r).replacingOccurrences(of: "\n", with: " "), in: f.range) } }
        rebuildToc()
        // Номера страниц — после раскладки: само оглавление могло занять лист
        for _ in 0..<2 {
            pages.flowAll()
            let m = bookmarks()
            for f in fields(store).reversed() where f.box.command == "PAGEREF" { if let r = m[f.box.target] { put(pageNumber(r.location), in: f.range) } }
        }
        restyled()
    }
    private func renumber() {
        var n: [String: Int] = [:], jobs: [(NSRange, String)] = []
        for f in fields(store) where f.box.command == "SEQ" { n[f.box.target, default: 0] += 1; jobs.append((f.range, String(n[f.box.target] ?? 1))) }
        for (r, s) in jobs.reversed() { put(s, in: r) }
    }

    // MARK: Оглавление

    var hasToc: Bool { var y = false; scene.store.enumerateAttribute(.dxIn, in: NSRange(location: 0, length: scene.store.length)) { v, _, stop in if (v as? InPath)?.list.contains(where: { $0.command == "TOC" }) == true { y = true; stop.pointee = true } }; return y }
    /// Стили строк оглавления: те, что в документе, или новые
    private func tocStyles() {
        let part = book.stylePart
        guard let t = book.pack.tree(part)?.copy() else { return }
        var any = false
        func need(_ name: String, _ id: String, _ p: [XNode], _ r: [XNode]) {
            guard book.named(name) == nil else { return }
            let taken = Set(t.all("style").compactMap { $0["w:styleId"] })
            t.kids.append(W("style", nil, [("type", "paragraph"), ("styleId", taken.contains(id) ? id + "Doc" : id)], [W("name", name), W("basedOn", book.normal), W("next", book.normal), W("uiPriority", "39"), W("unhideWhenUsed"), W("pPr", nil, [], p)] + (r.isEmpty ? [] : [W("rPr", nil, [], r)])))
            any = true
        }
        for i in 1...3 { need("toc \(i)", "TOC\(i)", [W("spacing", nil, [("before", i == 1 ? "80" : "0"), ("after", "40"), ("line", "240"), ("lineRule", "auto")]), W("ind", nil, [("left", String((i - 1) * 240)), ("firstLine", "0")]), W("jc", "left")], []) }
        need("caption", "Caption", [W("keepNext"), W("spacing", nil, [("before", "60"), ("after", "160"), ("line", "240"), ("lineRule", "auto")]), W("ind", nil, [("firstLine", "0")])], [W("i"), W("iCs"), W("sz", "20"), W("szCs", "20")])
        if any { swapParts([(part: part, tree: t)], "Стили") }
    }
    private func tocLines(_ code: String, _ path: BPath) -> NSMutableAttributedString {
        var deep = 3
        if let r = code.range(of: "\\\\o \"\\d-(\\d)\"", options: .regularExpression), let k = Int(String(code[r].dropLast().suffix(1))) { deep = k }
        let list = headings(deep), toc = Editor.field(code, nil), out = NSMutableAttributedString(), wide = String(Int((Geo(lastSection).width * 20).rounded()))
        let names = list.map { anchor($0.range, "_Toc") }
        for (i, h) in list.enumerated() {
            let id = book.named("toc \(h.level + 1)")?["w:styleId"] ?? book.normal
            let para = XBox(W("pPr", nil, [], [W("pStyle", id), W("tabs", nil, [], [W("tab", "right", [("leader", "dot"), ("pos", wide)])])]))
            let link = InBox(W("hyperlink", nil, [("anchor", names[i]), ("history", "1")])), page = Editor.field("PAGEREF \(names[i]) \\h", nil)
            func add(_ s: String, _ l: [InBox]) {
                var a: [NSAttributedString.Key: Any] = [.dxRun: XBox.run, .dxPara: para, .dxPath: path]
                if !l.isEmpty { a[.dxIn] = InPath(l) }
                out.append(NSAttributedString(string: s, attributes: a))
            }
            add(h.title + "\t", [toc, link]); add(pageNumber(h.range.location), [toc, link, page]); add("\n", i < list.count - 1 ? [toc] : [])
        }
        return out
    }
    func insertToc() {
        closeHead(); unpick(); goHome()
        if hasToc { updateRefs(); return }
        guard !headings(3).isEmpty else {
            let a = NSAlert()
            a.messageText = T("В документе ещё нет заголовков")
            a.informativeText = T("Оглавление собирается из абзацев со стилем «Заголовок». Их можно расставить в «Конструкторе», в том числе кнопкой «Найти заголовки».")
            a.addButton(withTitle: T("Открыть «Конструктор»")); a.addButton(withTitle: T("Отмена"))
            if a.runModal() == .alertFirstButtonReturn { tab = "design" }
            return
        }
        let at = store.par(sel.location).location
        guard store.path(at).list.isEmpty else { NSSound.beep(); return }
        let u = undo, was = tracking
        tracking = false
        u?.beginUndoGrouping()
        tocStyles()
        let shell = W("sdt", nil, [], [W("sdtPr", nil, [], [W("docPartObj", nil, [], [W("docPartGallery", "Table of Contents"), W("docPartUnique")])]), W("sdtContent")]), path = BPath([SBox(shell)])
        let body = tocLines("TOC \\o \"1-3\" \\h \\z \\u", path)
        let head = XBox(W("rPr", nil, [], [W("b"), W("bCs"), W("sz", "32"), W("szCs", "32")]))
        body.insert(NSAttributedString(string: T("Оглавление") + "\n", attributes: [.dxRun: head, .dxPara: XBox(W("pPr", nil, [], [W("keepNext"), W("spacing", nil, [("after", "160")]), W("ind", nil, [("firstLine", "0")])])), .dxPath: path]), at: 0)
        replace(NSRange(location: at, length: 0), body, "Оглавление")
        tracking = was
        updateRefs()
        u?.endUndoGrouping(); u?.setActionName(T("Оглавление"))
        jump(NSRange(location: at, length: 0))
    }
    private func rebuildToc() {
        var r: NSRange?, box: InBox?
        store.enumerateAttribute(.dxIn, in: all) { v, q, _ in if let b = (v as? InPath)?.list.first(where: { $0.command == "TOC" }), box == nil || box === b { box = b; r = r.map { NSUnionRange($0, q) } ?? q } }
        guard let b = box, let q = r else { return }
        let l = store.pars(q), from = l[0].location, to = NSMaxRange(l[l.count - 1])
        tocStyles()
        let new = tocLines(b.code.trimmingCharacters(in: .whitespaces), store.path(from))
        if new.length == 0 || to >= store.length { return }
        replace(NSRange(location: from, length: to - from), new, "Оглавление")
    }

    // MARK: Подписи

    func addCaption(_ word: String) {
        let table = cell?.table, spot = picked.flatMap { k in pages.spots.first { $0.box.uid == k } }
        closeHead(); goHome()
        let u = undo, was = tracking
        u?.beginUndoGrouping()
        tracking = false
        defer { tracking = was; u?.endUndoGrouping(); u?.setActionName(T("Подпись")) }
        tocStyles()
        let id = book.named("caption")?["w:styleId"] ?? book.normal, para = XBox(W("pPr", nil, [], [W("pStyle", id)]))
        func line(_ last: Bool) -> NSMutableAttributedString {
            let a: [NSAttributedString.Key: Any] = [.dxRun: XBox.run, .dxPara: para, .dxPath: BPath.none], m = NSMutableAttributedString(string: T(word) + " ", attributes: a)
            var f = a; f[.dxIn] = InPath([Editor.field("SEQ \(T(word)) \\* ARABIC", nil)])
            m.append(NSAttributedString(string: "0", attributes: f)); m.append(NSAttributedString(string: " — " + (last ? "\n" : ""), attributes: a))
            return m
        }
        var at: Int, caret: Int
        if let t = table, let r = range(of: t) {
            // У таблицы подпись стоит сверху
            at = r.location
            guard replace(NSRange(location: at, length: 0), line(true), "Подпись") else { return }
            caret = NSMaxRange(store.par(at)) - 1
        } else {
            let p = store.par(spot?.par ?? sel.location)
            at = NSMaxRange(p)
            if at >= store.length {
                // Последний абзац документа: подпись становится новым последним
                pane?.setSelectedRange(NSRange(location: at - 1, length: 0))
                put(piece("\n"), "Подпись")
                at = store.length - 1
                guard replace(NSRange(location: at, length: 0), line(false), "Подпись") else { return }
                self.para("Подпись", NSRange(location: at, length: 0)) { n, _ in n.kids = para.node.copy().kids }
            } else { guard replace(NSRange(location: at, length: 0), line(true), "Подпись") else { return } }
            caret = NSMaxRange(store.par(at)) - 1
        }
        picked = nil
        let len = store.length
        renumber()
        caret += store.length - len
        pane?.setSelectedRange(NSRange(location: max(0, min(caret, store.length - 1)), length: 0))
        if let p = pane { p.scrollRangeToVisible(p.selectedRange()); p.window?.makeFirstResponder(p) }
        restyled()
    }

    // MARK: Ссылка на место

    /// page — номер страницы вместо слов
    func refer(_ x: Place2, page: Bool) {
        closeHead(); goHome()
        let u = undo, at = sel
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Ссылка")) }
        let name = x.name ?? anchor(x.range, "_Ref")
        pane?.setSelectedRange(at)
        let t = (store.string as NSString).substring(with: x.range).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\n", with: " ")
        put(piece(page ? pageNumber(x.range.location) : (t.isEmpty ? name : t), [.dxIn: InPath([Editor.field("\(page ? "PAGEREF" : "REF") \(name) \\h", (typing[.dxRun] as? XBox)?.node)])]), "Ссылка")
    }

    // MARK: Сноски

    /// Номер каждой сноски по порядку в тексте. Знаки в тексте получают его же
    func numberFeet() -> [String: Int] {
        let s = scene.store
        var ids: [String: Int] = [:], jobs: [(NSRange, Int)] = []
        s.enumerateAttribute(.dxObj, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            guard let i = (v as? OBox)?.node.first("footnoteReference")?["w:id"] else { return }
            let n = ids[i] ?? ids.count + 1
            ids[i] = n
            if (s.at(.attachment, r.location) as NSTextAttachment?)?.fileType != "foot.\(n)" { jobs.append((r, n)) }
        }
        if !jobs.isEmpty {
            Story.quiet += 1; defer { Story.quiet -= 1 }
            s.beginEditing()
            for (r, n) in jobs { let a = Art.words(String(n), raised: true); a.fileType = "foot.\(n)"; s.addAttribute(.attachment, value: a, range: r) }
            s.endEditing()
        }
        return ids
    }
    private var feetPart: String? { book.pack.related(book.pack.main, "footnotes") }
    func footText(_ id: String) -> String {
        guard let p = feetPart, let x = book.pack.tree(p)?.all("footnote").first(where: { $0["w:id"] == id }) else { return "" }
        return x.all("p").map { $0.all("r").map { r in r.kids.map { $0.local == "t" ? $0.innerText : ($0.local == "tab" ? "\t" : "") }.joined() }.joined() }.joined(separator: "\n").trimmingCharacters(in: .whitespaces)
    }
    private func footBody(_ text: String, _ rPr: XNode?) -> [XNode] {
        let small = rPr ?? W("rPr", nil, [], [W("sz", "20"), W("szCs", "20")])
        return text.components(separatedBy: "\n").enumerated().map { (i, l) -> XNode in
            var k: [XNode] = [W("pPr", nil, [], [W("spacing", nil, [("before", "0"), ("after", "0"), ("line", "240"), ("lineRule", "auto")]), W("ind", nil, [("firstLine", "0")])])]
            if i == 0 { k.append(W("r", nil, [], [W("rPr", nil, [], [W("vertAlign", "superscript")]), W("footnoteRef")])) }
            return W("p", nil, [], k + Writer.runs((i == 0 ? " " : "") + l, small))
        }
    }
    private func newFoot(_ text: String) {
        closeHead(); goHome()
        let main = book.pack.main
        if feetPart == nil {
            func line(_ id: String, _ kind: String) -> XNode { W("footnote", nil, [("type", kind), ("id", id)], [W("p", nil, [], [W("pPr", nil, [], [W("spacing", nil, [("after", "0"), ("line", "240"), ("lineRule", "auto")])]), W("r", nil, [], [W(kind)])])]) }
            book.pack.put("word/footnotes.xml", Root.w("footnotes", [line("-1", "separator"), line("0", "continuationSeparator")]), type: Pack.ct + "footnotes+xml")
            book.pack.addRel(main, kind: "footnotes", target: "word/footnotes.xml")
            if let p = book.pack.related(main, "settings"), let s = book.pack.tree(p)?.copy(), s.first("footnotePr") == nil {
                s.insert(W("footnotePr", nil, [], [W("footnote", nil, [("id", "-1")]), W("footnote", nil, [("id", "0")])]), before: ["endnotePr", "compat", "docVars", "rsids", "mathPr", "attachedSchema", "themeFontLang", "clrSchemeMapping", "doNotIncludeSubdocsInStats", "captions", "readModeInkLockDown", "smartTagType", "schemaLibrary", "shapeDefaults", "doNotEmbedSmartTags", "decimalSymbol", "listSeparator", "docId", "defaultImageDpi", "chartTrackingRefBased"])
                book.pack.put(p, s)
            }
        }
        guard let p = feetPart, let t = book.pack.tree(p)?.copy() else { return }
        let id = String(max(0, t.all("footnote").compactMap { Int($0["w:id"] ?? "") }.max() ?? 0) + 1), u = undo
        t.kids.append(W("footnote", nil, [("id", id)], footBody(text, nil)))
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Сноска")) }
        swapQuiet([(part: p, tree: t)], "Сноска")
        pane?.setSelectedRange(NSRange(location: NSMaxRange(sel), length: 0))
        put(piece("\u{FFFC}", [.dxObj: OBox(W("r", nil, [], [W("rPr", nil, [], [W("vertAlign", "superscript")]), W("footnoteReference", nil, [("id", id)])])), .attachment: Art.words("1", raised: true)]), "Сноска")
        pages.flowAll()
    }
    var footHere: String? { for i in [sel.location, sel.location - 1] { if let x = (scene.store.at(.dxObj, i) as OBox?)?.node.first("footnoteReference")?["w:id"], home { return x } }; return nil }
    /// nil — новая сноска
    func editFoot(_ id: String?) {
        guard let win = pane?.window ?? scroll?.window else { return }
        if id == nil, !home || head != nil { closeHead(); goHome() }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 220), styleMask: [.titled], backing: .buffered, defer: false), was = id.map { footText($0) } ?? ""
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: FootView(fresh: id == nil, text: was) { [weak self] s in
            win.endSheet(w); DispatchQueue.main.async { w.contentView = nil }
            guard let e = self, let new = s?.trimmingCharacters(in: .whitespacesAndNewlines), !new.isEmpty, new != was else { return }
            guard let i = id else { e.newFoot(new); return }
            guard let p = e.feetPart, let t = e.book.pack.tree(p)?.copy(), let x = t.all("footnote").first(where: { $0["w:id"] == i }) else { return }
            let look = x.all("p").first?.all("r").first { $0.first("t") != nil }?.first("rPr")?.copy()
            x.kids = e.footBody(new, look)
            e.swapQuiet([(part: p, tree: t)], "Сноска")
        })
        win.beginSheet(w)
    }
}

struct FootView: View {
    let fresh: Bool
    @State var text: String
    let done: (String?) -> Void
    @FocusState private var on: Bool
    init(fresh: Bool, text: String, done: @escaping (String?) -> Void) { self.fresh = fresh; _text = State(initialValue: text); self.done = done }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) { Sym("text.append").font(.system(size: 16)).foregroundColor(Tint.blue); Text(T(fresh ? "Новая сноска" : "Сноска")).font(.system(size: 15, weight: .bold)) }
            TextEditor(text: $text).font(.system(size: 13)).padding(5).background(RoundedRectangle(cornerRadius: 7).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.line)).focused($on)
            HStack { Text(T("Встанет внизу того же листа")).font(.system(size: 11)).foregroundColor(.secondary); Spacer(); Button(T("Отмена")) { done(nil) }.keyboardShortcut(.cancelAction); Button(T("Готово")) { done(text) }.keyboardShortcut(.return, modifiers: .command).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(16).frame(width: 460, height: 220).onAppear { on = true }
    }
}

struct RefsTab: View {
    @ObservedObject var e: Editor
    @State private var refer = false
    @State private var marks = false
    init(e: Editor) { self.e = e }
    var body: some View {
        Group2(title: T("Оглавление")) {
            Big(icon: "list.bullet.indent", title: T("Оглавление"), tint: Tint.blue) { e.insertToc() }
            Big(icon: "arrow.clockwise", title: T("Обновить всё"), tint: Tint.green) { e.updateRefs() }.help(T("Оглавление, номера страниц, подписи и ссылки"))
        }
        Group2(title: T("Сноски")) {
            Big(icon: "text.append", title: T("Сноска"), tint: Tint.violet) { e.editFoot(nil) }
            Small(icon: "pencil", help: T("Изменить сноску, у номера которой стоит курсор. Можно и дважды щёлкнуть по ней внизу листа"), text: T("Изменить"), tint: Tint.violet) { if let i = e.footHere { e.editFoot(i) } else { NSSound.beep() } }
        }
        Group2(title: T("Подписи")) {
            Big(icon: "photo.on.rectangle", title: T("Рисунок"), tint: Tint.orange) { e.addCaption("Рисунок") }
            Big(icon: "tablecells", title: T("Таблица"), tint: Tint.teal) { e.addCaption("Таблица") }
            Big(icon: "function", title: T("Формула"), tint: Tint.blue) { e.addCaption("Формула") }
        }
        Group2(title: T("Внутри документа")) {
            Big(icon: "arrow.turn.down.right", title: T("Ссылка на место"), tint: Tint.green) { refer = true }.popover(isPresented: $refer, arrowEdge: .bottom) { ReferPanel(e: e) { refer = false } }
            Big(icon: "bookmark.fill", title: T("Закладки"), tint: Tint.red) { marks = true }.popover(isPresented: $marks, arrowEdge: .bottom) { MarkPanel(e: e) }
        }
    }
}

private struct ReferPanel: View {
    @ObservedObject var e: Editor
    let close: () -> Void
    @State private var page = false
    init(e: Editor, close: @escaping () -> Void) { self.e = e; self.close = close }
    private func group(_ t: String, _ icon: String, _ c: Color, _ l: [Place2]) -> some View {
        Group {
            if !l.isEmpty {
                DropTitle(T(t))
                ForEach(l) { x in
                    Button { close(); e.refer(x, page: page) } label: { HStack(spacing: 8) { Sym(icon).foregroundColor(c).frame(width: 16); Text(x.title).font(.system(size: 12)).lineLimit(1); Spacer(minLength: 0) }.padding(.leading, CGFloat(x.level) * 12).padding(.horizontal, 7).frame(width: 330, height: 25) }.buttonStyle(RibbonButton(tint: c))
                }
            }
        }
    }
    var body: some View {
        let h = e.headings(), c = e.captions(), b = e.bookmarks().filter { !$0.key.hasPrefix("_") }.sorted { $0.value.location < $1.value.location }.map { Place2(kind: "mark", title: $0.key, range: $0.value, level: 0, name: $0.key) }
        VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: $page) { Text(T("Вставить название")).tag(false); Text(T("Номер страницы")).tag(true) }.pickerStyle(.segmented).labelsHidden()
            if h.isEmpty && c.isEmpty && b.isEmpty { Text(T("Пока не на что ссылаться: нужны заголовки, подписи или закладки")).font(.system(size: 12)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true).padding(8) } else {
                ScrollView { VStack(alignment: .leading, spacing: 1) { group("Заголовки", "text.alignleft", Tint.blue, h); group("Подписи", "photo.on.rectangle", Tint.orange, c); group("Закладки", "bookmark", Tint.red, b) } }.frame(maxHeight: 360)
            }
        }.padding(10).frame(width: 350)
    }
}

private struct MarkPanel: View {
    @ObservedObject var e: Editor
    @State private var name = ""
    init(e: Editor) { self.e = e }
    private func add() { e.addBookmark(name); name = "" }
    var body: some View {
        let l = e.bookmarks().filter { !$0.key.hasPrefix("_") }.sorted { $0.value.location < $1.value.location }
        VStack(alignment: .leading, spacing: 7) {
            Text(T("Закладка на выделенном месте")).font(.system(size: 11, weight: .semibold))
            HStack { TextField(T("Имя закладки"), text: $name).textFieldStyle(.roundedBorder).onSubmit(add); Button(T("Добавить"), action: add).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
            if !l.isEmpty { Rectangle().fill(Theme.line).frame(height: 1) }
            ForEach(l, id: \.key) { x in
                HStack(spacing: 4) {
                    Button { e.jump(to: x.key) } label: { HStack { Sym("bookmark").foregroundColor(Tint.red); Text(x.key).font(.system(size: 12)).lineLimit(1); Spacer() }.padding(.horizontal, 6).frame(height: 25) }.buttonStyle(RibbonButton(tint: Tint.red))
                    Button { e.dropBookmark(x.key) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary).frame(width: 22, height: 25) }.buttonStyle(RibbonButton(tint: Tint.gray)).help(T("Удалить закладку, текст останется"))
                }
            }
        }.padding(12).frame(width: 300)
    }
}
