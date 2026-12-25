// Все виды диаграмм: названия, семейства для меню и то, как каждый вид записан в файле.
import AppKit

enum ChartKind: String, CaseIterable {
    case column, columnStack, columnFull, column3, columnStack3, columnFull3, columnDeep
    case bar, barStack, barFull, bar3, barStack3, barFull3
    case line, lineStack, lineFull, lineMark, lineMarkStack, lineMarkFull, line3
    case area, areaStack, areaFull, area3, areaStack3, areaFull3
    case pie, pieOf, barOf, pie3, doughnut
    case scatter, scatterSmoothDots, scatterSmooth, scatterLineDots, scatterLine, bubble, bubble3
    case comboLine, comboSecond, comboArea
    case stock, stockOpen, stockVolume, stockVolumeOpen
    case surface, surfaceWire, contour, contourWire
    case radar, radarMark, radarFill
    case waterfall, funnel, treemap, sunburst, histogram, pareto, box, map

    var title: String {
        switch self {
        case .column: return "Столбцы"
        case .columnStack: return "Столбцы с накоплением"
        case .columnFull: return "Столбцы, доли от 100%"
        case .column3: return "Объёмные столбцы"
        case .columnStack3: return "Объёмные столбцы с накоплением"
        case .columnFull3: return "Объёмные столбцы, доли от 100%"
        case .columnDeep: return "Объёмные столбцы, ряды в глубину"
        case .bar: return "Полосы"
        case .barStack: return "Полосы с накоплением"
        case .barFull: return "Полосы, доли от 100%"
        case .bar3: return "Объёмные полосы"
        case .barStack3: return "Объёмные полосы с накоплением"
        case .barFull3: return "Объёмные полосы, доли от 100%"
        case .line: return "Линии"
        case .lineStack: return "Линии с накоплением"
        case .lineFull: return "Линии, доли от 100%"
        case .lineMark: return "Линии с точками"
        case .lineMarkStack: return "Линии с точками и накоплением"
        case .lineMarkFull: return "Линии с точками, доли от 100%"
        case .line3: return "Объёмные линии"
        case .area: return "Области"
        case .areaStack: return "Области с накоплением"
        case .areaFull: return "Области, доли от 100%"
        case .area3: return "Объёмные области"
        case .areaStack3: return "Объёмные области с накоплением"
        case .areaFull3: return "Объёмные области, доли от 100%"
        case .pie: return "Круговая"
        case .pieOf: return "Круговая с выносным кругом"
        case .barOf: return "Круговая с выносным столбиком"
        case .pie3: return "Объёмная круговая"
        case .doughnut: return "Кольцевая"
        case .scatter: return "Точечная"
        case .scatterSmoothDots: return "Гладкие линии с точками"
        case .scatterSmooth: return "Гладкие линии"
        case .scatterLineDots: return "Прямые линии с точками"
        case .scatterLine: return "Прямые линии"
        case .bubble: return "Пузырьковая"
        case .bubble3: return "Объёмная пузырьковая"
        case .comboLine: return "Столбцы и линия"
        case .comboSecond: return "Столбцы и линия на второй шкале"
        case .comboArea: return "Области и столбцы"
        case .stock: return "Биржевая: максимум, минимум, закрытие"
        case .stockOpen: return "Биржевая: открытие, максимум, минимум, закрытие"
        case .stockVolume: return "Биржевая: объём, максимум, минимум, закрытие"
        case .stockVolumeOpen: return "Биржевая: объём, открытие, максимум, минимум, закрытие"
        case .surface: return "Поверхность"
        case .surfaceWire: return "Поверхность, каркас"
        case .contour: return "Вид сверху"
        case .contourWire: return "Вид сверху, линии"
        case .radar: return "Лепестковая"
        case .radarMark: return "Лепестковая с точками"
        case .radarFill: return "Лепестковая с заливкой"
        case .waterfall: return "Каскадная"
        case .funnel: return "Воронка"
        case .treemap: return "Дерево"
        case .sunburst: return "Солнечные лучи"
        case .histogram: return "Распределение по интервалам"
        case .pareto: return "Парето"
        case .box: return "Ящик с усами"
        case .map: return "Картограмма"
        }
    }
    /// Объёмный вид
    var solid: Bool { [.column3, .columnStack3, .columnFull3, .columnDeep, .bar3, .barStack3, .barFull3, .line3, .area3, .areaStack3, .areaFull3, .pie3, .surface, .surfaceWire].contains(self) }
    var plot: String {
        switch self {
        case .column, .columnStack, .columnFull, .bar, .barStack, .barFull, .comboLine, .comboSecond, .stockVolume, .stockVolumeOpen: return "barChart"
        case .column3, .columnStack3, .columnFull3, .columnDeep, .bar3, .barStack3, .barFull3: return "bar3DChart"
        case .line, .lineStack, .lineFull, .lineMark, .lineMarkStack, .lineMarkFull: return "lineChart"
        case .line3: return "line3DChart"
        case .area, .areaStack, .areaFull, .comboArea: return "areaChart"
        case .area3, .areaStack3, .areaFull3: return "area3DChart"
        case .pie: return "pieChart"
        case .pieOf, .barOf: return "ofPieChart"
        case .pie3: return "pie3DChart"
        case .doughnut: return "doughnutChart"
        case .scatter, .scatterSmoothDots, .scatterSmooth, .scatterLineDots, .scatterLine: return "scatterChart"
        case .bubble, .bubble3: return "bubbleChart"
        case .stock, .stockOpen: return "stockChart"
        case .surface, .surfaceWire: return "surface3DChart"
        case .contour, .contourWire: return "surfaceChart"
        case .radar, .radarMark, .radarFill: return "radarChart"
        case .waterfall, .funnel, .treemap, .sunburst, .histogram, .pareto, .box, .map: return "chartex"
        }
    }
    /// Новый образец: в файле лежит иначе
    var ex: Bool { plot == "chartex" }
    /// Подписи в несколько уровней
    var tree: Bool { self == .treemap || self == .sunburst }
    /// Показывает один ряд чисел
    var single: Bool { round || [.waterfall, .funnel, .treemap, .sunburst, .histogram, .pareto, .map].contains(self) }
    /// Повторяющиеся подписи складываются
    var folds: Bool { !stocks && !sheetlike && !xy && !tree && self != .histogram && self != .box }
    var round: Bool { [.pie, .pieOf, .barOf, .pie3, .doughnut].contains(self) }
    /// Обе оси числовые
    var xy: Bool { plot == "scatterChart" || plot == "bubbleChart" }
    var flat: Bool { [.bar, .barStack, .barFull, .bar3, .barStack3, .barFull3].contains(self) }
    var stocks: Bool { [.stock, .stockOpen, .stockVolume, .stockVolumeOpen].contains(self) }
    var sheetlike: Bool { [.surface, .surfaceWire, .contour, .contourWire].contains(self) }
    var bubbles: Bool { self == .bubble || self == .bubble3 }
    var combo: Bool { [.comboLine, .comboSecond, .comboArea].contains(self) }
    /// Ряды стоят друг за другом: нужна третья ось
    var deep: Bool { self == .columnDeep || self == .line3 || self == .area3 }
    /// Каждому ряду можно выбрать свой вид
    var mixable: Bool { !solid && !flat && (combo || ["barChart", "lineChart", "areaChart"].contains(plot)) && !stocks }
    var dots: Bool { [.lineMark, .lineMarkStack, .lineMarkFull, .scatter, .scatterSmoothDots, .scatterLineDots, .radarMark].contains(self) }
    var full: Bool { grouping == "percentStacked" }
    var grouping: String {
        switch self {
        case .column, .bar, .column3, .bar3, .comboLine, .comboSecond, .stockVolume, .stockVolumeOpen: return "clustered"
        case .columnStack, .barStack, .areaStack, .columnStack3, .barStack3, .areaStack3, .lineStack, .lineMarkStack: return "stacked"
        case .columnFull, .barFull, .areaFull, .columnFull3, .barFull3, .areaFull3, .lineFull, .lineMarkFull: return "percentStacked"
        default: return "standard"
        }
    }
    /// Какие столбцы нужны, если вид привередлив
    var needs: String? {
        switch self {
        case .stock: return "Нужны три столбца чисел: максимум, минимум, закрытие"
        case .stockOpen: return "Нужны четыре столбца чисел: открытие, максимум, минимум, закрытие"
        case .stockVolume: return "Нужны четыре столбца чисел: объём, максимум, минимум, закрытие"
        case .stockVolumeOpen: return "Нужны пять столбцов чисел: объём, открытие, максимум, минимум, закрытие"
        case .surface, .surfaceWire, .contour, .contourWire: return "Нужна таблица чисел: хотя бы две строки и два столбца"
        case .treemap, .sunburst: return "Нужны столбцы от крупного деления к мелкому и столбец чисел"
        case .histogram: return "Нужен столбец чисел: диаграмма покажет, сколько из них попало в каждый интервал"
        case .box: return "Нужны столбцы чисел: диаграмма покажет их разброс, середину и выбросы"
        case .map: return "Нужен столбец с названиями стран или регионов и столбец чисел"
        default: return nil
        }
    }
    static func read(_ t: XNode, _ all: [XNode]) -> ChartKind {
        guard let p = all.first else { return .column }
        let kinds = all.map { $0.local }, sers = all.flatMap { $0.all("ser") }
        func ids(_ p: XNode) -> [String] { p.all("axId").compactMap { $0["val"] } }
        if let s = all.first(where: { $0.local == "stockChart" }) {
            let four = s.all("ser").count > 3
            return kinds.contains("barChart") ? (four ? .stockVolumeOpen : .stockVolume) : (four ? .stockOpen : .stock)
        }
        if all.count > 1 {
            if kinds.contains("barChart"), let l = all.first(where: { $0.local == "lineChart" }) { return ids(l) == ids(all.first { $0.local == "barChart" }!) ? .comboLine : .comboSecond }
            if kinds.contains("barChart"), kinds.contains("areaChart") { return .comboArea }
        }
        let g = p.first("grouping")?["val"] ?? "standard", flat = p.first("barDir")?["val"] == "bar", wire = p.first("wireframe")?.flag("val") == true
        let marks = p.first("marker")?.flag("val") != false && sers.contains { ($0.at("marker/symbol")?["val"] ?? "auto") != "none" }
        switch p.local {
        case "lineChart": return g == "standard" ? (marks ? .lineMark : .line) : (g == "stacked" ? (marks ? .lineMarkStack : .lineStack) : (marks ? .lineMarkFull : .lineFull))
        case "line3DChart": return .line3
        case "areaChart": return g == "standard" ? .area : (g == "stacked" ? .areaStack : .areaFull)
        case "area3DChart": return g == "standard" ? .area3 : (g == "stacked" ? .areaStack3 : .areaFull3)
        case "pieChart": return .pie
        case "pie3DChart": return .pie3
        case "ofPieChart": return p.first("ofPieType")?["val"] == "bar" ? .barOf : .pieOf
        case "doughnutChart": return .doughnut
        case "bubbleChart": return sers.contains { $0.first("bubble3D")?.flag("val") == true } ? .bubble3 : .bubble
        case "surfaceChart": return wire ? .contourWire : .contour
        case "surface3DChart": return wire ? .surfaceWire : .surface
        case "radarChart": let s = p.first("radarStyle")?["val"]; return s == "filled" ? .radarFill : (s == "marker" && marks ? .radarMark : .radar)
        case "scatterChart":
            let lines = sers.contains { $0.at("spPr/ln")?.first("noFill") == nil }, smooth = sers.contains { $0.first("smooth")?.flag("val") == true }
            if !lines { return .scatter }
            let dots = sers.contains { ($0.at("marker/symbol")?["val"] ?? "auto") != "none" }
            return smooth ? (dots ? .scatterSmoothDots : .scatterSmooth) : (dots ? .scatterLineDots : .scatterLine)
        case "bar3DChart":
            if flat { return g == "percentStacked" ? .barFull3 : (g == "stacked" ? .barStack3 : .bar3) }
            return g == "percentStacked" ? .columnFull3 : (g == "stacked" ? .columnStack3 : (g == "standard" ? .columnDeep : .column3))
        default:
            if flat { return g == "percentStacked" ? .barFull : (g == "stacked" ? .barStack : .bar) }
            return g == "percentStacked" ? .columnFull : (g == "stacked" ? .columnStack : .column)
        }
    }
}

/// Семейства, как в меню Excel: плитка на ленте открывает все виды семейства
enum ChartGroup: String, CaseIterable {
    case column, bar, line, area, pie, scatter, combo, flow, tree, stat, map, other
    var title: String {
        switch self {
        case .column: return "Гистограммы"
        case .bar: return "Линейчатые"
        case .line: return "Графики"
        case .area: return "С областями"
        case .pie: return "Круговые"
        case .scatter: return "Точечные и пузырьковые"
        case .combo: return "Комбинированные"
        case .flow: return "Каскад и воронка"
        case .tree: return "Иерархия"
        case .stat: return "Статистические"
        case .map: return "Карты"
        case .other: return "Биржевые, поверхности, лепестковые"
        }
    }
    var parts: [(title: String, kinds: [ChartKind])] {
        switch self {
        case .column: return [("Гистограмма", [.column, .columnStack, .columnFull]), ("Объёмная гистограмма", [.column3, .columnStack3, .columnFull3, .columnDeep])]
        case .bar: return [("Линейчатая", [.bar, .barStack, .barFull]), ("Объёмная линейчатая", [.bar3, .barStack3, .barFull3])]
        case .line: return [("График", [.line, .lineStack, .lineFull]), ("С точками", [.lineMark, .lineMarkStack, .lineMarkFull]), ("Объёмный график", [.line3])]
        case .area: return [("С областями", [.area, .areaStack, .areaFull]), ("Объёмная с областями", [.area3, .areaStack3, .areaFull3])]
        case .pie: return [("Круговая", [.pie, .pieOf, .barOf]), ("Объёмная и кольцевая", [.pie3, .doughnut])]
        case .scatter: return [("Точечная", [.scatter, .scatterSmoothDots, .scatterSmooth, .scatterLineDots, .scatterLine]), ("Пузырьковая", [.bubble, .bubble3])]
        case .combo: return [("Комбинированная", [.comboLine, .comboSecond, .comboArea])]
        case .flow: return [("Каскад и воронка", [.waterfall, .funnel])]
        case .tree: return [("Иерархия", [.treemap, .sunburst])]
        case .stat: return [("Статистические", [.histogram, .pareto, .box])]
        case .map: return [("Карты", [.map])]
        case .other: return [("Биржевая", [.stock, .stockOpen, .stockVolume, .stockVolumeOpen]), ("Поверхность", [.surface, .surfaceWire, .contour, .contourWire]), ("Лепестковая", [.radar, .radarMark, .radarFill])]
        }
    }
    static func of(_ k: ChartKind) -> ChartGroup { allCases.first { g in g.parts.contains { $0.kinds.contains(k) } } ?? .column }
}

extension ChartSpec {
    static func isRound(_ local: String) -> Bool { ["pieChart", "pie3DChart", "ofPieChart", "doughnutChart"].contains(local) }
    /// Раскладывает столбцы так, как нужно виду: пары «значение и размер», порядок биржевых цен. nil — столбцов не хватает
    static func fitted(_ list: [Series], _ k: ChartKind, _ feed: ChartFeed) -> [Series]? {
        var l: [Series] = []
        for s in list { var a = s; a.sizes = nil; l.append(a); if let z = s.sizes, !k.bubbles { l.append(Series(name: s.sizeName, cats: s.cats, vals: z)) } }
        if k.single { return Array(l.prefix(1)) }
        if k.bubbles {
            if list.contains(where: { $0.sizes != nil }) { return list }
            var out: [Series] = []
            for i in stride(from: 0, to: l.count, by: 2) {
                var a = l[i]
                if i + 1 < l.count { a.sizes = l[i + 1].vals; a.sizeName = l[i + 1].name } else if i > 0 { break } else { a.sizes = a.vals }
                out.append(a)
            }
            return out
        }
        if k.sheetlike { return l.count > 1 && (feed.cells(l[0].vals)?.count ?? 0) > 1 ? l : nil }
        guard k.stocks else { return l }
        let volume = k == .stockVolume || k == .stockVolumeOpen, open = k == .stockOpen || k == .stockVolumeOpen
        let want: [[String]] = (volume ? [["объ", "оборот", "vol"]] : []) + (open ? [["откр", "open"]] : []) + [["макс", "high", "max"], ["мин", "low", "min"], ["закр", "close", "послед"]]
        guard l.count >= want.count else { return nil }
        // По именам столбцов, если они говорящие; иначе по порядку
        let names = l.map { feed.words($0.name ?? "")?.first?.lowercased() ?? $0.text.lowercased() }
        let found = want.map { w in names.firstIndex { n in w.contains { n.contains($0) } } }
        if !found.contains(where: { $0 == nil }), Set(found.compactMap { $0 }).count == want.count { return found.compactMap { $0 }.map { l[$0] } }
        return Array(l.prefix(want.count))
    }
}
