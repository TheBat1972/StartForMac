// Список заголовков слева: переход к разделу, перенос раздела мышью вместе со всем его текстом, уровень заголовка.
import AppKit
import SwiftUI

extension Editor {
    func openOutline(_ on: Bool) { outline = on; Habit.set("outline", on); if on { outlineNow() } }
    /// Список обновляется вместе с подсчётом слов: не на каждую букву
    func outlineNow() {
        guard outline else { return }
        let l = headings(), same = l.count == heads.count && zip(l, heads).allSatisfy { $0.title == $1.title && $0.level == $1.level && $0.range == $1.range }
        if !same { heads = l }
        outlineHere()
    }
    /// Раздел, в котором стоит курсор
    func outlineHere() {
        guard outline else { return }
        let i = home ? heads.lastIndex { $0.range.location <= sel.location } : headNow
        if headNow != i { headNow = i }
    }
    func goHead(_ i: Int) {
        let l = headings()
        guard l.indices.contains(i) else { return }
        jump(l[i].range)
        outlineNow()
    }
    private func starts(_ l: [Place2], _ i: Int) -> Int { i < l.count ? scene.store.par(l[i].range.location).location : scene.store.length }
    /// Заголовки, которые входят в этот раздел, вместе с ним самим
    private func family(_ l: [Place2], _ i: Int) -> Range<Int> { i..<((i + 1..<l.count).first { l[$0].level <= l[i].level } ?? l.count) }

    /// Раздел i встаёт перед заголовком to; to = числу заголовков — в самый конец
    func moveHead(_ i: Int, before to: Int) {
        closeHead(); unpick(); goHome()
        let l = headings()
        guard l.indices.contains(i), to >= 0, to <= l.count else { return }
        let own = family(l, i)
        if to >= own.lowerBound, to <= own.upperBound { return }
        let a = starts(l, i), b = starts(l, own.upperBound), c = starts(l, to), all = store.length
        // Раздел внутри ячейки или рамки наружу не выходит
        for k in [a, b, c] where k < all { guard store.path(k).list.isEmpty else { NSSound.beep(); return } }
        guard store.path(b - 1).list.isEmpty || b < all else { NSSound.beep(); return }
        let r = c <= a ? NSRange(location: c, length: b - c) : NSRange(location: a, length: c - a)
        let m = NSMutableAttributedString()
        if c <= a { m.append(store.attributedSubstring(from: NSRange(location: a, length: b - a))); m.append(store.attributedSubstring(from: NSRange(location: c, length: a - c))) }
        else { m.append(store.attributedSubstring(from: NSRange(location: b, length: c - b))); m.append(store.attributedSubstring(from: NSRange(location: a, length: b - a))) }
        let was = tracking
        tracking = false
        replace(r, m, "Перенос раздела")
        tracking = was
        jump(NSRange(location: c <= a ? c : c - (b - a), length: 0))
        update(); outlineNow()
    }

    /// Стиль заголовка этого уровня; нет такого — делается по образцу соседнего
    private func headStyle(_ n: Int) -> String? {
        if let k = book.named("heading \(n)")?["w:styleId"] { return k }
        guard let like = (1...9).filter({ book.named("heading \($0)") != nil }).min(by: { abs($0 - n) < abs($1 - n) }), let old = book.named("heading \(like)"), let t = book.pack.tree(book.stylePart)?.copy() else { return nil }
        let x = old.copy(), taken = Set(t.all("style").compactMap { $0["w:styleId"] }), id = taken.contains("Heading\(n)") ? "Heading\(n)Doc" : "Heading\(n)"
        x["w:styleId"] = id
        x.first("name")?["w:val"] = "heading \(n)"
        x.remove("link"); x.remove("semiHidden")
        x.first("pPr")?.set(W("outlineLvl", String(n - 1)), "outlineLvl", Order.para)
        t.kids.append(x)
        swapParts([(part: book.stylePart, tree: t)], "Стили")
        return id
    }
    /// d = 1 — глубже, −1 — выше. Вложенные заголовки меняются вместе с ним
    func shiftHead(_ i: Int, _ d: Int) {
        closeHead(); unpick(); goHome()
        let l = headings()
        guard l.indices.contains(i) else { return }
        let own = Array(family(l, i))
        guard own.allSatisfy({ (1...9).contains(l[$0].level + 1 + d) }) else { NSSound.beep(); return }
        let u = undo
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Уровень заголовка")) }
        for k in own {
            guard let id = headStyle(l[k].level + 1 + d) else { NSSound.beep(); return }
            para("Стиль", l[k].range) { n, _ in
                n.set(W("pStyle", id), "pStyle", Order.para)
                n.remove("outlineLvl")
            }
        }
        outlineNow()
    }
}

struct OutlinePane: View {
    @ObservedObject var e: Editor
    @State private var folded: Set<String> = []
    init(e: Editor) { self.e = e }
    private func key(_ i: Int) -> String { "\(e.heads[i].level)|\(e.heads[i].title)" }
    private func hasKids(_ i: Int) -> Bool { i + 1 < e.heads.count && e.heads[i + 1].level > e.heads[i].level }
    /// Свёрнутые разделы прячут всё, что в них вложено
    private var shown: [Int] {
        var out: [Int] = [], hide: Int?
        for i in e.heads.indices {
            if let h = hide { if e.heads[i].level > h { continue }; hide = nil }
            out.append(i)
            if folded.contains(key(i)) { hide = e.heads[i].level }
        }
        return out
    }
    private var chosen: Binding<Int?> { Binding(get: { e.headNow }, set: { v in if let i = v { DispatchQueue.main.async { e.goHead(i) } } }) }
    private func move(_ from: IndexSet, _ to: Int, _ l: [Int]) {
        guard let a = from.first, l.indices.contains(a) else { return }
        let i = l[a], target = to < l.count ? l[to] : e.heads.count
        DispatchQueue.main.async { e.moveHead(i, before: target) }
    }
    @ViewBuilder private func row(_ i: Int) -> some View {
        if e.heads.indices.contains(i) {
            let h = e.heads[i], on = e.headNow == i
            HStack(spacing: 4) {
                Group {
                    if hasKids(i) {
                        Button { if folded.contains(key(i)) { folded.remove(key(i)) } else { folded.insert(key(i)) } } label: { Image(systemName: folded.contains(key(i)) ? "chevron.right" : "chevron.down").font(.system(size: 8, weight: .bold)).foregroundColor(.secondary).frame(width: 14, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain)
                    } else { Color.clear.frame(width: 14, height: 18) }
                }
                Text(h.title).font(.system(size: h.level == 0 ? 12.5 : 12, weight: h.level == 0 ? .semibold : .regular)).lineLimit(2)
                Spacer(minLength: 0)
                if on {
                    Button { e.shiftHead(i, -1) } label: { Image(systemName: "decrease.indent").font(.system(size: 10)).frame(width: 18, height: 18) }.buttonStyle(.plain).help(T("Поднять уровень")).disabled(h.level == 0)
                    Button { e.shiftHead(i, 1) } label: { Image(systemName: "increase.indent").font(.system(size: 10)).frame(width: 18, height: 18) }.buttonStyle(.plain).help(T("Опустить уровень"))
                }
            }.padding(.leading, CGFloat(h.level) * 13).padding(.vertical, 1)
        }
    }
    var body: some View {
        let l = shown
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Sym("list.bullet.indent").foregroundColor(Tint.blue)
                Text(T("Заголовки")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { e.openOutline(false) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).frame(width: 22, height: 22) }.buttonStyle(RibbonButton(tint: Tint.gray)).help(T("Закрыть"))
            }.padding(.horizontal, 12).frame(height: 36)
            Rectangle().fill(Theme.line).frame(height: 1)
            if l.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Sym("list.bullet.indent").font(.system(size: 30)).foregroundColor(.secondary)
                    Text(T("Здесь появятся абзацы со стилем «Заголовок»")).font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center)
                    Button(T("Найти заголовки")) { e.findHeads(); e.outlineNow() }.controlSize(.small)
                }.padding(20)
                Spacer()
            } else {
                List(selection: chosen) { ForEach(l, id: \.self) { i in row(i).tag(i) }.onMove { a, b in move(a, b, l) } }.listStyle(.sidebar)
                Rectangle().fill(Theme.line).frame(height: 1)
                Text(T("Потяните заголовок: раздел переедет целиком")).font(.system(size: 10.5)).foregroundColor(.secondary).padding(.vertical, 6)
            }
        }.frame(width: 250).background(Theme.side)
    }
}
