import SwiftUI
import UniformTypeIdentifiers

/// Расстановка значков по сетке: в каждой категории свои места, их выбирают мышью. Место — столбец и строка
final class AppGridLayout: ObservableObject {
    static let shared = AppGridLayout()
    private static let key = "appGridPlaces"

    /// категория → приложение → [столбец, строка]
    @Published private(set) var places: [String: [String: [Int]]]
    @Published var askReset: String?          // категория, для которой спрашивают «расставить по алфавиту»

    private init() {
        places = UserDefaults.standard.dictionary(forKey: AppGridLayout.key) as? [String: [String: [Int]]] ?? [:]
    }

    private func save() { UserDefaults.standard.set(places, forKey: AppGridLayout.key) }

    func isArranged(_ category: String) -> Bool { places[category] != nil }

    /// Кто в какой клетке при `cols` столбцах. Расставленные стоят на своих местах (пустые клетки остаются пустыми);
    /// новые и не помещающиеся по ширине — следом за последним занятым. Без расстановки — подряд, как раньше
    func slots(_ ids: [String], in category: String, cols: Int) -> [Int: String] {
        let saved = places[category] ?? [:]
        var out: [Int: String] = [:]
        var rest: [String] = []
        for id in ids {
            if let p = saved[id], p.count == 2, p[0] >= 0, p[0] < cols, p[1] >= 0, out[p[1] * cols + p[0]] == nil {
                out[p[1] * cols + p[0]] = id
            } else {
                rest.append(id)
            }
        }
        var next = (out.keys.max() ?? -1) + 1
        for id in rest { out[next] = id; next += 1 }
        return out
    }

    /// Перетащили значок в клетку: занятая клетка — значки меняются местами. Запоминаются места всех значков категории
    func move(_ id: String, to slot: Int, ids: [String], in category: String, cols: Int) {
        var now = slots(ids, in: category, cols: cols)
        guard let from = now.first(where: { $0.value == id })?.key, from != slot else { return }
        let other = now[slot]
        now[slot] = id
        now[from] = other
        var saved = places[category] ?? [:]          // программы, которых сейчас нет в категории, места не теряют
        for (i, a) in now { saved[a] = [i % cols, i / cols] }
        places[category] = saved
        save()
    }

    func reset(_ category: String) {
        places[category] = nil
        save()
    }

    func rename(_ old: String, to new: String) {
        guard let p = places.removeValue(forKey: old) else { return }
        places[new] = p
        save()
    }
}

/// Сетка программ категории, где значки расставляют мышью
struct ArrangeableAppGrid<Cell: View>: View {
    let apps: [AppItem]
    let category: String
    let cell: (AppItem) -> Cell
    @ObservedObject private var layout = AppGridLayout.shared
    @State private var width: CGFloat = 560

    private let spacing: CGFloat = 8
    private let height: CGFloat = 106          // высота AppCell

    var body: some View {
        let cols = max(1, Int((width + spacing) / (96 + spacing)))
        let ids = apps.map(\.id)
        let taken = layout.slots(ids, in: category, cols: cols)
        let byID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // снизу всегда есть пустой ряд: туда тоже можно перетащить
        let count = (((taken.keys.max() ?? -1) / cols) + 2) * cols
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 40, maximum: 120), spacing: spacing), count: cols), spacing: spacing) {
            ForEach(0..<count, id: \.self) { i in
                AppGridSlot(height: height, drop: { id in
                    guard ids.contains(id) else { return }       // сайт или файл, а не программа этой категории
                    layout.move(id, to: i, ids: ids, in: category, cols: cols)
                }) {
                    if let id = taken[i], let app = byID[id] {
                        cell(app).onDrag { internalDragProvider(app.id) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { width = g.size.width }
                .onChange(of: g.size.width) { width = $0 }
        })
        .alert(isPresented: Binding(get: { layout.askReset == category }, set: { if !$0 { layout.askReset = nil } })) {
            Alert(title: Text(T("Расставить по алфавиту?")),
                  message: Text(Tf("Ваша расстановка значков в категории «%@» будет удалена. Другие категории не изменятся.", T(category))),
                  primaryButton: .destructive(Text(T("Расставить"))) { layout.reset(category) },
                  secondaryButton: .cancel(Text(T("Отмена"))))
        }
    }
}

/// Клетка сетки: принимает перетаскиваемый значок и подсвечивается под ним
private struct AppGridSlot<Content: View>: View {
    let height: CGFloat
    let drop: (String) -> Void
    @ViewBuilder let content: () -> Content
    @State private var targeted = false

    var body: some View {
        ZStack {
            Color.clear
            content()
        }
        .frame(height: height)
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(Color.accentColor.opacity(targeted ? 0.8 : 0), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
        .contentShape(Rectangle())
        .onDrop(of: [UTType.plainText], isTargeted: $targeted) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                guard let s = obj as? NSString else { return }
                let id = String(s)
                DispatchQueue.main.async { drop(id) }
            }
            return true
        }
    }
}
