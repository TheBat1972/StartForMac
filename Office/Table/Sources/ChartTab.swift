// Вкладка «Диаграмма»: появляется, когда диаграмма выделена.
import AppKit
import SwiftUI

struct ChartTab: View {
    @ObservedObject var e: Editor
    @State private var title: String
    private static func rgb(_ l: String...) -> [ColorSpec] { l.map { ColorSpec.rgb($0) } }
    private static let theme: [ColorSpec] = (1...6).map { ColorSpec.theme("accent\($0)", mod: 100, off: 0) }
    private static let sets: [(name: String, l: [ColorSpec])] = [
        (name: "Цвета темы", l: theme),
        (name: "Оттенки синего", l: rgb("1F4E79", "2E75B6", "9DC3E6", "5B9BD5", "BDD7EE", "264478")),
        (name: "Оттенки зелёного", l: rgb("1E6B3A", "3FA652", "8CCB95", "2E8B57", "BFE3C4", "145A32")),
        (name: "Закат", l: rgb("C0392B", "E67E22", "F1C40F", "D35400", "F5B041", "922B21")),
        (name: "Море", l: rgb("0B5563", "17A2B8", "7FD1DE", "2C7DA0", "A9D6E5", "014F86")),
        (name: "Ягоды", l: rgb("6C3483", "C2185B", "F48FB1", "8E44AD", "D7BDE2", "4A235A")),
        (name: "Серые", l: rgb("404040", "7F7F7F", "BFBFBF", "595959", "A6A6A6", "D9D9D9")),
        (name: "Яркие", l: rgb("2F80ED", "F2994A", "27AE60", "EB5757", "9B51E0", "F2C94C"))]
    init(e: Editor) {
        self.e = e
        _title = State(initialValue: e.chartSpec?.spec.title ?? "")
    }
    private func legend(_ now: String) -> some View {
        Drop(icon: "list.bullet.rectangle", text: T("Легенда"), help: T("Где стоит легенда"), tint: Tint.orange) {
            ForEach([("b", "Снизу", "rectangle.bottomthird.inset.filled"), ("t", "Сверху", "rectangle.topthird.inset.filled"), ("r", "Справа", "rectangle.rightthird.inset.filled"), ("l", "Слева", "rectangle.leftthird.inset.filled"), ("", "Без легенды", "rectangle")], id: \.0) { k in
                DropRow(title: T(k.1), tint: now == k.0 ? Tint.green : Tint.orange, action: { e.setChartLegend(k.0) }) { Sym(k.2).frame(width: 22) }
            }
        }
    }
    var body: some View {
        let x = e.chartSpec, spec = x?.spec ?? ChartSpec(), simple = x?.simple == true
        return HStack(spacing: 6) {
            ChartPartGroup(e: e)
            Group2(title: T("Вид диаграммы")) {
                ChartGroups(e: e, now: simple ? spec.kind : nil) { e.setChartKind($0) }.disabled(!simple).opacity(simple ? 1 : 0.4)
            }
            Group2(title: T("Настройка")) { Big(icon: "slider.horizontal.3", title: T("Оси и данные"), tint: Tint.blue, on: Habit.flag("chart.pane", true)) { Habit.set("chart.pane", !Habit.flag("chart.pane", true)); e.objectWillChange.send() } }
            Group2(title: T("Подписи")) {
                VStack(alignment: .leading, spacing: 5) {
                    TextField(T("Заголовок диаграммы"), text: $title).textFieldStyle(.roundedBorder).font(.system(size: 11.5)).frame(width: 214).onSubmit { if title != spec.title { e.setChartTitle(title) } }.help(T("Впишите заголовок и нажмите ⏎")).onChange(of: spec.title) { title = $0 }
                    HStack(spacing: 2) {
                        legend(spec.legend)
                        Small(icon: "textformat.123", help: T("Подписи значений"), on: spec.labels, tint: Tint.violet) { e.setChartLabels(!spec.labels) }
                        Small(icon: "line.3.horizontal", help: T("Линии сетки"), on: spec.grid, tint: Tint.steel) { e.setChartGrid(!spec.grid) }.disabled(spec.kind.round)
                    }
                }
            }
            Group2(title: T("Цвета диаграммы")) {
                LazyHGrid(rows: [GridItem(.fixed(30), spacing: 4), GridItem(.fixed(30), spacing: 4)], spacing: 4) {
                    ForEach(ChartTab.sets, id: \.name) { s in
                        Button { e.setChartColors(s.l) } label: { HStack(spacing: 1) { ForEach(0..<4, id: \.self) { i in Rectangle().fill(Color(nsColor: e.book.rgb(s.l[i]).ns)).frame(width: 11, height: 20) } }.clipShape(RoundedRectangle(cornerRadius: 4)).padding(4) }.buttonStyle(RibbonButton(tint: Tint.orange)).help(T(s.name))
                    }
                }.frame(height: 64)
            }
            Group2(title: T("Объект")) {
                VStack(alignment: .leading, spacing: 0) {
                    Small(icon: "square.3.layers.3d.top.filled", help: T("На передний план"), text: T("Вперёд"), tint: Tint.teal) { e.stackArt(front: true) }
                    Small(icon: "square.3.layers.3d.bottom.filled", help: T("На задний план"), text: T("Назад"), tint: Tint.teal) { e.stackArt(front: false) }
                    Small(icon: "trash", help: T("Удалить диаграмму"), text: T("Удалить"), tint: Tint.red) { e.dropArt() }
                }
            }
        }
    }
}
