// Окно книги: лента, строка формул, сетка, листы и нижняя строка.
import AppKit
import SwiftUI

struct EditorView: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        LangRefresh {
            VStack(spacing: 0) {
                Ribbon(e: e)
                BarView(e: e).frame(height: 28).background(Theme.bar)
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(spacing: 0) {
                    GridHost(e: e).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if e.art?.kind == .chart, Habit.flag("chart.pane", true) {
                        Rectangle().fill(Theme.line).frame(width: 1)
                        if e.chartPivot != nil { PivotChartPane(e: e).id(e.artID) } else { ChartPane(e: e).id(e.artID) }
                    }
                    else if e.side == "compare", let c = e.compared { Rectangle().fill(Theme.line).frame(width: 1); ComparePane(e: e, c: c).frame(width: 300) }
                    else if e.side == "remarks" { Rectangle().fill(Theme.line).frame(width: 1); RemarkPane(e: e).frame(width: 290) }
                    else if e.state.pivot != 0 { Rectangle().fill(Theme.line).frame(width: 1); PivotPane(e: e) }
                }
                Rectangle().fill(Theme.line).frame(height: 1)
                SheetTabs(e: e)
                Rectangle().fill(Theme.line).frame(height: 1)
                StatusLine(e: e)
            }.frame(minWidth: 720, minHeight: 460)
        }
    }
}

/// Где стоит каждая вкладка листа: нужно, чтобы понять, куда её тянут
private struct TabFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct SheetTabs: View {
    @ObservedObject var e: Editor
    @State private var naming: Int?
    @State private var name = ""
    @FocusState private var typing: Bool
    @State private var frames: [Int: CGRect] = [:]
    @State private var pulled: Int?                    // какую вкладку тянут
    @State private var shift: CGFloat = 0
    init(e: Editor) { self.e = e }
    private var seen: [Int] { e.book.sheets.indices.filter { !e.book.sheets[$0].hidden } }
    /// Место среди остальных видимых вкладок, куда вкладка встанет
    private func spot(_ i: Int) -> Int {
        guard let f = frames[i] else { return 0 }
        // Сосед уступает место, когда вкладка зашла на его половину
        let l = shift < 0 ? f.minX + shift : f.maxX + shift
        return seen.filter { $0 != i }.filter { k in (frames[k]?.midX ?? 0) < l }.count
    }
    private func offset(_ k: Int) -> CGFloat {
        guard let i = pulled else { return 0 }
        if k == i { return shift }
        guard let w = frames[i]?.width, let p = seen.firstIndex(of: i), let j = seen.firstIndex(of: k) else { return 0 }
        let q = spot(i)
        if j > p, j <= q { return -(w + 2) }
        if j < p, j >= q { return w + 2 }
        return 0
    }
    private func pull(_ i: Int, _ proxy: ScrollViewProxy) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("tabs"))
            .onChanged { v in
                if pulled != i { pulled = i; NSCursor.closedHand.set() }
                shift = v.location.x - v.startLocation.x
                // У края лента вкладок едет сама
                let l = seen, q = min(l.count - 1, max(0, spot(i)))
                if l.indices.contains(q), l[q] != i { withAnimation { proxy.scrollTo(l[min(l.count - 1, max(0, q + (shift < 0 ? -1 : 1)))]) } }
            }
            .onEnded { _ in
                let rest = seen.filter { $0 != i }, q = spot(i)
                pulled = nil; shift = 0
                NSCursor.arrow.set()
                guard let last = rest.last else { return }
                let to = q < rest.count ? rest[q] - (rest[q] > i ? 1 : 0) : last - (last > i ? 1 : 0) + 1
                e.moveSheet(i, to)
            }
    }
    private func done() { guard let i = naming else { return }; if e.rename(i, name) { naming = nil; e.grid?.window?.makeFirstResponder(e.grid) } else { typing = true } }
    private func color(_ s: Sheet) -> Color? { e.book.styles.color(s.d.shell.first("sheetPr")?.first("tabColor")).map { Color(nsColor: $0.ns) } }

    var body: some View {
        let hidden = e.book.sheets.indices.filter { e.book.sheets[$0].hidden }
        HStack(spacing: 0) {
            Small(icon: "plus", help: T("Новый лист"), tint: Tint.green) { e.addSheet() }.padding(.horizontal, 5)
            if e.frozenBook { Small(icon: "lock.fill", help: T("Снять защиту книги"), tint: Tint.orange) { e.toggleBookGuard() }.padding(.trailing, 5) }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) { ForEach(seen, id: \.self) { i in
                        tab(i, proxy).id(i)
                            .background(GeometryReader { g in Color.clear.preference(key: TabFrames.self, value: [i: g.frame(in: .named("tabs"))]) })
                            .offset(x: offset(i)).zIndex(pulled == i ? 1 : 0)
                            .animation(pulled == nil || pulled == i ? nil : .easeOut(duration: 0.15), value: offset(i))
                    } }.padding(.vertical, 3).coordinateSpace(name: "tabs").onPreferenceChange(TabFrames.self) { frames = $0 }
                }.onChange(of: e.at) { i in withAnimation { proxy.scrollTo(i) } }
            }
            if !hidden.isEmpty {
                Menu { ForEach(hidden, id: \.self) { i in Button(e.book.sheets[i].name) { e.hideSheet(i, false) } } } label: { Text(Tf("Скрытые: %@", String(hidden.count))).font(.system(size: 11)) }.menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 8)
            }
        }.frame(height: 30).background(Theme.bar)
    }
    @ViewBuilder private func tab(_ i: Int, _ proxy: ScrollViewProxy) -> some View {
        if e.book.sheets.indices.contains(i) {
            let s = e.book.sheets[i], on = i == e.at
            if naming == i {
                TextField("", text: $name).textFieldStyle(.roundedBorder).font(.system(size: 12)).frame(width: max(90, CGFloat(name.count) * 8 + 24)).focused($typing).onSubmit { done() }.onExitCommand { naming = nil }
                    .onChange(of: typing) { if !$0, naming != nil { done() } }
            } else {
                HStack(spacing: 5) {
                    if e.shieldOf(s) != nil { Image(systemName: "lock.fill").font(.system(size: 9.5, weight: .semibold)).foregroundColor(Tint.orange).help(T("Лист защищён")) }
                    Text(s.name).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundColor(on ? Tint.green : .primary).lineLimit(1)
                }
                    .padding(.horizontal, 12).frame(height: 23)
                    .background(RoundedRectangle(cornerRadius: 6).fill(pulled == i ? Theme.side : (on ? Theme.card : Color.clear)))
                    .shadow(color: Color.black.opacity(pulled == i ? 0.3 : 0), radius: 4, y: 1)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Tint.green.opacity(0.6) : Theme.line, lineWidth: on ? 1.25 : 0.75))
                    .overlay(alignment: .bottom) { if let c = color(s) { Capsule().fill(c).frame(height: 3).padding(.horizontal, 6) } }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { start(i) }
                    .simultaneousGesture(TapGesture().onEnded { if e.at != i { if e.grid?.editor?.wantsRef == true { show(i) } else { e.open(i) } } })
                    .simultaneousGesture(pull(i, proxy))
                    .contextMenu {
                        Button(T("Переименовать")) { start(i) }
                        Button(T("Сделать копию")) { e.copySheet(i) }
                        Button(T("Сдвинуть влево")) { e.moveSheet(i, i - 1) }.disabled(i == 0)
                        Button(T("Сдвинуть вправо")) { e.moveSheet(i, i + 1) }.disabled(i + 1 >= e.book.sheets.count)
                        Button(T("Скрыть лист")) { e.hideSheet(i, true) }
                        Divider()
                        if e.shieldOf(s) == nil { Button(T("Защитить лист") + "…") { guardSheet(i, true) } } else { Button(T("Снять защиту листа")) { guardSheet(i, false) } }
                        Divider()
                        Button(T("Удалить лист…")) { e.dropSheet(i) }
                    }
            }
        }
    }
    /// Защита ставится на открытый лист, поэтому вкладка сначала открывается
    private func guardSheet(_ i: Int, _ on: Bool) {
        DispatchQueue.main.async {
            guard e.grid?.finish() != false else { return }
            e.open(i)
            if on { ProtectView.open(e) } else { e.unprotect() }
        }
    }
    private func start(_ i: Int) { name = e.book.sheets[i].name; naming = i; DispatchQueue.main.async { typing = true } }
    /// Во время набора формулы лист меняется, а правка остаётся: можно выбрать ячейки на другом листе
    private func show(_ i: Int) { e.peek(i) }
}

struct StatusLine: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        HStack(spacing: 14) {
            if !e.note.isEmpty { Text(e.note).foregroundColor(Tint.orange).lineLimit(1).onAppear { fade(e.note) }.onChange(of: e.note) { fade($0) } }
            else if let t = e.tool { Text(T(StatusLine.hint(t))).foregroundColor(Tint.violet).lineLimit(1) }
            else if !e.bunch.isEmpty { Text(Tf("Выбрано рисунков: %@", String(e.bunch.count))).foregroundColor(Tint.violet) }
            else if let d = e.saved { HStack(spacing: 4) { Image(systemName: "checkmark.circle.fill").font(.system(size: 10.5)); Text(Tf("Сохранено в %@", DateFormatter.localizedString(from: d, dateStyle: .none, timeStyle: .short))).fontWeight(.medium) }
                .foregroundColor(Tint.green).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(Tint.green.opacity(0.14))).fixedSize().transition(.opacity) }
            if !e.state.mark.isEmpty, e.note.isEmpty, e.tool == nil { Text(e.state.mark).foregroundColor(.secondary).lineLimit(1) }
            Spacer()
            Text(e.sums).foregroundColor(.secondary).textSelection(.enabled).lineLimit(1)
            HStack(spacing: 4) {
                Button { e.zoom(e.sheet.zoom / 1.1) } label: { Image(systemName: "minus") }.buttonStyle(.plain)
                Slider(value: Binding(get: { log2(e.sheet.zoom) }, set: { e.zoom(abs($0) < 0.06 ? 1 : pow(2, $0)) }), in: -2...2).controlSize(.mini).frame(width: 110)
                Button { e.zoom(e.sheet.zoom * 1.1) } label: { Image(systemName: "plus") }.buttonStyle(.plain)
                Text(String(Int((e.sheet.zoom * 100).rounded())) + "%").frame(width: 38, alignment: .trailing).monospacedDigit()
            }
        }.font(.system(size: 11)).padding(.horizontal, 10).frame(height: 24).background(Theme.bar)
    }
    private static func hint(_ t: String) -> String {
        switch t {
        case InkHand.rub: return "Проведите по линиям, чтобы стереть. Esc — закончить"
        case let q where q.hasPrefix(InkHand.shape): return "Растяните фигуру на листе. С ⇧ — ровная. Esc — отмена"
        case InkHand.lasso: return "Обведите то, что нужно выбрать. Esc — отмена"
        default: return InkBox.shared.pad ? "Один палец рисует, два двигают перо. Esc — закончить" : "Рисуйте прямо поверх ячеек. С ⇧ — прямая линия. Esc — закончить"
        }
    }
    private func fade(_ t: String) { guard !t.isEmpty else { return }; DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if e.note == t { e.note = "" } } }
}
