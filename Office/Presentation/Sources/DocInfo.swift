// Сведения о файле: название, автор, организация и прочее, что видно в свойствах документа в PowerPoint, Finder и Проводнике.
// Лежат в docProps/core.xml и docProps/app.xml.
import AppKit
import SwiftUI

struct DocInfo: Equatable {
    var title = "", subject = "", keywords = "", category = "", comment = ""
    var author = "", company = "", manager = "", editor = ""        // сами не меняются, только руками в этом окне
    var clean = false                 // не оставлять в файле, чей он и кто его менял
    // Только для показа
    var created: Date?, modified: Date?

    /// Чьим именем подписываются новые презентации
    static var owner: String { let s = Habit.text("doc.author") ?? ""; return s.isEmpty ? NSFullUserName() : s }
}

extension Deck {
    private static let coreKind = "core-properties", appKind = "extended-properties"
    private static let coreType = "application/vnd.openxmlformats-package.core-properties+xml", appType = "application/vnd.openxmlformats-officedocument.extended-properties+xml"

    private func corePart() -> String {
        if let p = related("", Deck.coreKind), exists(p) { return p }
        let p = "docProps/core.xml"
        if !exists(p) { putXML(p, XNode("cp:coreProperties", [(k: "xmlns:cp", v: "http://schemas.openxmlformats.org/package/2006/metadata/core-properties")]), contentType: Deck.coreType) }
        addRel("", kind: Deck.coreKind, target: p, fullType: "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties")
        return p
    }
    private func appPart() -> String {
        if let p = related("", Deck.appKind), exists(p) { return p }
        let p = "docProps/app.xml"
        if !exists(p) { putXML(p, XNode("Properties", [(k: "xmlns", v: "http://schemas.openxmlformats.org/officeDocument/2006/extended-properties")]), contentType: Deck.appType) }
        addRel("", kind: Deck.appKind, target: p)
        return p
    }

    var info: DocInfo {
        let c = related("", Deck.coreKind).flatMap { tree($0) }, a = related("", Deck.appKind).flatMap { tree($0) }
        func s(_ n: XNode?, _ k: String) -> String { (n?.first(k)?.innerText ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var i = DocInfo()
        i.title = s(c, "title"); i.subject = s(c, "subject"); i.keywords = s(c, "keywords"); i.category = s(c, "category"); i.comment = s(c, "description")
        i.author = s(c, "creator"); i.editor = s(c, "lastModifiedBy")
        i.company = s(a, "Company"); i.manager = s(a, "Manager")
        i.clean = pres.flag("removePersonalInfoOnSave") == true
        let f = ISO8601DateFormatter()
        i.created = f.date(from: s(c, "created")); i.modified = f.date(from: s(c, "modified"))
        return i
    }

    /// Пустое значение убирает запись совсем
    private func write(_ part: String, _ name: String, _ v: String, _ attrs: [(k: String, v: String)] = []) {
        let local = name.components(separatedBy: ":").last ?? name
        guard (tree(part)?.first(local)?.innerText ?? "") != v else { return }
        let t = edit(part)
        if v.isEmpty { t.remove(local); return }
        if let n = t.first(local) { n.kids = [.textNode(v)]; return }
        var q = name
        if name.contains(":") {
            let ns = ["cp": "http://schemas.openxmlformats.org/package/2006/metadata/core-properties", "dc": "http://purl.org/dc/elements/1.1/",
                      "dcterms": "http://purl.org/dc/terms/", "xsi": "http://www.w3.org/2001/XMLSchema-instance"]
            for p in [name.components(separatedBy: ":")[0]] + (attrs.isEmpty ? [] : ["xsi"]) where t["xmlns:" + p] == nil { t["xmlns:" + p] = ns[p] }
        } else if let i = t.name.firstIndex(of: ":") { q = String(t.name[...i]) + name }      // у корня может быть своя приставка
        t.kids.append(XNode(q, attrs, [.textNode(v)]))
    }

    func setInfo(_ i: DocInfo) {
        let c = corePart(), a = appPart()
        write(c, "dc:title", i.title); write(c, "dc:subject", i.subject); write(c, "cp:keywords", i.keywords)
        write(c, "cp:category", i.category); write(c, "dc:description", i.comment)
        write(c, "dc:creator", i.clean ? "" : i.author)
        write(a, "Company", i.clean ? "" : i.company); write(a, "Manager", i.clean ? "" : i.manager)
        write(c, "cp:lastModifiedBy", i.clean ? "" : i.editor)
        if (pres.flag("removePersonalInfoOnSave") == true) != i.clean { edit(presPart)["removePersonalInfoOnSave"] = i.clean ? "1" : nil }
    }
}

final class InfoModel: ObservableObject {
    @Published var s: DocInfo
    @Published var keep = false       // так же подписывать новые презентации
    let slides: Int, file: URL?
    init(_ d: Deck, _ u: URL?) { s = d.info; slides = d.slides.count; file = u }
    var weight: String {
        guard let u = file, let n = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
}

struct InfoView: View {
    @ObservedObject var m: InfoModel
    let done: () -> Void, cancel: () -> Void
    init(m: InfoModel, done: @escaping () -> Void, cancel: @escaping () -> Void) { self.m = m; self.done = done; self.cancel = cancel }

    private func field(_ icon: String, _ name: String, _ v: Binding<String>, _ c: Color) -> some View {
        HStack(spacing: 8) {
            Sym(icon).font(.system(size: 13)).foregroundColor(c).frame(width: 20)
            Text(T(name)).font(.system(size: 12)).frame(width: 104, alignment: .leading)
            TextField("", text: v).textFieldStyle(.roundedBorder).font(.system(size: 12))
        }
    }
    private func card<C: View>(_ title: String, _ c: Color, @ViewBuilder _ inside: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(T(title)).font(.system(size: 11, weight: .semibold)).foregroundColor(c)
            inside()
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(c.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(c.opacity(0.22), lineWidth: 0.75))
    }
    private func fact(_ icon: String, _ name: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) { Sym(icon).font(.system(size: 10)); Text(T(name)).font(.system(size: 10.5)) }.foregroundColor(.secondary)
            Text(v.isEmpty ? "—" : v).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.tail).help(v)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func when(_ d: Date?) -> String { d.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) } ?? "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Sym("doc.text.fill").font(.system(size: 20)).foregroundColor(Tint.steel)
                VStack(alignment: .leading, spacing: 1) {
                    Text(T("Сведения о файле")).font(.system(size: 15, weight: .bold))
                    Text(T("Видны в свойствах файла в PowerPoint, на слайдах не появляются")).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            card("Владелец", Tint.violet) {
                Group {
                    field("person.fill", "Автор", $m.s.author, Tint.violet)
                    field("building.2.fill", "Организация", $m.s.company, Tint.violet)
                    field("person.2.fill", "Руководитель", $m.s.manager, Tint.violet)
                    field("person.crop.circle", "Кем изменён", $m.s.editor, Tint.violet)
                    Toggle(T("Так же подписывать новые презентации"), isOn: $m.keep).toggleStyle(.checkbox).font(.system(size: 12)).padding(.leading, 28)
                }.disabled(m.s.clean).opacity(m.s.clean ? 0.45 : 1)
                Toggle(T("Не оставлять в файле, чей он и кто его менял"), isOn: $m.s.clean).toggleStyle(.checkbox).font(.system(size: 12)).padding(.leading, 28)
            }
            card("О чём презентация", Tint.blue) {
                field("textformat", "Название", $m.s.title, Tint.blue)
                field("text.alignleft", "Тема документа", $m.s.subject, Tint.blue)
                field("tag.fill", "Ключевые слова", $m.s.keywords, Tint.blue)
                field("folder.fill", "Категория", $m.s.category, Tint.blue)
                HStack(alignment: .top, spacing: 8) {
                    Sym("text.bubble.fill").font(.system(size: 13)).foregroundColor(Tint.blue).frame(width: 20)
                    Text(T("Комментарий")).font(.system(size: 12)).frame(width: 104, alignment: .leading)
                    TextEditor(text: $m.s.comment).font(.system(size: 12)).frame(height: 54).padding(3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor))).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line))
                }
            }
            HStack(alignment: .top, spacing: 8) {
                fact("calendar.badge.plus", "Создан", when(m.s.created))
                fact("calendar", "Изменён", when(m.s.modified))
                fact("rectangle.on.rectangle", "Слайдов", String(m.slides))
                fact("internaldrive", "Размер файла", m.weight)
            }.padding(.horizontal, 4)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 620, height: 668).background(Theme.bar)
    }
}

extension Editor {
    func editInfo() {
        commit()
        guard let win = canvas?.window else { NSSound.beep(); return }
        let m = InfoModel(deck, document?.fileURL), w = Editor.dialog(620, 668)
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: InfoView(m: m, done: { [weak self] in
            w.makeFirstResponder(nil)
            close()
            guard let e = self else { return }
            var s = m.s
            func trim(_ k: WritableKeyPath<DocInfo, String>) { s[keyPath: k] = s[keyPath: k].trimmingCharacters(in: .whitespacesAndNewlines) }
            for k in [\DocInfo.title, \DocInfo.subject, \DocInfo.keywords, \DocInfo.category, \DocInfo.comment, \DocInfo.author, \DocInfo.company, \DocInfo.manager, \DocInfo.editor] { trim(k) }
            if m.keep, !s.clean {
                Habit.set("doc.author", s.author); Habit.set("doc.company", s.company); Habit.set("doc.manager", s.manager)
            }
            if s != e.deck.info { e.edit("Сведения о файле") { e.deck.setInfo(s) } }
        }, cancel: { close() }))
        win.beginSheet(w)
    }
}
