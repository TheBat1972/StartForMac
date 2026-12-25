// Окно формулы: пишется прямо в крупной формуле, заготовки вставляются щелчком.
import AppKit
import SwiftUI

final class FormulaModel: ObservableObject {
    @Published private(set) var tick = 0
    @Published var alone: Bool
    private(set) var root: MRow, at: MRow, i: Int
    private(set) var mark: Int?                        // другой конец выделения в той же строке
    /// Выделенные знаки строки at
    var chosen: Range<Int>? { mark.flatMap { $0 == i ? nil : min($0, i)..<max($0, i) } }
    private var past: [[XNode]] = [], future: [[XNode]] = []
    init(_ r: MRow, alone a: Bool) { root = r; at = r; i = r.items.count; alone = a }
    var isEmpty: Bool { root.isBare }

    private func save() { past.append(OMML.write(root, nil)); if past.count > 200 { past.removeFirst() }; future = [] }
    private func load(_ l: [XNode]) { root = OMML.read(XNode("m:oMath", [], l)); at = root; i = root.items.count; mark = nil; tick += 1 }
    func undo() { guard let l = past.popLast() else { NSSound.beep(); return }; future.append(OMML.write(root, nil)); load(l) }
    func redo() { guard let l = future.popLast() else { NSSound.beep(); return }; past.append(OMML.write(root, nil)); load(l) }
    func go(_ r: MRow, _ k: Int, mark m: Int? = nil) { at = r; i = min(max(0, k), r.items.count); mark = m; tick += 1 }

    // MARK: Выделение и буфер

    func selectAll() { go(root, root.items.count, mark: 0) }
    func selectRow() { go(at, at.items.count, mark: 0) }
    /// ⇧ со стрелкой. На краю места выделяется вся конструкция снаружи
    func extend(_ d: Int) {
        let k = i + d
        if k >= 0, k <= at.items.count { go(at, k, mark: mark ?? i); return }
        guard let o = at.owner, let r = o.row, let n = r.items.firstIndex(where: { $0 === o }) else { return }
        if d > 0 { go(r, n + 1, mark: n) } else { go(r, n, mark: n + 1) }
    }
    private func chain(_ r: MRow, _ k: Int) -> [(row: MRow, lo: Int, hi: Int)] {
        var out = [(row: r, lo: k, hi: k)], x = r
        while let o = x.owner, let up = o.row, let n = up.items.firstIndex(where: { $0 === o }) { out.append((row: up, lo: n, hi: n + 1)); x = up }
        return out
    }
    /// От места до места. В разных частях конструкции — она берётся целиком
    func select(_ a: (row: MRow, stop: Int), _ b: (row: MRow, stop: Int)) {
        let p = chain(a.row, a.stop), q = chain(b.row, b.stop)
        for x in p {
            guard let y = q.first(where: { $0.row === x.row }) else { continue }
            if x.lo <= y.lo { go(x.row, max(x.hi, y.hi), mark: min(x.lo, y.lo)) } else { go(x.row, min(x.lo, y.lo), mark: max(x.hi, y.hi)) }
            return
        }
    }
    /// Выделенное вынимается из строки
    private func lift() -> [MItem] {
        guard let c = chosen else { return [] }
        let l = Array(at.items[c])
        at.items.removeSubrange(c)
        i = c.lowerBound; mark = nil
        return l
    }
    private static let clip = NSPasteboard.PasteboardType("ru.local.document.formula")
    /// Без выделения копируется вся формула
    func copy() {
        let l = chosen.map { Array(at.items[$0]) } ?? root.items
        guard !l.isEmpty else { NSSound.beep(); return }
        // Копия строится из записи: сами знаки остаются в своей строке
        let line = MRow()
        line.items = l
        var s = ""
        XNode("m:oMath", [], OMML.write(line, nil)).write(&s)
        let p = NSPasteboard.general
        p.clearContents()
        p.setString(s, forType: FormulaModel.clip)
        p.setString(MText.latex(line), forType: .string)
    }
    func cut() { guard chosen != nil else { NSSound.beep(); return }; copy(); erase() }
    func erase() { guard chosen != nil else { return }; save(); _ = lift(); go(at, i) }
    func clear() { save(); root = MRow(); go(root, 0) }

    // MARK: Вставка

    private func hole(_ r: MRow) -> MRow? { if r.isBare { return r }; for x in r.items { for s in x.slots { if let h = hole(s) { return h } } }; return nil }
    /// После вставки курсор встаёт в первое пустое место
    /// wrap: выделенное уходит внутрь заготовки — под корень, в числитель, в скобки
    func insert(_ l: [MItem], wrap: Bool = true) {
        guard !l.isEmpty else { return }
        save()
        let old = lift()
        at.insert(l, at: i)
        if wrap, !old.isEmpty, l.count == 1, let h = l[0].slots.lazy.compactMap({ self.hole($0) }).first { h.insert(old, at: 0) }
        for x in l { for s in x.slots { if let h = hole(s) { go(h, 0); return } } }
        go(at, i + l.count)
    }
    func insert(_ s: String) { insert(MText.parse(s).items) }
    func paste() {
        if let x = NSPasteboard.general.string(forType: FormulaModel.clip) { insert(OMML.read(XNode.make(x)).items, wrap: false); return }
        if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { insert(MText.parse(s).items, wrap: false) } else { NSSound.beep() }
    }

    private func sign(_ k: Int) -> Character? { k >= 0 && k < at.items.count && at.items[k].kind == .glyph ? at.items[k].text.first : nil }
    private static let stops = Set("+−±∓·×÷=<>≤≥≠≈≡→←⇒,;:")
    /// Сколько знаков слева становятся числителем или основанием степени
    private func operand(_ all: Bool) -> Int {
        var k = i
        if all { while k > 0 { if let c = sign(k - 1), FormulaModel.stops.contains(c) { break }; k -= 1 }; return i - k }
        while k > 0, let c = sign(k - 1), c.isNumber || ((c == "," || c == ".") && k < i) { k -= 1 }
        return k < i ? i - k : (i > 0 && !(sign(i - 1).map { FormulaModel.stops.contains($0) } ?? false) ? 1 : 0)
    }
    private func take(_ n: Int) -> MRow {
        let l = Array(at.items[(i - n)..<i])
        at.items.removeSubrange((i - n)..<i)
        i -= n
        return MRow(l)
    }
    private func swap(_ n: Int, _ t: String) { at.items.removeSubrange((i - n)..<i); i -= n; at.insert([.sign(t)], at: i); go(at, i + 1) }

    func type(_ c: Character) {
        switch c {
        case "^", "_":
            save()
            let up = c == "^", many = chosen.map { x -> Int in i = x.upperBound; mark = nil; return x.count }
            // К знаку, у которого уже есть индекс, добавляется степень, и наоборот
            if many == nil, i > 0, at.items[i - 1].kind == .script, up ? !at.items[i - 1].sup : !at.items[i - 1].sub {
                let old = at.items[i - 1], new = MRow()
                _ = take(1)
                at.insert([.script(old.slots[0], sub: up ? old.subRow : new, sup: up ? new : old.supRow)], at: i)
                go(new, 0); return
            }
            let base = take(many ?? operand(false)), x = MRow()
            at.insert([.script(base, sub: up ? nil : x, sup: up ? x : nil)], at: i)
            go(base.isBare ? base : x, 0)
        case "/":
            save()
            let many = chosen.map { x -> Int in i = x.upperBound; mark = nil; return x.count }
            let a = take(many ?? operand(true)), b = MRow()
            at.insert([.frac(a, b)], at: i)
            go(a.isBare ? a : b, 0)
        case "(", "[", "{":
            let d = MItem(.fence, String(c), [MRow()]); d.close = c == "(" ? ")" : (c == "[" ? "]" : "}")
            insert([d])
        case ")", "]", "}":
            if let o = at.owner, o.kind == .fence, o.close == String(c), let r = o.row, let k = r.items.firstIndex(where: { $0 === o }) { go(r, k + 1) } else { insert([.sign(String(c))]) }
        case " ": if chosen != nil { go(at, max(i, mark ?? i)) } else if !word() { leave() }
        case "=":
            if chosen == nil, let p = sign(i - 1), let t: String = ["<": "≤", ">": "≥", "!": "≠"][String(p)] { save(); swap(1, t) } else { insert([.sign("=")]) }
        case ">": if chosen == nil, sign(i - 1) == "−" { save(); swap(1, "→") } else { insert([.sign(">")]) }
        case "-": if chosen == nil, sign(i - 1) == "+" { save(); swap(1, "±") } else { insert([.sign("−")]) }
        case "*": insert([.sign("·")])
        case "'": insert([.sign("′")])
        default: insert([.sign(String(c))])
        }
    }
    /// Пробел после набранного слова: «alpha» становится α, «sqrt» — корнем, «sin» — функцией
    private func word() -> Bool {
        var k = i, t = ""
        while k > 0, let c = sign(k - 1), c.isASCII, c.isLetter { t = String(c) + t; k -= 1 }
        guard t.count > 1 else { return false }
        let slash = sign(k - 1) == "\\"
        var body = ""
        if MText.functions.contains(t) { body = "\\\(t){}" } else if let b = MText.big[t] { body = b.1 ? "\\\(t)_{}^{}{}" : "\\\(t){}" }
        else if MText.marks[t] != nil || ["bar", "sqrt", "overline"].contains(t) { body = "\\\(t){}" } else if t == "frac" { body = "\\frac{}{}" } else if MText.names[t] != nil { body = "\\" + t }
        guard !body.isEmpty else { return false }
        save()
        let n = i - k + (slash ? 1 : 0)
        _ = take(n)
        let l = MText.parse(body).items
        at.insert(l, at: i)
        for x in l { for s in x.slots { if let h = hole(s) { go(h, 0); return true } } }
        go(at, i + l.count)
        return true
    }

    // MARK: Удаление и ход

    func back() {
        if chosen != nil { erase(); return }
        if i > 0 {
            let x = at.items[i - 1]
            // Конструкция с содержимым сначала открывается, а не исчезает целиком
            if let s = x.slots.last(where: { !$0.isBare }) { go(s, s.items.count); return }
            save(); at.items.remove(at: i - 1); go(at, i - 1); return
        }
        guard let o = at.owner, let r = o.row, let k = r.items.firstIndex(where: { $0 === o }) else { return }
        save()
        // Из пустого места: конструкция уходит, а то, что в ней было, остаётся
        let l = o.slots.flatMap { $0.items }
        r.items.remove(at: k)
        r.insert(l, at: k)
        go(r, k)
    }
    func forward() { if chosen != nil { erase() } else if i < at.items.count { save(); at.items.remove(at: i); go(at, i) } else { right() } }
    func right() {
        if let c = chosen { go(at, c.upperBound); return }
        if i < at.items.count { if let s = at.items[i].slots.first { go(s, 0) } else { go(at, i + 1) }; return }
        guard let o = at.owner, let r = o.row, let k = r.items.firstIndex(where: { $0 === o }), let n = o.slots.firstIndex(where: { $0 === at }) else { return }
        if n + 1 < o.slots.count { go(o.slots[n + 1], 0) } else { go(r, k + 1) }
    }
    func left() {
        if let c = chosen { go(at, c.lowerBound); return }
        if i > 0 { if let s = at.items[i - 1].slots.last { go(s, s.items.count) } else { go(at, i - 1) }; return }
        guard let o = at.owner, let r = o.row, let k = r.items.firstIndex(where: { $0 === o }), let n = o.slots.firstIndex(where: { $0 === at }) else { return }
        if n > 0 { go(o.slots[n - 1], o.slots[n - 1].items.count) } else { go(r, k) }
    }
    /// Выход из места наружу, за конструкцию
    func leave() { if let o = at.owner, let r = o.row, let k = r.items.firstIndex(where: { $0 === o }) { go(r, k + 1) } }
    /// Tab: следующее пустое место, а если их нет — дальше
    func next() {
        var all: [MRow] = []
        func walk(_ r: MRow) { all.append(r); for x in r.items { x.slots.forEach(walk) } }
        walk(root)
        let here = all.firstIndex { $0 === at } ?? 0
        if let r = (all[(here + 1)...] + all[..<here]).first(where: { $0.isBare }) { go(r, 0) } else { leave() }
    }
}

final class FormulaCanvas: NSView {
    let m: FormulaModel
    private var box = MBox(), zero = CGPoint.zero, on = true, timer: Timer?, size: CGFloat = 34
    var enter: () -> Void = {}
    init(_ m: FormulaModel) { self.m = m; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in if let v = self { v.window?.makeFirstResponder(v) } }
        timer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { [weak self] _ in self?.on.toggle(); self?.needsDisplay = true }
    }
    func refresh() { on = true; needsDisplay = true }

    override func draw(_ d: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        // Длинная формула уменьшается, чтобы поместиться целиком
        size = 34
        while true {
            box = MLayout(ink: .black, holes: true).build(m.root, size, big: true)
            if size < 13 || (box.w < bounds.width - 40 && box.a + box.d < bounds.height - 20) { break }
            size *= 0.9
        }
        zero = CGPoint(x: max(20, (bounds.width - box.w) / 2), y: (bounds.height - box.a - box.d) / 2 + box.a)
        if m.root.isBare {
            let a = NSAttributedString(string: T("Щёлкните дробь, корень или интеграл выше — или просто печатайте, например x^2"), attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.gray]), z = a.size()
            a.draw(at: NSPoint(x: (bounds.width - z.width) / 2, y: bounds.height / 2 + 34))
        }
        box.rows(zero.x, zero.y) { b, x, y in
            guard b.row === m.at else { return }
            if m.at !== m.root { cg.setFillColor(NSColor(srgbRed: 0.35, green: 0.55, blue: 0.95, alpha: 0.10).cgColor); cg.fill(CGRect(x: x - 2, y: y - b.a - 2, width: b.w + 4, height: b.a + b.d + 4)) }
            if let c = m.chosen, c.upperBound < b.stops.count { cg.setFillColor(NSColor.selectedTextBackgroundColor.withAlphaComponent(0.75).cgColor); cg.fill(CGRect(x: x + b.stops[c.lowerBound] - 1, y: y - b.a - 2, width: b.stops[c.upperBound] - b.stops[c.lowerBound] + 2, height: b.a + b.d + 4)) }
            if on, m.chosen == nil, m.i < b.stops.count { cg.setFillColor(Tint.blueNS.cgColor); cg.fill(CGRect(x: x + b.stops[m.i] - 1, y: y - b.a - 1, width: 2, height: b.a + b.d + 2)) }
        }
        box.draw(cg, zero.x, zero.y, .black)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
    private var start: (row: MRow, stop: Int)?
    override func mouseDown(with ev: NSEvent) {
        window?.makeFirstResponder(self)
        if ev.clickCount == 2 { start = nil; m.selectRow(); return }
        if ev.clickCount > 2 { start = nil; m.selectAll(); return }
        guard let b = spot(ev) else { return }
        if ev.modifierFlags.contains(.shift) { let a = (row: m.at, stop: m.mark ?? m.i); start = a; m.select(a, b) } else { start = b; m.go(b.row, b.stop) }
    }
    override func mouseDragged(with ev: NSEvent) { if let a = start, let b = spot(ev) { m.select(a, b) } }
    override func menu(for ev: NSEvent) -> NSMenu? {
        let n = NSMenu(), m = self.m
        if m.chosen != nil { n.addItem(ActionItem(T("Вырезать"), key: "x") { m.cut() }) }
        n.addItem(ActionItem(T("Копировать"), key: "c") { m.copy() })
        n.addItem(ActionItem(T("Вставить"), key: "v") { m.paste() })
        n.addItem(ActionItem(T("Выделить всё"), key: "a") { m.selectAll() })
        return n
    }
    @objc func copy(_ s: Any?) { m.copy() }
    @objc func cut(_ s: Any?) { m.cut() }
    @objc func paste(_ s: Any?) { m.paste() }
    @objc override func selectAll(_ s: Any?) { m.selectAll() }
    /// Место курсора под мышью
    private func spot(_ ev: NSEvent) -> (row: MRow, stop: Int)? {
        let p = convert(ev.locationInWindow, from: nil)
        var best: (row: MRow, stop: Int)?
        box.rows(zero.x, zero.y) { b, x, y in
            guard let r = b.row, r === m.root || CGRect(x: x - 3, y: y - b.a - 3, width: b.w + 6, height: b.a + b.d + 6).contains(p) else { return }
            best = (row: r, stop: b.stops.indices.min { abs(x + b.stops[$0] - p.x) < abs(x + b.stops[$1] - p.x) } ?? 0)
        }
        return best
    }
    /// Вверх и вниз: ближайшая строка в эту сторону
    private func jump(_ way: CGFloat) {
        var here = CGPoint.zero, list: [(row: MRow, stop: Int, d: CGFloat)] = []
        box.rows(zero.x, zero.y) { b, x, y in if b.row === m.at, m.i < b.stops.count { here = CGPoint(x: x + b.stops[m.i], y: y - (b.a - b.d) / 2) } }
        box.rows(zero.x, zero.y) { b, x, y in
            guard let r = b.row, r !== m.at else { return }
            let c = y - (b.a - b.d) / 2, dy = (c - here.y) * way
            guard dy > 2 else { return }
            let k = b.stops.indices.min { abs(x + b.stops[$0] - here.x) < abs(x + b.stops[$1] - here.x) } ?? 0
            list.append((row: r, stop: k, d: dy + abs(x + b.stops[k] - here.x) * 2))
        }
        if let b = list.min(by: { $0.d < $1.d }) { m.go(b.row, b.stop) }
    }
    override func keyDown(with ev: NSEvent) {
        if ev.modifierFlags.contains(.command) { super.keyDown(with: ev); return }
        let wide = ev.modifierFlags.contains(.shift)
        switch ev.keyCode {
        case 123: if wide { m.extend(-1) } else { m.left() }
        case 124: if wide { m.extend(1) } else { m.right() }
        case 125: jump(1)
        case 126: jump(-1)
        case 51: m.back()
        case 117: m.forward()
        case 48: m.next()
        case 36, 76: enter()
        case 115: m.go(m.at, 0, mark: wide ? m.mark ?? m.i : nil)
        case 119: m.go(m.at, m.at.items.count, mark: wide ? m.mark ?? m.i : nil)
        case 53: super.keyDown(with: ev)
        default: for c in ev.characters ?? "" where !c.unicodeScalars.contains(where: { $0.value < 32 || ($0.value >= 0xF700 && $0.value <= 0xF8FF) }) { m.type(c) }
        }
    }
    override func performKeyEquivalent(with ev: NSEvent) -> Bool {
        guard window?.firstResponder === self, ev.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: ev) }
        // Коды клавиш, а не буквы: в русской раскладке буквы другие
        switch ev.keyCode {
        case 6: if ev.modifierFlags.contains(.shift) { m.redo() } else { m.undo() }; return true
        case 0: m.selectAll(); return true
        case 7: m.cut(); return true
        case 8: m.copy(); return true
        case 9: m.paste(); return true
        default: return super.performKeyEquivalent(with: ev)
        }
    }
}
private struct FormulaHost: NSViewRepresentable {
    @ObservedObject var m: FormulaModel
    let enter: () -> Void
    func makeNSView(context: Context) -> FormulaCanvas { let v = FormulaCanvas(m); v.enter = enter; return v }
    func updateNSView(_ v: FormulaCanvas, context: Context) { v.enter = enter; v.refresh() }
}

/// Заготовка, нарисованная той же формулой, что вставится
private struct FormulaTile: View {
    let code: String, w: CGFloat, h: CGFloat, size: CGFloat
    private static var made: [String: NSImage] = [:]
    @Environment(\.colorScheme) private var scheme
    private var image: NSImage {
        let k = "\(code)|\(size)|\(scheme == .dark)"
        if let i = FormulaTile.made[k] { return i }
        let i = Formula.image(MText.parse(code), size, big: true, holes: true, ink: scheme == .dark ? NSColor(white: 0.95, alpha: 1) : .black).image
        FormulaTile.made[k] = i
        return i
    }
    var body: some View {
        let i = image, k = min(1, (w - 8) / i.size.width, (h - 6) / i.size.height)
        Image(nsImage: i).resizable().interpolation(.high).frame(width: i.size.width * k, height: i.size.height * k).frame(width: w, height: h)
    }
}

struct FormulaView: View {
    @ObservedObject var m: FormulaModel
    let done: () -> Void, cancel: () -> Void
    @State private var tab = Habit.text("formula.tab") ?? "Основное"

    /// Подписи заготовок
    private static let names: [String: String] = [
        #"\frac{}{}"#: "Дробь",
        #"^{}"#: "Степень",
        #"_{}"#: "Индекс",
        #"_{}^{}"#: "Индекс и степень",
        #"\sqrt{}"#: "Корень",
        #"\sqrt[]{}"#: "Корень степени n",
        #"\left(\right)"#: "Скобки",
        #"\left[\right]"#: "Квадратные",
        #"\left|\right|"#: "Модуль",
        #"\left\{\right\}"#: "Фигурные",
        #"\cases{\\}"#: "Система",
        #"\binom{}{}"#: "Сочетания",
        #"\sum{}"#: "Сумма",
        #"\sum_{}{}"#: "Сумма по",
        #"\sum_{}^{}{}"#: "Сумма от и до",
        #"\prod_{}^{}{}"#: "Произведение",
        #"\int{}"#: "Интеграл",
        #"\int_{}^{}{}"#: "Определённый",
        #"\iint{}"#: "Двойной",
        #"\iiint{}"#: "Тройной",
        #"\oint{}"#: "По контуру",
        #"\lim_{\to}{}"#: "Предел",
        #"\bigcup_{}{}"#: "Объединение",
        #"\bigcap_{}{}"#: "Пересечение",
        #"\matrix{&\\&}"#: "Без скобок",
        #"\pmatrix{&\\&}"#: "Матрица 2×2",
        #"\bmatrix{&\\&}"#: "В квадратных",
        #"\vmatrix{&\\&}"#: "Определитель 2×2",
        #"\pmatrix{&&\\&&\\&&}"#: "Матрица 3×3",
        #"\vmatrix{&&\\&&\\&&}"#: "Определитель 3×3",
        #"\pmatrix{\\}"#: "Столбец",
        #"\cases{\\\\}"#: "Система из трёх",
        #"\cases{&\\&}"#: "Условия",
        #"\vec{}"#: "Вектор",
        #"\hat{}"#: "Крышка",
        #"\bar{}"#: "Среднее",
        #"\tilde{}"#: "Тильда",
        #"\dot{}"#: "Производная",
        #"\ddot{}"#: "Вторая произв.",
        #"\underline{}"#: "Черта снизу",
        #"\overbrace{}"#: "Скобка сверху",
        #"\underbrace{}"#: "Скобка снизу",
    ]
    private struct Page { let name: String, icon: String, tint: Color, wide: CGFloat, codes: [String], signs: Bool }
    private static func signs(_ s: String) -> [String] { s.map { String($0) }.filter { $0 != " " } }
    private static let pages: [Page] = [
        Page(name: "Основное", icon: "x.squareroot", tint: Tint.blue, wide: 78, codes: [#"\frac{}{}"#, "^{}", "_{}", "_{}^{}", #"\sqrt{}"#, #"\sqrt[]{}"#, #"\left(\right)"#, #"\left[\right]"#, #"\left|\right|"#, #"\left\{\right\}"#, #"\cases{\\}"#, #"\binom{}{}"#], signs: false),
        Page(name: "Суммы и интегралы", icon: "sum", tint: Tint.violet, wide: 78, codes: [#"\sum{}"#, #"\sum_{}{}"#, #"\sum_{}^{}{}"#, #"\prod_{}^{}{}"#, #"\int{}"#, #"\int_{}^{}{}"#, #"\iint{}"#, #"\iiint{}"#, #"\oint{}"#, #"\lim_{\to}{}"#, #"\bigcup_{}{}"#, #"\bigcap_{}{}"#], signs: false),
        Page(name: "Функции", icon: "function", tint: Tint.teal, wide: 78, codes: [#"\sin{}"#, #"\cos{}"#, #"\tg{}"#, #"\ctg{}"#, #"\arcsin{}"#, #"\arccos{}"#, #"\arctg{}"#, #"\ln{}"#, #"\lg{}"#, #"\log_{}{}"#, #"\exp{}"#, #"\min_{}{}"#, #"\max_{}{}"#, #"\sin^{2}{}"#], signs: false),
        Page(name: "Матрицы", icon: "tablecells", tint: Tint.green, wide: 104, codes: [#"\matrix{&\\&}"#, #"\pmatrix{&\\&}"#, #"\bmatrix{&\\&}"#, #"\vmatrix{&\\&}"#, #"\pmatrix{&&\\&&\\&&}"#, #"\vmatrix{&&\\&&\\&&}"#, #"\pmatrix{\\}"#, #"\cases{\\\\}"#, #"\cases{&\\&}"#], signs: false),
        Page(name: "Над и под", icon: "arrow.up.and.line.horizontal.and.arrow.down", tint: Tint.orange, wide: 78, codes: [#"\vec{}"#, #"\hat{}"#, #"\bar{}"#, #"\tilde{}"#, #"\dot{}"#, #"\ddot{}"#, #"\underline{}"#, #"\overbrace{}"#, #"\underbrace{}"#], signs: false),
        Page(name: "Знаки", icon: "plusminus", tint: Tint.pink, wide: 40, codes: signs("+ − ± ∓ × · ÷ = ≠ ≈ ≡ ∼ ≅ ∝ < > ≤ ≥ ≪ ≫ ∞ ∂ ∇ ° ′ ∠ △ ⊥ ∥ ∀ ∃ ∄ ∈ ∉ ∋ ⊂ ⊃ ⊆ ⊇ ∪ ∩ ∅ ∖ ∧ ∨ ¬ ⊕ ⊗ → ← ↑ ↓ ↔ ⇒ ⇐ ⇔ ↦ ∴ ∵ … ⋯ ⋮ ⋱ ℝ ℕ ℤ ℚ ℂ ℏ ℓ"), signs: true),
        Page(name: "Греческие", icon: "textformat.alt", tint: Tint.steel, wide: 40, codes: signs("α β γ δ ε ζ η θ ϑ ι κ λ μ ν ξ π ρ σ ς τ υ φ ϕ χ ψ ω Γ Δ Θ Λ Ξ Π Σ Φ Ψ Ω"), signs: true),
        Page(name: "Готовые", icon: "star.fill", tint: Tint.orange, wide: 236, codes: [#"x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}"#, "a^2+b^2=c^2", "S=π r^2", #"\left(a+b\right)^2=a^2+2ab+b^2"#, "E=mc^2", #"\sin^{2}{α}+\cos^{2}{α}=1"#, #"\left(x+a\right)^n=\sum_{k=0}^{n}{\binom{n}{k}x^k a^{n-k}}"#, #"e^x=\sum_{n=0}^{∞}{\frac{x^n}{n!}}"#, #"\int_{a}^{b}{f\left(x\right)dx}=F\left(b\right)-F\left(a\right)"#, #"\lim_{n\to∞}{\left(1+\frac{1}{n}\right)^n}=e"#, #"f\left(x\right)=\frac{1}{σ\sqrt{2π}}e^{-\frac{\left(x-μ\right)^2}{2σ^2}}"#, #"\bar{x}=\frac{1}{n}\sum_{i=1}^{n}{x_i}"#, #"\cases{x+y=5\\x-y=1}"#, #"\vec{F}=m\vec{a}"#, #"P\left(A|B\right)=\frac{P\left(B|A\right)P\left(A\right)}{P\left(B\right)}"#], signs: false)]

    var body: some View {
        let p = FormulaView.pages.first { $0.name == tab } ?? FormulaView.pages[0]
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Sym("function").font(.system(size: 19)).foregroundColor(Tint.blue)
                Text(T("Формула")).font(.system(size: 15, weight: .bold))
                Spacer()
                Small(icon: "arrow.uturn.backward", help: T("Отменить")) { m.undo() }
                Small(icon: "arrow.uturn.forward", help: T("Вернуть")) { m.redo() }
                Small(icon: "scissors", help: T("Вырезать"), tint: Tint.blue) { m.cut() }
                Small(icon: "doc.on.doc", help: T("Копировать"), tint: Tint.blue) { m.copy() }
                Button { m.paste() } label: { Label(T("Вставить"), systemImage: "doc.on.clipboard") }.help(T("Формула в записи LaTeX из буфера обмена, например \\frac{a}{b}"))
                Button { m.clear() } label: { Label(T("Очистить"), systemImage: "eraser") }.disabled(m.isEmpty)
            }
            HStack(spacing: 3) {
                ForEach(FormulaView.pages.map { $0.name }, id: \.self) { n in
                    let q = FormulaView.pages.first { $0.name == n }!, on = p.name == n
                    Button { tab = n; Habit.set("formula.tab", n as String?) } label: {
                        HStack(spacing: 5) { Sym(q.icon).foregroundColor(on ? .white : q.tint).font(.system(size: 11)); Text(T(n)).font(.system(size: 11.5, weight: on ? .semibold : .regular)).foregroundColor(on ? .white : .primary) }
                            .padding(.horizontal, 9).frame(height: 26).background(RoundedRectangle(cornerRadius: 7).fill(on ? q.tint : q.tint.opacity(0.10))).fixedSize()
                    }.buttonStyle(.plain)
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: p.wide), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(p.codes, id: \.self) { c in
                        Button { m.insert(c) } label: {
                            VStack(spacing: 0) {
                                FormulaTile(code: c, w: p.wide, h: p.signs ? 36 : 54, size: p.signs ? 19 : (p.wide > 200 ? 15 : 17))
                                if let n = FormulaView.names[c] { Text(T(n)).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8).frame(width: p.wide - 6, height: 16) }
                            }
                        }
                            .buttonStyle(RibbonButton(tint: p.tint)).background(RoundedRectangle(cornerRadius: 6).fill(Theme.card))
                    }
                }.padding(2)
            }.frame(maxHeight: .infinity)
            FormulaHost(m: m, enter: { if !m.isEmpty { done() } }).frame(height: 170).background(RoundedRectangle(cornerRadius: 10).fill(Color.white)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line)).clipShape(RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 12) {
                Picker("", selection: $m.alone) { Text(T("В строке текста")).tag(false); Text(T("Отдельной строкой")).tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 290)
                Text(T("/ — дробь, ^ — степень, _ — индекс, Tab — следующее место. Слова alpha, sqrt, sin и пробел превращаются в знаки")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction).disabled(m.isEmpty)
            }
        }.padding(16).frame(width: 880, height: 580).background(Theme.bar)
    }
}

extension OBox { var formula: Bool { node.local == "oMath" || node.local == "oMathPara" } }
extension Formula {
    /// Та же формула буквами другого размера
    static func resized(_ n0: XNode, _ size: Double) -> XNode {
        let n = n0.copy(), s = String(Int((size * 2).rounded()))
        func set(_ p: XNode) { for k in ["sz", "szCs"] { p.set(W(k, s), k, Order.run) } }
        n.walk { x in
            if x.name.hasPrefix("m:"), x.local == "r", !x.kids.contains(where: { $0.name == "w:rPr" }) {
                let p = XNode("w:rPr", [], [XNode("w:rFonts", [(k: "w:ascii", v: "Cambria Math"), (k: "w:hAnsi", v: "Cambria Math")])])
                x.kids.insert(p, at: x.kids.first?.name == "m:rPr" ? 1 : 0)
            }
            if x.name == "w:rPr" { set(x) }
        }
        return n
    }
}
extension Editor {
    /// Место формулы на листе — для рамки с ручками
    var formulaSpot: (view: NSTextView, rect: NSRect, image: NSImage?)? {
        guard formula != nil, let l = pane?.layoutManager as? PageLayout, let v = l.view(sel.location), let a: NSTextAttachment = store.at(.attachment, sel.location) else { return nil }
        let g = l.glyphIndexForCharacter(at: sel.location), line = l.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), p = l.location(forGlyphAt: g), z = a.bounds.size
        return (view: v, rect: NSRect(x: line.minX + p.x, y: line.minY + p.y - z.height - a.bounds.minY, width: z.width, height: z.height), image: a.image)
    }
    /// Формулу, стоящую отдельной строкой, тянут мышью: она встаёт слева, посередине или справа — что ближе к руке
    func slideFormula(_ ev: NSEvent) {
        guard let s = formulaSpot, let w = s.view.window, let l = pane?.layoutManager, formulaSide(sel.location) != nil else { return }
        let g = l.glyphIndexForCharacter(at: sel.location), line = l.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let half = s.rect.width / 2, start = s.view.convert(ev.locationInWindow, from: nil)
        let stops: [(side: String, x: CGFloat)] = [(side: "left", x: line.minX + half), (side: "center", x: line.midX), (side: "right", x: line.maxX - half)]
        var moved = false
        while let e = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp { break }
            let q = s.view.convert(e.locationInWindow, from: nil)
            if !moved, abs(q.x - start.x) < 5 { continue }
            moved = true
            NSCursor.closedHand.set()
            let x = s.rect.midX + q.x - start.x
            guard let to = stops.min(by: { abs($0.x - x) < abs($1.x - x) })?.side, to != formulaSide(sel.location) else { continue }
            align(to)
            w.displayIfNeeded()
        }
        if moved { NSCursor.arrow.set(); frame.placeSoon() }
    }
    var formulaSize: Double { (mathSpot?.box.math ?? formula?.node).flatMap { Formula.size($0) } ?? Double(state.size) ?? 12 }
    /// Все выделенные формулы получают новый размер букв
    func sizeFormulas(_ v: Double, _ r: NSRange) {
        guard r.length > 0, NSMaxRange(r) <= store.length else { return }
        var jobs: [(at: Int, node: XNode)] = []
        store.enumerateAttribute(.dxObj, in: r) { x, q, _ in if let o = x as? OBox, o.formula { jobs.append((at: q.location, node: o.node)) } }
        for j in jobs {
            var a = store.attributes(at: j.at, effectiveRange: nil)
            let n = Formula.resized(j.node, v)
            a[.dxObj] = OBox(n); a[.attachment] = Formula.attachment(n, v)
            replace(NSRange(location: j.at, length: 1), NSAttributedString(string: "\u{FFFC}", attributes: a), "Размер формулы")
        }
        if !jobs.isEmpty { pane?.setSelectedRange(r); update(); frame.placeSoon() }
    }
    /// Выбранная в тексте формула
    var formula: OBox? { guard picked == nil, sel.length == 1, let o: OBox = store.at(.dxObj, sel.location), o.formula else { return nil }; return o }

    func editFormula() {
        let far = mathSpot
        if far?.place.locked == true { NSSound.beep(); return }
        if far == nil, wholeNote { unpick() }
        guard let win = pane?.window ?? scroll?.window else { return }
        let old = far?.box.math ?? formula?.node, size = old.flatMap { Formula.size($0) } ?? Double(state.size.replacingOccurrences(of: ",", with: ".")) ?? 12, place = sel
        let m = FormulaModel(old.map { Formula.root($0) } ?? MRow(), alone: old.map { Formula.alone($0) } ?? Habit.flag("formula.alone", false))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 580), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: FormulaView(m: m, done: { [weak self] in
            close()
            guard let e = self, !m.isEmpty else { return }
            if let f = far {
                // Пока окно было открыто, объект мог получить новое место
                guard let s = e.pages.spots.first(where: { $0.box.uid == f.box.uid }) else { return }
                e.reshape(s, OMML.node(m.root, Int((size * 2).rounded()), alone: true), size, nil, "Формула")
                return
            }
            if old == nil { Habit.set("formula.alone", m.alone) }
            e.pane?.setSelectedRange(place)
            e.putFormula(m.root, size, m.alone)
        }, cancel: { close() }))
        win.beginSheet(w)
    }
    private func putFormula(_ r: MRow, _ size: Double, _ alone: Bool) {
        let n = OMML.node(r, Int((size * 2).rounded()), alone: alone)
        // Сторона, выбранная раньше, после правки та же
        if alone, let k = formula?.node.first("oMathParaPr") { n.kids.insert(k.copy(), at: 0) }
        let s = piece("\u{FFFC}", [.dxObj: OBox(n), .attachment: Formula.attachment(n, size)])
        let p = store.par(sel.location), out = NSMutableAttributedString()
        // Отдельная формула стоит в своём абзаце
        if alone, sel.location > p.location { out.append(piece("\n")) }
        let at = sel.location + out.length
        out.append(s)
        if alone, NSMaxRange(sel) < NSMaxRange(p) - 1 { out.append(piece("\n")) }
        put(out, "Формула")
        pane?.setSelectedRange(NSRange(location: at + 1, length: 0))
        update()
    }
}
