// Примечания к ячейкам. Обсуждения с ответами и отметкой «решено» пишутся так, как в Excel 365; рядом кладётся обычная заметка для старых версий.
// Простые заметки из файла остаются заметками.
import AppKit
import SwiftUI

struct Remark: Identifiable {
    var id: String, author: String, date: Date?, text: String, at: Pos
    var done = false, note = false
    var replies: [Remark] = []
    var node: XNode? = nil                             // нетронутая заметка из файла: её оформление не теряется
    var initials: String { Remarks.initials(author) }
}

enum Remarks {
    static let ns = "http://schemas.microsoft.com/office/spreadsheetml/2018/threadedcomments", rel = "http://schemas.microsoft.com/office/2017/10/relationships/"
    static var me: String {
        get { let s = UserDefaults.standard.string(forKey: "reviewName") ?? ""; return s.isEmpty ? NSFullUserName() : s }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "reviewName") }
    }
    static func initials(_ n: String) -> String { let s = n.split(separator: " ").prefix(2).compactMap { $0.first }.map { String($0) }.joined().uppercased(); return s.isEmpty ? "?" : s }
    static func guid() -> String { "{" + UUID().uuidString + "}" }
    static let clock: DateFormatter = { let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; d.timeZone = TimeZone(identifier: "UTC"); return d }()
}

extension Book {
    func readRemarks(_ s: Sheet) {
        let rels = pack.rels(s.part).filter { !$0.external }
        var threads: [Remark] = [], place: [String: Int] = [:]
        if let p = rels.first(where: { $0.kind == "threadedComment" })?.target, let t = pack.tree(p) {
            var names: [String: String] = [:]
            for r in pack.rels(main) where r.kind == "person" { for a in pack.tree(r.target)?.elements ?? [] { names[a["id"] ?? ""] = a["displayName"] ?? "" } }
            for c in t.elements where c.local == "threadedComment" {
                guard let a = c["ref"].flatMap({ A1.pos($0) }) else { continue }
                let r = Remark(id: c["id"] ?? Remarks.guid(), author: names[c["personId"] ?? ""] ?? T("Без имени"), date: c["dT"].flatMap { Remarks.clock.date(from: String($0.prefix(19))) }, text: c.first("text")?.innerText ?? "", at: a, done: c.flag("done") == true)
                if let q = c["parentId"], let i = place[q] { threads[i].replies.append(r) } else { place[r.id] = threads.count; threads.append(r) }
            }
        }
        if let p = rels.first(where: { $0.kind == "comments" })?.target, let t = pack.tree(p).map({ Book.bare($0) }) {
            let who = t.first("authors")?.elements.map { $0.innerText } ?? []
            for c in t.first("commentList")?.elements ?? [] {
                guard let a = c["ref"].flatMap({ A1.pos($0) }) else { continue }
                let n = c.int("authorId").flatMap { who.indices.contains($0) ? who[$0] : nil } ?? ""
                // Копия обсуждения для старых версий: само обсуждение уже прочитано
                if n.hasPrefix("tc="), threads.contains(where: { $0.at == a }) { continue }
                var text = c.first("text").map { Strings.words($0) } ?? ""
                if !n.isEmpty, text.hasPrefix(n + ":") { text = String(text.dropFirst(n.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines) }
                var r = Remark(id: Remarks.guid(), author: n, date: nil, text: text, at: a)
                r.note = true; r.node = c
                threads.append(r)
            }
        }
        s.d.remarks = threads
        s.savedRemarks = s.d.remarksRev
    }

    /// Вызывается до записи самого листа: на рисунки заметок он ссылается
    func saveRemarks(_ s: Sheet) {
        guard s.savedRemarks != s.d.remarksRev else { return }
        s.savedRemarks = s.d.remarksRev
        let l = s.d.remarks.sorted { ($0.at.r, $0.at.c) < ($1.at.r, $1.at.c) }, rels = pack.rels(s.part).filter { !$0.external }
        let comments = rels.first { $0.kind == "comments" }?.target, thread = rels.first { $0.kind == "threadedComment" }?.target
        // Обсуждения
        let talks = l.filter { !$0.note }
        if talks.isEmpty { if let p = thread { pack.keep(p, false) } } else {
            let p = thread ?? pack.free("xl/threadedComments/threadedComment", "xml"), t = XNode("ThreadedComments", [(k: "xmlns", v: Remarks.ns), (k: "xmlns:x", v: "http://schemas.openxmlformats.org/spreadsheetml/2006/main")])
            func one(_ r: Remark, _ up: String?) -> XNode {
                let n = XNode("threadedComment", [(k: "ref", v: r.at.text), (k: "dT", v: Remarks.clock.string(from: r.date ?? Date()) + ".00"), (k: "personId", v: person(r.author)), (k: "id", v: r.id)], [XNode("text", [], [.textNode(r.text)])])
                if let q = up { n["parentId"] = q }
                if r.done, up == nil { n["done"] = "1" }
                return n
            }
            for r in talks { t.kids.append(one(r, nil)); for q in r.replies { t.kids.append(one(q, r.id)) } }
            pack.put(p, t, type: "application/vnd.ms-excel.threadedcomments+xml")
            pack.keep(p, true)
            pack.addRel(s.part, kind: "threadedComment", target: p, type: Remarks.rel + "threadedComment")
        }
        // Заметки: и свои, и копии обсуждений
        let n = s.d.shell.copy(), vml = pack.rel(s.part, n.first("legacyDrawing")?.rAttr("id"))?.target
        let old = vml.flatMap { pack.tree($0) }, foreign = old?.elements.filter { $0.local == "shape" && $0.descend("ClientData")?["ObjectType"] != "Note" } ?? []
        if l.isEmpty {
            if let p = comments { pack.keep(p, false) }
            if foreign.isEmpty { if let p = vml { pack.loosen(p) }; n.remove("legacyDrawing"); s.d.shell = n; return }
        } else {
            let p = comments ?? pack.free("xl/comments", "xml")
            var who: [String] = [], list: [XNode] = []
            for r in l {
                let name = r.note ? r.author : "tc=" + r.id
                if !who.contains(name) { who.append(name) }
                var c = XNode("comment", [(k: "ref", v: r.at.text), (k: "authorId", v: String(who.firstIndex(of: name) ?? 0)), (k: "shapeId", v: "0")])
                if let q = r.node { c = q.copy(); c["ref"] = r.at.text; c["authorId"] = String(who.firstIndex(of: name) ?? 0) } else {
                    var t = r.text
                    if !r.note {
                        c["xr:uid"] = r.id
                        t = "[Threaded comment]\n\nYour version of Excel allows you to read this threaded comment; however, any edits to it will get removed if the file is opened in a newer version of Excel. Learn more: https://go.microsoft.com/fwlink/?linkid=870924\n\nComment:\n    " + r.text
                        for q in r.replies { t += "\nReply:\n    " + q.text }
                    }
                    c.kids = [XNode("text", [], [XNode("t", [(k: "xml:space", v: "preserve")], [.textNode(t)])])]
                }
                list.append(c)
            }
            let t = XNode("comments", [(k: "xmlns", v: "http://schemas.openxmlformats.org/spreadsheetml/2006/main"), (k: "xmlns:mc", v: "http://schemas.openxmlformats.org/markup-compatibility/2006"), (k: "mc:Ignorable", v: "xr"),
                                       (k: "xmlns:xr", v: "http://schemas.microsoft.com/office/spreadsheetml/2014/revision")],
                          [XNode("authors", [], who.map { XNode("author", [], [.textNode($0)]) }), XNode("commentList", [], list)])
            pack.put(p, t, type: Book.types + "comments+xml")
            pack.keep(p, true)
            pack.addRel(s.part, kind: "comments", target: p)
        }
        // Рисунок заметки: без него Excel считает файл повреждённым
        let p = vml ?? pack.free("xl/drawings/vmlDrawing", "vml")
        var x = "<xml xmlns:v=\"urn:schemas-microsoft-com:vml\" xmlns:o=\"urn:schemas-microsoft-com:office:office\" xmlns:x=\"urn:schemas-microsoft-com:office:excel\"><o:shapelayout v:ext=\"edit\"><o:idmap v:ext=\"edit\" data=\"1\"/></o:shapelayout>"
        for k in old?.elements.filter({ $0.local == "shapetype" && $0["id"] != "_x0000_t202" }) ?? [] { k.write(&x) }
        x += "<v:shapetype id=\"_x0000_t202\" coordsize=\"21600,21600\" o:spt=\"202\" path=\"m,l,21600r21600,l21600,xe\"><v:stroke joinstyle=\"miter\"/><v:path gradientshapeok=\"t\" o:connecttype=\"rect\"/></v:shapetype>"
        for k in foreign { k.write(&x) }
        var id = 1025
        let used = Set(foreign.compactMap { $0["id"] })
        for r in l {
            while used.contains("_x0000_s\(id)") { id += 1 }
            let c = min(maxCol - 4, r.at.c + 1), y = max(0, r.at.r - 1), high = min(14, 4 + r.text.count / 26)
            x += "<v:shape id=\"_x0000_s\(id)\" type=\"#_x0000_t202\" style=\"position:absolute;margin-left:107.25pt;margin-top:22.5pt;width:144pt;height:\(high * 15)pt;z-index:\(id - 1024);visibility:hidden\" fillcolor=\"#ffffe1\" o:insetmode=\"auto\"><v:fill color2=\"#ffffe1\"/><v:shadow on=\"t\" color=\"black\" obscured=\"t\"/><v:path o:connecttype=\"none\"/><v:textbox style=\"mso-direction-alt:auto\"><div style=\"text-align:left\"></div></v:textbox>"
            x += "<x:ClientData ObjectType=\"Note\"><x:MoveWithCells/><x:SizeWithCells/><x:Anchor>\(c), 15, \(y), 10, \(c + 3), 15, \(y + high), 4</x:Anchor><x:AutoFill>False</x:AutoFill><x:Row>\(r.at.r)</x:Row><x:Column>\(r.at.c)</x:Column></x:ClientData></v:shape>"
            id += 1
        }
        x += "</xml>"
        pack.put(p, bytes: Data(x.utf8), type: "application/vnd.openxmlformats-officedocument.vmlDrawing")
        pack.keep(p, true)
        let rid = pack.addRel(s.part, kind: "vmlDrawing", target: p)
        n.remove("legacyDrawing")
        n.insert(XNode("legacyDrawing", [(k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "r:id", v: rid)]), before: ["legacyDrawingHF", "drawingHF", "picture", "oleObjects", "controls", "webPublishItems", "tableParts", "extLst"])
        s.d.shell = n
    }
    /// Номер человека в списке книги
    private func person(_ name: String) -> String {
        let p = pack.rels(main).first { $0.kind == "person" }?.target ?? "xl/persons/person.xml"
        let t = pack.tree(p)?.copy() ?? XNode("personList", [(k: "xmlns", v: Remarks.ns), (k: "xmlns:x", v: "http://schemas.openxmlformats.org/spreadsheetml/2006/main")])
        if let a = t.elements.first(where: { $0["displayName"] == name }), let i = a["id"] { return i }
        let id = Remarks.guid()
        t.kids.append(XNode("person", [(k: "displayName", v: name), (k: "id", v: id), (k: "userId", v: name), (k: "providerId", v: "None")]))
        pack.put(p, t, type: "application/vnd.ms-excel.person+xml")
        pack.addRel(main, kind: "person", target: p, type: Remarks.rel + "person")
        return id
    }
}

extension SheetData {
    mutating func touchRemarks() { touch(); remarksRev = rev }
    func remark(_ r: Int, _ c: Int) -> Remark? { remarks.first { $0.at.r == r && $0.at.c == c } }
}

extension Editor {
    var remarks: [Remark] { sheet.d.remarks.sorted { ($0.at.r, $0.at.c) < ($1.at.r, $1.at.c) } }
    private func change(_ name: String, _ f: (inout [Remark]) -> Void) { let s = sheet; edit(name) { f(&s.d.remarks); s.d.touchRemarks() } }
    func startRemark() {
        side = "remarks"
        if let r = sheet.d.remark(active.r, active.c) { remark = r.id } else { writeRemark = true }
    }
    /// parent — ответ на это примечание. У одной ячейки одно обсуждение: второе примечание к ней становится ответом
    func addRemark(_ t0: String, to parent: String? = nil) {
        let t = t0.trimmingCharacters(in: .whitespacesAndNewlines), p = active
        guard !t.isEmpty else { return }
        let r = Remark(id: Remarks.guid(), author: Remarks.me, date: Date(), text: t, at: p), up = parent ?? sheet.d.remark(p.r, p.c)?.id
        change(up == nil ? "Примечание" : "Ответ на примечание") { l in
            if let q = up, let i = l.firstIndex(where: { $0.id == q }) {
                // Заметка, на которую ответили, становится обсуждением
                if l[i].note { l[i].note = false; l[i].node = nil; l[i].date = l[i].date ?? Date(); if l[i].author.isEmpty { l[i].author = T("Без имени") } }
                var x = r
                x.at = l[i].at
                l[i].replies.append(x); l[i].done = false
            } else { l.append(r) }
        }
        remark = up ?? r.id
    }
    func changeRemark(_ id: String, _ t0: String) {
        let t = t0.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        change("Правка примечания") { l in for i in l.indices { if l[i].id == id { l[i].text = t; l[i].node = nil }; for k in l[i].replies.indices where l[i].replies[k].id == id { l[i].replies[k].text = t } } }
    }
    func resolveRemark(_ id: String, _ on: Bool) { change(on ? "Примечание решено" : "Примечание открыто снова") { l in
            guard let i = l.firstIndex(where: { $0.id == id }) else { return }
            // Отметка «решено» есть только у обсуждений: простая заметка становится обсуждением
            if l[i].note { l[i].note = false; l[i].node = nil; l[i].date = l[i].date ?? Date(); if l[i].author.isEmpty { l[i].author = T("Без имени") } }
            l[i].done = on
        }
        if on, !showDone { note = T("Решённые скрыты. Показать их можно галочкой под списком") }
    }
    func removeRemark(_ id: String) {
        change("Удаление примечания") { l in l.removeAll { $0.id == id }; for i in l.indices { l[i].replies.removeAll { $0.id == id } } }
        if remark == id { remark = nil }
    }
    func removeRemarks(solved: Bool) {
        let n = sheet.d.remarks.filter { !solved || $0.done }.count
        guard n > 0 else { NSSound.beep(); return }
        let a = NSAlert()
        a.messageText = Tf("Удалить примечания: %@?", String(n))
        a.informativeText = T("Удалятся примечания этого листа вместе с ответами. Другие листы не изменятся. Это можно отменить: ⌘Z.")
        a.addButton(withTitle: T("Удалить")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        change("Удаление примечаний") { $0.removeAll { !solved || $0.done } }
        remark = nil
    }
    func goRemark(_ r: Remark) { go(r.at); remark = r.id }
    /// К следующему или предыдущему примечанию, по всем листам по кругу
    func nextRemark(_ d: Int) {
        let l = book.sheets.enumerated().filter { !$0.element.hidden }.flatMap { q in q.element.d.remarks.filter { !$0.done || showDone }.sorted { ($0.at.r, $0.at.c) < ($1.at.r, $1.at.c) }.map { (sheet: q.offset, r: $0) } }
        guard !l.isEmpty else { note = T("Примечаний нет"); NSSound.beep(); return }
        var i = d > 0 ? 0 : l.count - 1
        if let k = l.firstIndex(where: { $0.sheet == at && $0.r.id == remark }) { i = (k + d + l.count) % l.count } else if let k = l.firstIndex(where: { $0.sheet >= at }) { i = k }
        if l[i].sheet != at { open(l[i].sheet) }
        goRemark(l[i].r)
        side = "remarks"
    }
}

struct ReviewTab: View {
    @ObservedObject var e: Editor
    @State private var name = Remarks.me
    @State private var who = false
    init(e: Editor) { self.e = e }
    var body: some View {
        let now = e.sheet.d.remarks.first { $0.id == e.remark }, any = e.book.sheets.contains { !$0.d.remarks.isEmpty }, guarded = e.shield != nil
        Group2(title: T("Проверка")) { Big(icon: "textformat.abc.dottedunderline", title: T("Орфография"), tint: Tint.blue) { SpellPanel.open(e) } }
        Group2(title: T("Примечания")) {
            Big(icon: "plus.bubble.fill", title: T("Создать примечание"), tint: Tint.blue) { e.startRemark() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "chevron.up", help: T("Предыдущее примечание"), text: T("Предыдущее"), tint: Tint.steel) { e.nextRemark(-1) }
                Small(icon: "chevron.down", help: T("Следующее примечание"), text: T("Следующее"), tint: Tint.steel) { e.nextRemark(1) }
            }.disabled(!any)
            Big(icon: now?.done == true ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill", title: T(now?.done == true ? "Открыть снова" : "Решено"), tint: Tint.green) { if let n = now { e.resolveRemark(n.id, !n.done) } }.disabled(now == nil)
            Drop(icon: "trash", text: T("Удалить"), help: T("Удалить примечания"), tint: Tint.red) {
                if let n = now { DropRow(title: T("Выбранное"), tint: Tint.red, action: { e.removeRemark(n.id) }) { Sym("text.bubble").frame(width: 24) } }
                DropRow(title: T("Все решённые"), tint: Tint.red, action: { e.removeRemarks(solved: true) }) { Sym("checkmark.circle").frame(width: 24) }
                DropRow(title: T("Все на этом листе"), tint: Tint.red, action: { e.removeRemarks(solved: false) }) { Sym("rectangle").frame(width: 24) }
            }.disabled(!any)
        }
        Group2(title: T("Показать")) {
            Big(icon: "text.bubble.fill", title: T("Область примечаний"), tint: Tint.blue, on: e.side == "remarks") { e.side = e.side == "remarks" ? nil : "remarks" }
            Toggle(isOn: $e.showDone) { Text(T("Решённые\nпримечания")).font(.system(size: 11)).fixedSize() }.toggleStyle(.checkbox).padding(.horizontal, 4)
        }
        Group2(title: T("Защита")) {
            Big(icon: "lock.open", title: T("Открыть ячейки"), tint: Tint.green, on: e.state.unlocked) { e.style("Защита ячеек", .lock(e.state.unlocked)) }.disabled(guarded).help(T("Выделенные ячейки можно будет менять и на защищённом листе"))
            Big(icon: guarded ? "lock.open.fill" : "lock.fill", title: T(guarded ? "Снять защиту листа" : "Защитить лист"), tint: guarded ? Tint.red : Tint.green, on: guarded) { if guarded { e.unprotect() } else { ProtectView.open(e) } }
            Big(icon: "lock.rectangle.stack.fill", title: T(e.frozenBook ? "Снять защиту книги" : "Защитить книгу"), tint: e.frozenBook ? Tint.red : Tint.green, on: e.frozenBook) { e.toggleBookGuard() }
        }
        Group2(title: T("Две версии")) { Big(icon: "arrow.left.arrow.right.square.fill", title: T("Сравнить…"), tint: Tint.blue, on: e.compared != nil) { e.compareBooks() } }
        Group2(title: T("Автор")) {
            Big(icon: "person.crop.circle.fill", title: Remarks.me, tint: Tint.violet) { name = Remarks.me; who = true }.popover(isPresented: $who, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(T("Чьим именем подписывать примечания")).font(.system(size: 12, weight: .semibold))
                    TextField(NSFullUserName(), text: $name, onCommit: { Remarks.me = name; who = false; e.objectWillChange.send() }).textFieldStyle(.roundedBorder).frame(width: 230)
                    Text(T("Уже написанные примечания останутся с прежним именем")).font(.system(size: 11)).foregroundColor(.secondary)
                }.padding(14)
            }
        }
    }
}
