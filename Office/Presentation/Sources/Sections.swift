// Разделы: группы слайдов. Список хранится там же, где у PowerPoint, — в presentation.xml
import AppKit
import SwiftUI

struct Chapter: Equatable { var id: String, name: String, ids: [String] }     // ids — номера слайдов в презентации

extension Deck {
    private static let mark = "{521415D9-36F7-43E2-AB2F-B90AF26B5E84}"
    private static let p14 = "http://schemas.microsoft.com/office/powerpoint/2010/main"

    var slideIDs: [String] { (pres.first("sldIdLst")?.all("sldId") ?? []).compactMap { $0["id"] } }
    var chapters: [Chapter] {
        guard let l = pres.first("extLst")?.all("ext").first(where: { $0["uri"] == Deck.mark })?.first("sectionLst") else { return [] }
        return l.all("section").map { s in Chapter(id: s["id"] ?? "", name: s["name"] ?? "", ids: (s.first("sldIdLst")?.all("sldId") ?? []).compactMap { $0["id"] }) }
    }
    /// Разделы записываются так, чтобы каждый слайд был ровно в одном и по порядку: иначе PowerPoint просит восстановить файл
    func setChapters(_ list: [Chapter]) {
        let p = edit(presPart)
        guard !list.isEmpty else {
            if let l = p.first("extLst") { l.kids.removeAll { $0["uri"] == Deck.mark }; if l.elements.isEmpty { p.remove("extLst") } }
            return
        }
        var home: [String: Int] = [:]
        for (i, c) in list.enumerated() { for s in c.ids { home[s] = i } }
        var out = list, now = 0
        for i in out.indices { out[i].ids = [] }
        for s in slideIDs { now = max(now, home[s] ?? now); out[now].ids.append(s) }
        let ext = p.ensure("p:extLst")
        let e: XNode
        if let o = ext.all("ext").first(where: { $0["uri"] == Deck.mark }) { e = o } else { e = XNode("p:ext", [(k: "uri", v: Deck.mark)]); ext.kids.insert(e, at: 0) }
        // Чужие дополнения к разделам остаются
        let old = Dictionary((e.first("sectionLst")?.all("section") ?? []).map { ($0["id"] ?? "", $0) }, uniquingKeysWith: { a, _ in a })
        e.kids = [XNode("p14:sectionLst", [(k: "xmlns:p14", v: Deck.p14)], out.map { (c: Chapter) -> XNode in
            let s = old[c.id]?.copy() ?? XNode("p14:section")
            s.name = "p14:section"
            s["name"] = c.name; s["id"] = c.id
            s.kids = [XNode("p14:sldIdLst", [], c.ids.map { XNode("p14:sldId", [(k: "id", v: $0)]) })] + s.kids.filter { $0.local == "extLst" }
            return s
        })]
    }
    static func newID() -> String { "{" + UUID().uuidString + "}" }

    /// После перестановки слайд относится к тому разделу, куда его положили
    func settle(_ id: String) {
        var l = chapters
        guard !l.isEmpty else { return }
        let order = slideIDs
        guard let at = order.firstIndex(of: id) else { return }
        for i in l.indices { l[i].ids.removeAll { $0 == id } }
        let near = at > 0 ? order[at - 1] : nil
        let home = near.flatMap { n in l.firstIndex { $0.ids.contains(n) } } ?? 0
        l[home].ids.append(id)
        setChapters(l)
    }
}

extension Editor {
    struct Band: Identifiable { let id: String, name: String, items: [(offset: Int, element: String)]; var isReal = true }
    /// Слайды по разделам; без разделов — одна безымянная группа
    var groups: [Band] {
        let s = slides, c = masterMode ? [] : deck.chapters
        guard !c.isEmpty else { return [Band(id: "", name: "", items: Array(s.enumerated()).map { (offset: $0.offset, element: $0.element) }, isReal: false)] }
        let ids = deck.slideIDs
        guard ids.count == s.count else { return [Band(id: "", name: "", items: Array(s.enumerated()).map { (offset: $0.offset, element: $0.element) }, isReal: false)] }
        var home: [String: Int] = [:]
        for (i, x) in c.enumerated() { for k in x.ids { home[k] = i } }
        var out = [[(offset: Int, element: String)]](repeating: [], count: c.count), now = 0
        for (i, p) in s.enumerated() { now = max(now, home[ids[i]] ?? now); out[now].append((offset: i, element: p)) }
        return c.enumerated().map { Band(id: $0.element.id, name: $0.element.name, items: out[$0.offset]) }
    }
    /// Новый раздел начинается с открытого слайда
    func addChapter() {
        guard !slides.isEmpty, !masterMode else { NSSound.beep(); return }
        commit()
        guard let name = Editor.ask(T("Новый раздел"), T("Название раздела"), T("Раздел без названия")) else { return }
        let ids = deck.slideIDs, at = min(chosen.first ?? index, ids.count - 1)
        edit("Раздел") {
            var l = deck.chapters
            if l.isEmpty {
                if at > 0 { l.append(Chapter(id: Deck.newID(), name: T("Раздел по умолчанию"), ids: Array(ids[..<at]))) }
                l.append(Chapter(id: Deck.newID(), name: name, ids: Array(ids[at...])))
            } else if let i = l.firstIndex(where: { $0.ids.contains(ids[at]) }), let k = l[i].ids.firstIndex(of: ids[at]) {
                if k == 0 { l[i].name = name } else {          // с этого слайда раздел уже начинается
                    let tail = Array(l[i].ids[k...])
                    l[i].ids = Array(l[i].ids[..<k])
                    l.insert(Chapter(id: Deck.newID(), name: name, ids: tail), at: i + 1)
                }
            }
            deck.setChapters(l)
        }
    }
    func renameChapter(_ id: String) {
        guard let c = deck.chapters.first(where: { $0.id == id }), let n = Editor.ask(T("Переименовать раздел"), T("Название раздела"), c.name) else { return }
        edit("Раздел") { var l = deck.chapters; for i in l.indices where l[i].id == id { l[i].name = n }; deck.setChapters(l) }
    }
    /// Слайды переходят в соседний раздел
    func dropChapter(_ id: String) {
        edit("Удаление раздела") {
            var l = deck.chapters
            guard let i = l.firstIndex(where: { $0.id == id }) else { return }
            let ids = l.remove(at: i).ids
            if !l.isEmpty { let k = max(0, i - 1); l[k].ids = i == 0 ? ids + l[k].ids : l[k].ids + ids }
            deck.setChapters(l)
        }
    }
    func dropAllChapters() { edit("Удаление раздела") { deck.setChapters([]) } }
    func dropChapterSlides(_ id: String) {
        guard let g = groups.first(where: { $0.id == id && $0.isReal }) else { return }
        let a = NSAlert()
        a.messageText = Tf("Удалить раздел «%@» вместе со слайдами?", g.name); a.informativeText = Tf("Слайдов в разделе: %@", String(g.items.count))
        a.addButton(withTitle: T("Удалить")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        commit()
        edit("Удаление раздела") {
            for x in g.items.reversed() { deck.removeSlide(x.offset) }
            var l = deck.chapters
            l.removeAll { $0.id == id }
            deck.setChapters(l)
            index = min(g.items.first?.offset ?? 0, max(0, slides.count - 1)); selection = []
        }
    }
    func moveChapter(_ id: String, _ d: Int) {
        var l = deck.chapters
        guard let i = l.firstIndex(where: { $0.id == id }), l.indices.contains(i + d) else { return }
        l.swapAt(i, i + d)
        let now = part, want = l.flatMap { $0.ids }
        edit("Перемещение раздела") {
            if let lst = deck.edit(deck.presPart).first("sldIdLst") {
                let nodes = Dictionary(lst.all("sldId").map { ($0["id"] ?? "", $0) }, uniquingKeysWith: { a, _ in a })
                guard want.count == nodes.count else { return }
                lst.kids = want.compactMap { nodes[$0] } + lst.kids.filter { $0.local != "sldId" }
            }
            deck.setChapters(l)
            if let n = now, let k = slides.firstIndex(of: n) { index = k }
        }
    }
    func fold(_ id: String) { if folded.contains(id) { folded.remove(id) } else { folded.insert(id) } }

    static func ask(_ title: String, _ hint: String, _ now: String) -> String? {
        let a = NSAlert(), f = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        a.messageText = title
        f.stringValue = now; f.placeholderString = hint
        a.accessoryView = f
        a.addButton(withTitle: T("Готово")); a.addButton(withTitle: T("Отмена"))
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? now : s
    }
}

/// Полоса с названием раздела: щелчок сворачивает его
struct ChapterBar: View {
    @ObservedObject var e: Editor
    let g: Editor.Band
    var body: some View {
        let shut = e.folded.contains(g.id), here = g.items.contains { $0.offset == e.index }
        HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold)).rotationEffect(.degrees(shut ? 0 : 90)).foregroundColor(Tint.violet).frame(width: 12)
            Text(g.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 2)
            Text(String(g.items.count)).font(.system(size: 10, weight: .bold)).foregroundColor(Tint.violet).padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(Tint.violet.opacity(0.15)))
        }
        .padding(.horizontal, 7).frame(height: 25)
        .background(RoundedRectangle(cornerRadius: 6).fill(Tint.violet.opacity(shut && here ? 0.22 : 0.09)))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { e.fold(g.id) } }
        .contextMenu {
            Button(T("Переименовать раздел…")) { e.renameChapter(g.id) }
            Button(T("Поднять раздел")) { e.moveChapter(g.id, -1) }
            Button(T("Опустить раздел")) { e.moveChapter(g.id, 1) }
            Divider()
            Button(T("Свернуть все")) { e.folded = Set(e.groups.map { $0.id }) }
            Button(T("Развернуть все")) { e.folded = [] }
            Divider()
            Button(T("Удалить раздел, слайды оставить")) { e.dropChapter(g.id) }
            Button(T("Удалить раздел вместе со слайдами…")) { e.dropChapterSlides(g.id) }
            Button(T("Удалить все разделы, слайды оставить")) { e.dropAllChapters() }
        }
        .help(T("Щелчок сворачивает раздел, правая кнопка — действия"))
    }
}
