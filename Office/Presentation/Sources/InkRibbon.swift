// Вкладка «Рисование»: перья нарисованы такими, какие они есть, а не значками.
import AppKit
import SwiftUI

/// Перо: корпус, конус и кончик своего цвета
struct PenIcon: View {
    let brush: InkBrush
    var body: some View {
        Canvas { ctx, z in
            let w = z.width, h = z.height, wide: CGFloat = brush.look == .marker ? 0.40 : 0.30
            let l = w / 2 - w * wide, r = w / 2 + w * wide, body = h * 0.56, cone = h * 0.84
            let edge = GraphicsContext.Shading.color(Color(white: 0.28))
            func fill(_ p: Path) { ctx.withCGContext { Ink.paint($0, p.cgPath, solid) } }
            // Кончик
            var tip = Path()
            if brush.look == .marker { tip.addLines([CGPoint(x: w * 0.34, y: cone - 2), CGPoint(x: w * 0.66, y: cone - 2), CGPoint(x: w * 0.66, y: h * 0.92), CGPoint(x: w * 0.34, y: h)]) }
            else { tip.move(to: CGPoint(x: w * 0.40, y: cone - 2)); tip.addLine(to: CGPoint(x: w * 0.60, y: cone - 2)); tip.addQuadCurve(to: CGPoint(x: w * 0.5, y: h), control: CGPoint(x: w * 0.57, y: h * 0.95)); tip.addQuadCurve(to: CGPoint(x: w * 0.40, y: cone - 2), control: CGPoint(x: w * 0.43, y: h * 0.95)) }
            tip.closeSubpath()
            fill(tip); ctx.stroke(tip, with: edge, lineWidth: 0.9)
            // Конус
            let wood: [Color] = brush.look == .pencil ? [Color(red: 0.96, green: 0.84, blue: 0.66), Color(red: 0.86, green: 0.70, blue: 0.48)] : [Color.white, Color(white: 0.84)]
            let shine: [Color] = [Color.white.opacity(0.32), Color.white.opacity(0), Color.black.opacity(0.22)]
            var c = Path()
            c.move(to: CGPoint(x: l, y: body)); c.addLine(to: CGPoint(x: r, y: body))
            if brush.look == .marker { c.addLine(to: CGPoint(x: w * 0.68, y: cone)); c.addLine(to: CGPoint(x: w * 0.32, y: cone)) }
            else { c.addLine(to: CGPoint(x: w * 0.61, y: cone)); c.addLine(to: CGPoint(x: w * 0.39, y: cone)) }
            c.closeSubpath()
            ctx.fill(c, with: .linearGradient(Gradient(colors: wood), startPoint: CGPoint(x: l, y: 0), endPoint: CGPoint(x: r, y: 0)))
            ctx.stroke(c, with: edge, lineWidth: 0.9)
            // Корпус
            var b = Path()
            b.move(to: CGPoint(x: l, y: 0)); b.addLine(to: CGPoint(x: r, y: 0)); b.addLine(to: CGPoint(x: r, y: body))
            if brush.look == .pencil { b.addLine(to: CGPoint(x: w * 0.62, y: body + 4)); b.addLine(to: CGPoint(x: w * 0.5, y: body)); b.addLine(to: CGPoint(x: w * 0.38, y: body + 4)) }
            b.addLine(to: CGPoint(x: l, y: body)); b.closeSubpath()
            fill(b)
            ctx.fill(b, with: .linearGradient(Gradient(colors: shine), startPoint: CGPoint(x: l, y: 0), endPoint: CGPoint(x: r, y: 0)))
            ctx.stroke(b, with: edge, lineWidth: 0.9)
        }
    }
    /// На значке цвет плотный, без зерна и прозрачности
    private var solid: InkBrush { var b = brush; b.alpha = 1; if !b.look.own { b.look = .pen }; return b }
}

/// Росчерк этим пером
struct InkSample: View {
    let brush: InkBrush
    var body: some View {
        Canvas { ctx, z in
            var p: [InkPoint] = []
            for i in 0...60 {
                let t = Double(i) / 60, x = 16 + (Double(z.width) - 32) * t
                p.append(InkPoint(P(x, Double(z.height) / 2 - sin(t * 2.2 * .pi) * Double(z.height) * 0.24)))
            }
            let path = Ink.outline(InkTrace(pts: p, brush: brush))
            ctx.withCGContext { Ink.paint($0, path, brush, alone: brush.look != .marker) }
        }.background(RoundedRectangle(cornerRadius: 7).fill(Color.white)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.line)).clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

/// Настройка пера или уже нарисованного: вид, цвет, толщина
struct BrushPanel: View {
    @Binding var brush: InkBrush
    var remove: (() -> Void)?
    static let colors = ["000000", "555B63", "9AA1AB", "FFFFFF", "7B4A2B", "C0182B", "E02B20", "F2711C", "F7A61B", "FFF200", "B5E61D", "2FB457", "0B7A3B", "12A5A5", "2FC4F0", "1F6FEB", "1B3A8C", "6B3FD4", "A33BC2", "EC3F8C", "FF9AC1"]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InkSample(brush: brush).frame(width: 268, height: 62)
            HStack(spacing: 2) {
                ForEach(InkBrush.Look.allCases, id: \.self) { k in
                    Button { set(k) } label: { PenIcon(brush: like(k)).frame(width: 24, height: 38).padding(.horizontal, 6).padding(.vertical, 4) }
                        .buttonStyle(RibbonButton(on: brush.look == k, tint: Tint.violet)).help(T(k.title))
                }
            }
            if !brush.look.own {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 8), count: 7), alignment: .leading, spacing: 8) {
                    ForEach(BrushPanel.colors, id: \.self) { h in
                        Button { brush.hex = h } label: {
                            Circle().fill(Color(nsColor: (RGBA(hex: h) ?? .black).ns)).frame(width: 24, height: 24).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.75))
                                .padding(3).overlay(Circle().stroke(Theme.accent, lineWidth: brush.hex == h ? 2.5 : 0))
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 8) {
                Circle().fill(Color.secondary).frame(width: 4, height: 4)
                // Шкала неравномерная: тонкие перья настраиваются точнее
                Slider(value: Binding(get: { log2(brush.width) }, set: { brush.width = (pow(2, $0) * 4).rounded() / 4 }), in: -1...5.6).controlSize(.small)
                Circle().fill(Color.secondary).frame(width: 13, height: 13)
                Text(String(format: brush.width.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f " : "%.2g ", brush.width) + T("пт")).font(.system(size: 11.5).monospacedDigit()).frame(width: 46, alignment: .trailing)
            }
            if let r = remove {
                Rectangle().fill(Theme.line).frame(height: 1)
                Small(icon: "trash", help: T("Убрать перо"), text: T("Убрать перо"), tint: Tint.red, action: r)
            }
        }.padding(14).frame(width: 296)
    }
    private func like(_ k: InkBrush.Look) -> InkBrush { var b = brush; b.look = k; return b }
    private func set(_ k: InkBrush.Look) {
        // Маркер широкий, остальные тонкие: при смене вида толщина становится обычной для него
        if k == .marker, brush.look != .marker { brush.width = 18; if brush.hex == "000000" { brush.hex = "FFF200" } } else if brush.look == .marker, k != .marker { brush.width = k.own ? 6 : 2.5 }
        brush.look = k
    }
}

struct DrawTab: View {
    @ObservedObject var e: Editor
    @ObservedObject private var box = InkBox.shared
    @State private var open: Int?
    @State private var adding = false
    init(e: Editor) { self.e = e }

    private func use(_ t: String?) { e.commit(); e.selection = []; e.tool = e.tool == t ? nil : t; e.canvas?.takeFocus() }

    var body: some View {
        Group2(title: T("Инструменты")) {
            Big(icon: "cursorarrow", title: T("Выделение"), tint: Tint.blue, on: e.tool == nil) { e.commit(); e.tool = nil; e.canvas?.takeFocus() }
            Big(icon: "lasso", title: T("Лассо"), tint: Tint.violet, on: e.tool == InkHand.lasso) { use(InkHand.lasso) }
            Big(icon: "eraser.fill", title: T("Ластик"), tint: Tint.pink, on: e.tool == InkHand.rub) { use(InkHand.rub) }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "scribble", help: T("Ластик убирает линию целиком"), on: box.whole, text: T("Целиком"), tint: Tint.pink) { box.whole = true; e.tool = InkHand.rub }
                Small(icon: "scissors", help: T("Ластик стирает только то, чего коснулся"), on: !box.whole, text: T("Частями"), tint: Tint.pink) { box.whole = false; e.tool = InkHand.rub }
                HStack(spacing: 3) {
                    ForEach([7.0, 14.0, 30.0], id: \.self) { s in
                        Button { box.rubber = s; box.whole = false; e.tool = InkHand.rub } label: { Circle().fill(Tint.pink).frame(width: 4 + CGFloat(s) / 3, height: 4 + CGFloat(s) / 3).frame(width: 25, height: 20) }
                            .buttonStyle(RibbonButton(on: !box.whole && box.rubber == s, tint: Tint.pink)).help(T("Размер ластика"))
                    }
                }
            }
        }
        Group2(title: T("Перья")) {
            ForEach(box.pens.indices, id: \.self) { i in pen(i) }
            Big(icon: "plus", title: T("Добавить перо"), tint: Tint.green) { adding = true }
                .popover(isPresented: $adding, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(InkBrush.Look.allCases, id: \.self) { k in
                            DropRow(title: T(k.title), tint: Tint.violet, action: { add(k) }) { PenIcon(brush: fresh(k)).frame(width: 20, height: 32) }
                        }
                    }.padding(8)
                }
        }
        Group2(title: T("Преобразовать")) {
            Big(icon: "square.on.circle", title: T("В фигуру"), tint: Tint.green, on: box.shapes) {
                // Есть выбранный рисунок — превращаем его, нет — фигурой становится всё, что нарисуют дальше
                if !e.selection.isEmpty, !e.inks.isEmpty { e.inkToShape() } else { box.shapes.toggle(); if box.shapes { e.selection = []; e.tool = InkHand.pen; e.canvas?.takeFocus() } }
            }
            Big(icon: "character.cursor.ibeam", title: T("В текст"), tint: Tint.blue) { e.commit(); e.tool = nil; e.inkToText() }.disabled(e.inks.isEmpty)
        }
        Group2(title: T("Трекпад")) {
            Big(icon: "hand.draw.fill", title: T("Рисовать пальцем"), tint: Tint.orange, on: box.pad) { box.pad.toggle(); if box.pad { e.commit(); e.selection = []; e.tool = InkHand.pen; e.canvas?.takeFocus() } }
        }
        if e.kind == .ink { InkPicked(e: e) }
    }

    @ViewBuilder private func pen(_ i: Int) -> some View {
        if box.pens.indices.contains(i) {
            let on = e.tool == InkHand.pen && box.now == i
            Button {
                if on { open = i; return }       // второй щелчок по выбранному перу открывает его настройку
                box.now = i
                e.commit(); e.selection = []; e.tool = InkHand.pen
                e.canvas?.takeFocus()
            } label: {
                VStack(spacing: 2) {
                    PenIcon(brush: box.pens[i]).frame(width: 30, height: 52).offset(y: on ? 0 : -7)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.secondary).opacity(on ? 1 : 0).frame(height: 8)
                }.frame(width: 38, height: 66).clipped()
            }
            .buttonStyle(RibbonButton(on: on, tint: Tint.violet))
            .help(T(box.pens[i].look.title) + ". " + T("Щёлкните ещё раз, чтобы настроить"))
            .popover(isPresented: Binding(get: { open == i }, set: { if !$0, open == i { open = nil } }), arrowEdge: .bottom) {
                BrushPanel(brush: Binding(get: { box.pens.indices.contains(i) ? box.pens[i] : InkBrush() }, set: { if box.pens.indices.contains(i) { box.pens[i] = $0 } }),
                           remove: box.pens.count > 1 ? { drop(i) } : nil)
            }
        }
    }

    private func drop(_ i: Int) {
        open = nil
        DispatchQueue.main.async {
            guard box.pens.count > 1, box.pens.indices.contains(i) else { return }
            box.pens.remove(at: i)
            box.now = min(box.now, box.pens.count - 1)
        }
    }
    private func fresh(_ k: InkBrush.Look) -> InkBrush {
        switch k {
        case .pen: return InkBrush(look: k, hex: "1F6FEB", width: 2.5)
        case .pencil: return InkBrush(look: k, hex: "555B63", width: 3)
        case .marker: return InkBrush(look: k, hex: "B5E61D", width: 18)
        default: return InkBrush(look: k, hex: "3A6EA5", width: 6)
        }
    }
    private func add(_ k: InkBrush.Look) {
        box.pens.append(fresh(k)); box.now = box.pens.count - 1
        e.commit(); e.selection = []; e.tool = InkHand.pen
        let n = box.now
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open = n }      // новое перо сразу настраивают
    }
}

/// Что можно сделать с выбранным рисунком
struct InkPicked: View {
    @ObservedObject var e: Editor
    @State private var open = false
    @State private var brush = InkBrush()
    var body: some View {
        Group2(title: T("Выбранный рисунок")) {
            Big(icon: "paintpalette.fill", title: T("Вид линий"), tint: Tint.violet) { brush = e.pickedInk ?? InkBrush(); open = true }
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    BrushPanel(brush: Binding(get: { brush }, set: { n in
                        let old = brush
                        brush = n
                        // Меняется только то, что тронули: у нескольких рисунков остальное сохраняется своим
                        e.merging = "ink-style \(e.selection.sorted())"
                        e.restyleInk { b in
                            if n.look != old.look { b.look = n.look }
                            if n.hex != old.hex { b.hex = n.hex }
                            if n.width != old.width { b.width = n.width }
                        }
                        e.merging = nil
                    }))
                }
            Big(icon: "trash", title: T("Удалить"), tint: Tint.red) { e.deleteSelected() }
        }
    }
}
