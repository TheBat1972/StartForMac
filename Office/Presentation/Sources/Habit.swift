// Память о последних настройках: шрифт, цвета, линии, ширина областей, параметры экспорта.
// Хранится на этом Mac, а не в презентации, поэтому действует во всех файлах и после перезапуска.
import AppKit
import SwiftUI

enum Habit {
    private static let box = UserDefaults.standard
    static func text(_ k: String) -> String? { box.string(forKey: "habit." + k) }
    static func set(_ k: String, _ v: String?) { if let x = v { box.set(x, forKey: "habit." + k) } else { box.removeObject(forKey: "habit." + k) } }
    static func number(_ k: String, _ usual: Double) -> Double { (box.object(forKey: "habit." + k) as? NSNumber)?.doubleValue ?? usual }
    static func set(_ k: String, _ v: Double) { box.set(v, forKey: "habit." + k) }
    static func flag(_ k: String, _ usual: Bool) -> Bool { (box.object(forKey: "habit." + k) as? NSNumber)?.boolValue ?? usual }
    static func set(_ k: String, _ v: Bool) { box.set(v, forKey: "habit." + k) }

    // Цвет: «theme|accent1|100|0», «rgb|FF0000» или «none»
    static func color(_ k: String) -> ColorSpec? {
        let p = (text(k) ?? "").components(separatedBy: "|")
        if p.count == 4, p[0] == "theme", let m = Int(p[2]), let o = Int(p[3]) { return .theme(p[1], mod: m, off: o) }
        return p.count == 2 && p[0] == "rgb" ? .rgb(p[1]) : nil
    }
    static func isNone(_ k: String) -> Bool { text(k) == "none" }
    static func set(_ k: String, _ c: ColorSpec?) {
        switch c {
        case .some(.theme(let n, let m, let o)): set(k, "theme|\(n)|\(m)|\(o)")
        case .some(.rgb(let h)): set(k, "rgb|" + h)
        case .none: set(k, "none")
        }
    }

    // MARK: Текст

    static let steps = ["font", "size", "ink", "bold", "italic", "under"]
    static func forget() { steps.forEach { set($0, String?.none) } }
    /// Оформление новой надписи. Цвет, который сольётся с фоном слайда, не берётся
    static func dress(_ r: XNode, _ ctx: Ctx?) {
        if let s = text("size"), let v = Double(s) { RunEdit.size(v).apply(r, currentSize: 18) }
        if flag("bold", false) { r["b"] = "1" }
        if flag("italic", false) { r["i"] = "1" }
        if flag("under", false) { r["u"] = "sng" }
        if let c = color("ink") {
            var lost = false
            if let x = ctx, case .solid(let back) = x.background(), let q = x.color(in: XNode("x", [], [c.node])) { lost = abs(shade(q) - shade(back)) < 0.18 }
            if !lost { RunEdit.color(c).apply(r, currentSize: 18) }
        }
        if let f = text("font") { RunEdit.font(f).apply(r, currentSize: 18) }
    }
    static func shade(_ c: RGBA) -> Double { 0.3 * c.r + 0.59 * c.g + 0.11 * c.b }

    // MARK: Фигуры

    /// Новая фигура или линия выглядит как последняя, которую настраивали
    static func dress(shape n: XNode, _ ctx: Ctx?, line: Bool, open: Bool, plain: Bool) {
        guard let pr = n.first("spPr") else { return }
        let k = line ? "line." : "shape."
        let bare = isNone(k + "line")
        if !plain, bare || color(k + "line") != nil || text(k + "wide") != nil || text(k + "dash") != nil, !(line && bare) {
            let ln = pr.ensure("a:ln", before: ["effectLst", "effectDag", "scene3d", "sp3d", "extLst"])
            if let w = text(k + "wide").flatMap({ Double($0) }) { ln["w"] = String(emu(w)) }
            if bare { ln.kids.insert(XNode("a:noFill"), at: 0) } else if let c = color(k + "line") { ln.kids.insert(Snip.solid(c), at: 0) }
            if let d = text(k + "dash"), !bare { ln.insert(XNode("a:prstDash", [(k: "val", v: d)]), before: ["round", "bevel", "miter", "headEnd", "tailEnd", "extLst"]) }
        }
        guard !line, !open else { return }
        let empty = isNone("shape.fill") && !bare && !plain          // без заливки и без контура фигуры не было бы видно
        guard empty || color("shape.fill") != nil else { return }
        let c = color("shape.fill")
        pr.insert(empty ? XNode("a:noFill") : Snip.solid(c ?? .theme("accent1", mod: 100, off: 0)), before: ["ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst"])
        // Белые буквы на светлой фигуре не прочитать
        let light = empty || (c.flatMap { q in ctx?.color(in: XNode("x", [], [q.node])) }.map { shade($0) > 0.68 } ?? false)
        if light { n.at("style/fontRef/schemeClr")?["val"] = empty ? "tx1" : "dk1" }
    }
}

/// Ширина (или высота) области запоминается, когда её перетащили
struct Kept: ViewModifier {
    let key: String, low: CGFloat, usual: CGFloat, high: CGFloat, tall: Bool
    @State private var first: CGFloat
    init(_ key: String, _ low: CGFloat, _ usual: CGFloat, _ high: CGFloat, tall: Bool) {
        self.key = key; self.low = low; self.usual = usual; self.high = high; self.tall = tall
        _first = State(initialValue: min(high, max(low, CGFloat(Habit.number(key, Double(usual))))))
    }
    private func keep(_ z: CGSize) { let v = tall ? z.height : z.width; if v >= low { Habit.set(key, Double(v)) } }
    @ViewBuilder func body(content: Content) -> some View {
        let watch = GeometryReader { g in Color.clear.onChange(of: g.size) { keep($0) } }
        if tall { content.background(watch).frame(minHeight: low, idealHeight: first, maxHeight: high) } else { content.background(watch).frame(minWidth: low, idealWidth: first, maxWidth: high) }
    }
}
extension View {
    func kept(_ key: String, _ low: CGFloat, _ usual: CGFloat, _ high: CGFloat, tall: Bool = false) -> some View { modifier(Kept(key, low, usual, high, tall: tall)) }
}

extension Editor {
    /// Ничего не выбрано и не набирается: шрифт на ленте относится к будущему тексту
    var isFree: Bool { selection.isEmpty && canvas?.isEditing != true }

    func remember(_ r: RunEdit) {
        let free = isFree
        switch r {
        case .font(let f): Habit.set("font", f)
        case .clear: if free { Habit.forget() }
        case .bold(let v): if free { Habit.set("bold", v) }
        case .italic(let v): if free { Habit.set("italic", v) }
        case .underline(let v): if free { Habit.set("under", v) }
        default: break
        }
        // Размер и цвет берутся только у обычных надписей: заголовок в 44 пункта — не образец для следующей
        let i = selection.first, kids = spTree?.kids ?? []
        let own = free || (selection.count == 1 && kind == .text && i.map { $0 < kids.count && Ctx.ph(kids[$0]) == nil } == true)
        guard own else { return }
        switch r {
        case .size(let v): Habit.set("size", String(format: "%g", v))
        case .grow(let d):
            let now = Double((free ? Habit.text("size") ?? "18" : textState.size).replacingOccurrences(of: ",", with: ".")) ?? 18
            let next = !free ? now : (d > 0 ? RunEdit.steps.first { $0 > now + 0.01 } : RunEdit.steps.last { $0 < now - 0.01 }) ?? now
            Habit.set("size", String(format: "%g", next))
        case .color(let c):
            // Цвет ссылки — не образец для следующей надписи
            if !free, let b = canvas?.currentAttributes?[.pxRun] as? XBox, b.node.descend("hlinkClick") != nil { return }
            Habit.set("ink", c)
        default: break
        }
    }
    /// Заливка или контур выбранного запоминаются отдельно для фигур и для линий
    func remember(_ what: String, _ f: (String) -> Void) {
        let k = kind
        if k == .shape { f("shape." + what) } else if k == .line, what != "fill" { f("line." + what) }
    }
    /// Надпись в точке, сразу с курсором внутри
    func newText(at p: CGPoint) {
        let s = Double(Habit.text("size") ?? "") ?? 18
        addShape("text", Frame(x: Double(p.x) - 7.2, y: Double(p.y) - 3.6 - s * 0.6, w: 10, h: s * 1.2 + 7.2))
    }
}
