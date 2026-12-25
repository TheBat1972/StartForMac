// Маркеры и нумерация: галереи образцов и тонкая настройка списка
import AppKit
import SwiftUI

/// Готовые виды списков — те же, что в PowerPoint, и записываются так же
enum ListKind {
    /// shown — как знак выглядит у нас; char и font — что пишется в файл
    struct Mark { let shown: String, char: String, font: String, name: String }
    static let marks: [Mark] = [
        Mark(shown: "•", char: "•", font: "Arial", name: "Круглые маркеры"),
        Mark(shown: "o", char: "o", font: "Courier New", name: "Полые круглые маркеры"),
        Mark(shown: "▪", char: "\u{A7}", font: "Wingdings", name: "Квадратные маркеры"),
        Mark(shown: "❑", char: "q", font: "Wingdings", name: "Полые квадратные маркеры"),
        Mark(shown: "❖", char: "v", font: "Wingdings", name: "Маркеры-звёздочки"),
        Mark(shown: "➢", char: "\u{D8}", font: "Wingdings", name: "Маркеры-стрелки"),
        Mark(shown: "✓", char: "\u{FC}", font: "Wingdings", name: "Маркеры-галочки")
    ]
    static let more: [Mark] = ["–", "—", "→", "»", "►", "■", "□", "●", "◆", "★", "✔", "✗", "+", "§"].map { Mark(shown: $0, char: $0, font: "Arial", name: $0) }
    static let numbers = ["arabicPeriod", "arabicParenR", "romanUcPeriod", "alphaUcPeriod", "alphaLcParenR", "alphaLcPeriod", "romanLcPeriod"]
    static let moreNumbers = ["arabicParenBoth", "arabicPlain", "circleNumDbPlain", "alphaUcParenR", "alphaLcParenBoth", "romanUcParenR", "romanLcParenR"]

    static func font(_ m: Mark) -> XNode {
        var a: [(k: String, v: String)] = [(k: "typeface", v: m.font)]
        if m.font == "Wingdings" { a += [(k: "pitchFamily", v: "2"), (k: "charset", v: "2")] }
        return XNode("a:buFont", a)
    }
    // Кнопка ленты повторяет последний выбранный вид
    static var lastMark: Mark {
        get { let s = UserDefaults.standard.string(forKey: "listMark") ?? "•"; return (marks + more).first { $0.shown == s } ?? Mark(shown: s, char: s, font: "Arial", name: s) }
        set { UserDefaults.standard.set(newValue.shown, forKey: "listMark") }
    }
    static var lastNumber: String {
        get { UserDefaults.standard.string(forKey: "listNumber") ?? "arabicPeriod" }
        set { UserDefaults.standard.set(newValue, forKey: "listNumber") }
    }
}

/// Кнопка ленты: щелчок включает и выключает список, стрелка открывает образцы
struct ListButton: View {
    @ObservedObject var e: Editor
    let numbers: Bool, state: Editor.TextState
    @State private var open = false
    init(e: Editor, numbers: Bool, state: Editor.TextState) { self.e = e; self.numbers = numbers; self.state = state }
    private var on: Bool { numbers ? state.numbered : state.bullet }
    var body: some View {
        HStack(spacing: 0) {
            Small(icon: numbers ? "list.number" : "list.bullet", help: T(numbers ? "Нумерация" : "Маркеры"), on: on, tint: Tint.blue) {
                if on { e.para(.bullet(false)) } else if numbers { e.para(.numbering(ListKind.lastNumber, 1)) } else { e.para(.marker(ListKind.lastMark)) }
            }
            Button { open = true } label: { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.secondary).frame(width: 12, height: 22) }
                .buttonStyle(RibbonButton(on: open, tint: Tint.blue)).help(T(numbers ? "Виды нумерации" : "Виды маркеров"))
                .popover(isPresented: $open, arrowEdge: .bottom) { ListPanel(e: e, numbers: numbers) }
        }
    }
}

struct ListPanel: View {
    @ObservedObject var e: Editor
    let numbers: Bool
    @State private var more = false
    @State private var own = ""
    @Environment(\.dismiss) private var dismiss
    init(e: Editor, numbers: Bool) { self.e = e; self.numbers = numbers }

    private func pick(_ p: ParaEdit) { e.para(p); if !more { dismiss() } }
    private func pick(_ m: ListKind.Mark) { ListKind.lastMark = m; pick(.marker(m)) }
    private func pick(_ t: String) { ListKind.lastNumber = t; pick(.numbering(t, 1)) }

    private func tile<C: View>(_ on: Bool, _ help: String, _ act: @escaping () -> Void, @ViewBuilder _ c: () -> C) -> some View {
        Button(action: act) {
            c().frame(width: 74, height: 68)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Tint.blue.opacity(0.14) : Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Tint.blue : Theme.line, lineWidth: on ? 1.6 : 0.75))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(help)
    }
    /// Три строки списка: знак и черта вместо текста
    private func sample(_ l: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(0..<l.count, id: \.self) { i in
                HStack(spacing: 5) {
                    Text(l[i]).font(.system(size: 11.5, weight: .medium)).foregroundColor(Tint.blue).lineLimit(1).fixedSize().frame(minWidth: 15, alignment: .leading)
                    Capsule().fill(Color.secondary.opacity(0.45)).frame(width: 22, height: 2)
                }.frame(height: 15)
            }
        }
    }
    private func small(_ s: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(s).font(.system(size: 14)).foregroundColor(on ? .white : Tint.blue).frame(minWidth: 27, minHeight: 25).padding(.horizontal, 3).background(RoundedRectangle(cornerRadius: 5).fill(on ? Tint.blue : Tint.blue.opacity(0.10))) }.buttonStyle(.plain)
    }

    var body: some View {
        let s = e.textState, list = s.bullet || s.numbered
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(74), spacing: 7), count: 4), spacing: 7) {
                tile(!list, T("Без списка"), { pick(ParaEdit.bullet(false)) }) { Text(T("Нет")).font(.system(size: 12)) }
                if numbers {
                    ForEach(ListKind.numbers, id: \.self) { t in tile(s.numbered && s.mark == t, TextStyle.number(1, t), { pick(t) }) { sample((1...3).map { TextStyle.number($0, t) }) } }
                } else {
                    ForEach(ListKind.marks, id: \.shown) { m in tile(s.bullet && s.mark == m.shown, T(m.name), { pick(m) }) { sample(Array(repeating: m.shown == "o" ? "○" : m.shown, count: 3)) } }
                }
            }
            Divider()
            Button { more.toggle() } label: {
                HStack(spacing: 7) {
                    Sym("slider.horizontal.3").foregroundColor(Tint.blue)
                    Text(T("Настройка списка")).font(.system(size: 12))
                    Spacer()
                    Image(systemName: more ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)).foregroundColor(.secondary)
                }.padding(.horizontal, 6).frame(height: 26).contentShape(Rectangle())
            }.buttonStyle(RibbonButton(on: more, tint: Tint.blue))
            if more { settings(s, list) }
        }.padding(10).frame(width: 337)
    }

    @ViewBuilder private func settings(_ s: Editor.TextState, _ list: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if numbers {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 5)], alignment: .leading, spacing: 5) {
                    ForEach(ListKind.moreNumbers, id: \.self) { t in small(TextStyle.number(1, t), s.numbered && s.mark == t) { pick(t) } }
                }
                HStack(spacing: 6) {
                    Text(T("Начать с")).font(.system(size: 12))
                    Stepper(value: Binding(get: { s.start }, set: { e.para(.numbering(s.mark, $0)) }), in: 1...999) { Text(TextStyle.number(s.start, s.numbered ? s.mark : "arabicPeriod")).font(.system(size: 12, weight: .semibold)).frame(minWidth: 30, alignment: .trailing) }
                }.disabled(!s.numbered)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 5)], alignment: .leading, spacing: 5) {
                    ForEach(ListKind.more, id: \.shown) { m in small(m.shown, s.bullet && s.mark == m.shown) { pick(m) } }
                }
                HStack(spacing: 6) {
                    Text(T("Свой знак")).font(.system(size: 12))
                    TextField("", text: $own).textFieldStyle(.roundedBorder).frame(width: 46).onSubmit { mine() }
                    Button(T("Применить")) { mine() }.controlSize(.small).disabled(own.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            HStack(spacing: 6) {
                Text(T("Размер")).font(.system(size: 12))
                Stepper(value: Binding(get: { s.markSize }, set: { e.para(.markSize($0)) }), in: 25...400, step: 5) { Text("\(s.markSize)%").font(.system(size: 12, weight: .semibold)).frame(minWidth: 38, alignment: .trailing) }
                Text(T("от размера текста")).font(.system(size: 11)).foregroundColor(.secondary)
            }.disabled(!list)
            HStack(spacing: 6) {
                Text(T("Цвет")).font(.system(size: 12))
                if let p = e.part {
                    let c = Ctx(e.deck, p)
                    ForEach(["tx1", "tx2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6"], id: \.self) { n in
                        Button { e.para(.markColor(.theme(n, mod: 100, off: 0))) } label: { Circle().fill(Color(nsColor: c.themeColor(n).ns)).frame(width: 17, height: 17).overlay(Circle().stroke(Theme.line)) }.buttonStyle(.plain)
                    }
                }
                Button(T("Как у текста")) { e.para(.markColor(nil)) }.controlSize(.small)
            }.disabled(!list).opacity(list ? 1 : 0.5)
        }.padding(.horizontal, 4)
    }
    private func mine() {
        let x = String(own.trimmingCharacters(in: .whitespaces).prefix(2))
        if !x.isEmpty { pick(ListKind.Mark(shown: x, char: x, font: "Arial", name: x)) }
    }
}
