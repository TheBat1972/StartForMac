// Образец слайдов: правка общего вида. Вместо слайдов в панели слева — образцы и их макеты.
// Шрифт, цвет и списки в заполнителях образца пишутся не в сам текст, а в стили: их наследуют все слайды.
import AppKit
import SwiftUI

extension Editor {
    func setMaster(_ on: Bool) {
        guard on != masterMode else { return }
        document?.finishInput()          // заметки, которые ещё набираются, сохраняются
        commit()
        if sorting { setSorting(false) }
        side = nil; tool = nil; selection = []
        if on {
            home = part
            let lay = part.flatMap { deck.related($0, "slideLayout") }
            masterMode = true
            // Открывается сразу образец того слайда, с которого пришли
            index = lay.flatMap { deck.related($0, "slideMaster") }.flatMap { m in slides.firstIndex(of: m) } ?? 0
        } else {
            masterMode = false
            index = home.flatMap { h in slides.firstIndex(of: h) } ?? 0
        }
        picked = Set([part].compactMap { $0 }); anchor = part
        if on, !["home", "draw", "design", "view"].contains(tab) { tab = "design" }
        changed()
    }
    var isLayout: Bool { part.flatMap { deck.tree($0)?.local } == "sldLayout" }

    /// В образце меняются стили уровней. false — это обычный объект, у него всё как на слайде
    func restyle(run: RunEdit?, para: ParaEdit?) -> Bool {
        guard masterMode, let p = part, let kids = spTree?.kids, let i = selection.first ?? canvas?.target?.path.first, selection.count <= 1, i < kids.count, let ph = Ctx.ph(kids[i]) else { return false }
        if case .some(.link) = run { NSSound.beep(); return true }
        if case .some(.clear) = run { NSSound.beep(); return true }
        if case .some(.level) = para { NSSound.beep(); return true }
        let role = Ctx.role(ph["type"]), levels = canvas?.isEditing == true ? canvas?.pickedLevels() ?? [0] : Array(0..<(role == "body" ? 9 : 1))
        commit()
        edit("Образец слайдов") {
            let root = deck.edit(p)
            guard let t = root.at("cSld/spTree"), i < t.kids.count else { return }
            let n = t.kids[i], st = TextStyle(Ctx(deck, p), shape: n, part: p)
            let sizes: [Double] = levels.map { (l: Int) -> Double in
                let q = XNode("a:pPr")
                if l > 0 { q["lvl"] = String(l) }
                let f = st.runAttributes(nil, q)[.font] as? NSFont
                return Double(f?.pointSize ?? 18)
            }
            // Заголовок и текст образца живут в общих стилях, остальное — в самом заполнителе
            let holder: XNode
            if root.local == "sldMaster", role == "title" || role == "body" {
                let all = root.ensure("p:txStyles", before: ["extLst"])
                holder = all.ensure(role == "title" ? "p:titleStyle" : "p:bodyStyle", before: role == "title" ? ["bodyStyle", "otherStyle", "extLst"] : ["otherStyle", "extLst"])
            } else {
                let b = n.ensure("p:txBody", before: ["extLst"])
                _ = b.ensure("a:bodyPr", before: ["lstStyle", "p"])
                holder = b.ensure("a:lstStyle", before: ["p"])
            }
            for (k, l) in levels.enumerated() {
                let lv = holder.ensure("a:lvl\(l + 1)pPr", before: ((l + 2)..<11).map { "lvl\($0)pPr" } + ["extLst"])
                if let r = run {
                    let d = lv.ensure("a:defRPr", before: ["extLst"])
                    r.apply(d, currentSize: sizes[k])
                }
                if let q = para {
                    // У уровня без отступа место под маркер появляется вместе с маркером
                    let bare = lv.int("indent") ?? 0 >= 0
                    q.apply(lv, inheritedIndent: !bare)
                    if bare, l > 0, let m = lv.int("marL"), m > 0 { lv["marL"] = String(m + 457200 * l) }
                }
            }
            // Свои настройки в тексте-образце перекрыли бы новый стиль
            for q in n.first("txBody")?.all("p") ?? [] where levels.contains(q.first("pPr")?.int("lvl") ?? 0) {
                for r in q.elements { if let x = r.first("rPr") { x.attrs.removeAll { !["lang", "altLang"].contains($0.k) }; x.kids = [] } }
            }
        }
        return true
    }
}

extension CanvasView {
    /// Уровни абзацев, которых касается выделение
    func pickedLevels() -> [Int] {
        guard let tv = textView, let s = tv.textStorage, s.length > 0 else { return [0] }
        let ns = s.string as NSString, r = ns.paragraphRange(for: tv.selectedRange())
        var out = Set<Int>(), at = r.location
        while at < NSMaxRange(r) {
            let q = ns.paragraphRange(for: NSRange(location: at, length: 0))
            out.insert((s.attribute(.pxPara, at: q.location, effectiveRange: nil) as? XBox)?.node.int("lvl") ?? 0)
            at = max(NSMaxRange(q), at + 1)
        }
        return out.isEmpty ? [0] : out.sorted()
    }
}

/// Полоса над рабочим полем: видно, что сейчас правится не слайд
struct MasterBar: View {
    @ObservedObject var e: Editor
    var body: some View {
        HStack(spacing: 10) {
            Sym("rectangle.3.group.fill").font(.system(size: 14)).foregroundColor(.white)
            Text(T(e.isLayout ? "Правится макет: изменения появятся на слайдах с этим макетом" : "Правится образец: изменения появятся на всех слайдах")).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
            Spacer()
            Button { e.setMaster(false) } label: { Text(T("Закрыть образец")).font(.system(size: 12, weight: .semibold)).foregroundColor(Tint.violet).padding(.horizontal, 12).frame(height: 22).background(Capsule().fill(Color.white)) }.buttonStyle(.plain)
        }.padding(.horizontal, 14).frame(height: 32).background(LinearGradient(colors: [Tint.violet.opacity(0.85), Tint.violet], startPoint: .leading, endPoint: .trailing))
    }
}
