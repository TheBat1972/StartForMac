// Память о последних настройках. Хранится на этом Mac, действует во всех документах и после перезапуска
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

