// Окно диаграммы: таблица с числами, вид, подписи и сразу готовая картинка рядом
import AppKit
import SwiftUI

final class ChartModel: ObservableObject {
    @Published var cats: [String]
    @Published var names: [String]
    @Published var cells: [[String]]                                       // по строкам
    @Published var src: [Int?]
    @Published var look: ChartData { didSet { soon() } }                    // всё, кроме чисел
    @Published private(set) var preview: NSImage?
    private let book: Book, space: XNode, box: CGSize
    let old: ChartData
    private var wait: DispatchWorkItem?

    init(_ b: Book, _ s: XNode, _ z: CGSize, _ data: ChartData) {
        book = b; space = s; box = z; old = data
        cats = data.cats; names = data.names; src = data.src; look = data
        cells = data.cats.indices.map { r in data.vals.map { ChartModel.text($0[r], data.percent) } }
        draw()
    }

    private static let form: NumberFormatter = { let f = NumberFormatter(); f.numberStyle = .decimal; f.usesGroupingSeparator = false; f.maximumFractionDigits = 10; f.locale = Locale(identifier: Loc.english ? "en_US" : "ru_RU"); return f }()
    static func text(_ v: Double?, _ percent: Bool) -> String { v.map { (form.string(from: NSNumber(value: percent ? $0 * 100 : $0)) ?? "") + (percent ? "%" : "") } ?? "" }
    /// «1 250,5», «1250.5», «45%», «1,250.50 ₽»
    static func number(_ s: String) -> Double? {
        var t = s.filter { !$0.isWhitespace && !"₽$€£".contains($0) }
        let share = t.hasSuffix("%")
        if share { t.removeLast() }
        t = t.replacingOccurrences(of: "−", with: "-")
        if let c = t.lastIndex(of: ","), let p = t.lastIndex(of: ".") { t = c > p ? t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") : t.replacingOccurrences(of: ",", with: "") }
        else if t.filter({ $0 == "," }).count > 1 { t = t.replacingOccurrences(of: ",", with: "") } else { t = t.replacingOccurrences(of: ",", with: ".") }
        guard let v = Double(t), v.isFinite else { return nil }
        return share ? v / 100 : v
    }
    var isBad: Bool { cells.contains { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty && ChartModel.number($0) == nil } } }
    var isEmpty: Bool { !cells.contains { $0.contains { ChartModel.number($0) != nil } } }

    var data: ChartData {
        var d = look
        d.cats = cats; d.names = names; d.src = src
        d.percent = cells.contains { $0.contains { $0.contains("%") } }
        let share = d.percent
        func value(_ s: String) -> Double? { ChartModel.number(s).map { share && !s.contains("%") ? $0 / 100 : $0 } }     // рядом с долями и число без знака процента — тоже процент
        d.vals = names.indices.map { c in cells.map { value($0[c]) } }
        return d
    }

    func soon() {
        wait?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.draw() }
        wait = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }
    private func draw() {
        guard !cats.isEmpty, !names.isEmpty else { return }
        let new = data, t = new == old ? space : ChartData.apply(space, old, new, rid: "", fresh: false)
        preview = Chart(book, t).image(Double(box.width), Double(box.height))
    }

    // Строки и столбцы
    func addRow(_ i: Int) { cats.insert("", at: i); cells.insert(names.map { _ in "" }, at: i); soon() }
    func dropRow(_ i: Int) { guard cats.count > 1 else { NSSound.beep(); return }; cats.remove(at: i); cells.remove(at: i); soon() }
    func addColumn() { names.append(Tf("Ряд %@", String(names.count + 1))); src.append(nil); for r in cells.indices { cells[r].append("") }; soon() }
    func dropColumn(_ i: Int) { guard names.count > 1 else { NSSound.beep(); return }; names.remove(at: i); src.remove(at: i); for r in cells.indices { cells[r].remove(at: i) }; soon() }
    func turn() {
        let t = names.indices.map { c in cells.map { $0[c] } }
        (cats, names) = (names, cats)
        cells = t
        src = names.indices.map { $0 < old.names.count ? $0 : nil }
        soon()
    }

    /// Таблица из буфера обмена: из Excel, Numbers, Google Таблиц или Word
    func paste() {
        guard let s = NSPasteboard.general.string(forType: .string) else { NSSound.beep(); return }
        var rows = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n").map { $0.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) } }
        while let l = rows.last, l.allSatisfy({ $0.isEmpty }) { rows.removeLast() }
        let w = rows.map { $0.count }.max() ?? 0
        guard !rows.isEmpty, rows.count * w > 1, rows.count <= 1000, w <= 60 else { NSSound.beep(); return }
        rows = rows.map { $0 + [String](repeating: "", count: w - $0.count) }
        func num(_ x: String) -> Bool { ChartModel.number(x) != nil }
        let corner = rows[0][0].isEmpty
        let side = w > 1 && (corner || rows.dropFirst().contains { !$0[0].isEmpty && !num($0[0]) })
        let head = rows.count > 1 && (corner || rows[0].dropFirst(side ? 1 : 0).contains { !$0.isEmpty && !num($0) })
        let body = head ? Array(rows.dropFirst()) : rows
        names = head ? Array(rows[0].dropFirst(side ? 1 : 0)) : (0..<(w - (side ? 1 : 0))).map { Tf("Ряд %@", String($0 + 1)) }
        cats = side ? body.map { $0[0] } : body.indices.map { String($0 + 1) }
        cells = body.map { Array($0.dropFirst(side ? 1 : 0)) }
        src = names.indices.map { $0 < old.names.count ? $0 : nil }
        soon()
    }
}

struct ChartView: View {
    @ObservedObject var m: ChartModel
    let fresh: Bool, done: () -> Void, cancel: () -> Void

    private func cell(_ v: Binding<String>, _ w: CGFloat, bold: Bool = false, bad: Bool = false) -> some View {
        TextField("", text: Binding(get: { v.wrappedValue }, set: { v.wrappedValue = $0; m.soon() })).textFieldStyle(.plain).font(.system(size: 12.5, weight: bold ? .semibold : .regular)).padding(.horizontal, 7).frame(width: w, height: 27)
            .background(bad ? Tint.red.opacity(0.18) : (bold ? Theme.side : Theme.card)).overlay(Rectangle().stroke(Theme.line, lineWidth: 0.5))
    }
    private func bad(_ s: String) -> Bool { !s.trimmingCharacters(in: .whitespaces).isEmpty && ChartModel.number(s) == nil }
    /// Привязки проверяют границы: строку могли удалить, пока поле ещё на экране
    private func value(_ r: Int, _ c: Int) -> Binding<String> { Binding(get: { r < m.cells.count && c < m.cells[r].count ? m.cells[r][c] : "" }, set: { if r < m.cells.count, c < m.cells[r].count { m.cells[r][c] = $0 } }) }
    private func cat(_ r: Int) -> Binding<String> { Binding(get: { r < m.cats.count ? m.cats[r] : "" }, set: { if r < m.cats.count { m.cats[r] = $0 } }) }
    private func name(_ c: Int) -> Binding<String> { Binding(get: { c < m.names.count ? m.names[c] : "" }, set: { if c < m.names.count { m.names[c] = $0 } }) }
    private func cross(_ help: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundColor(Tint.red.opacity(0.8)).frame(width: 20, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).help(T(help)) }

    private var table: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 24 + 130, height: 18)
                    ForEach(m.names.indices, id: \.self) { c in
                        HStack(spacing: 0) { Spacer(); if !m.look.kind.round { RoundedRectangle(cornerRadius: 2).fill(Tint.violet.opacity(0.5)).frame(width: 22, height: 4) }; Spacer(); cross("Удалить ряд") { m.dropColumn(c) } }.frame(width: 96, height: 18)
                    }
                }
                HStack(spacing: 0) {
                    Color.clear.frame(width: 24, height: 27)
                    Rectangle().fill(Theme.side).frame(width: 130, height: 27).overlay(Rectangle().stroke(Theme.line, lineWidth: 0.5))
                    ForEach(m.names.indices, id: \.self) { c in cell(name(c), 96, bold: true) }
                    Button { m.addColumn() } label: { Sym("plus.circle.fill").foregroundColor(Tint.green).frame(width: 28, height: 27) }.buttonStyle(.plain).help(T("Добавить ряд"))
                }
                ForEach(m.cats.indices, id: \.self) { r in
                    HStack(spacing: 0) {
                        cross("Удалить строку") { m.dropRow(r) }.frame(width: 24)
                        cell(cat(r), 130, bold: true)
                        ForEach(m.names.indices, id: \.self) { c in cell(value(r, c), 96, bad: bad(value(r, c).wrappedValue)) }
                    }
                }
                Button { m.addRow(m.cats.count) } label: { HStack(spacing: 6) { Sym("plus.circle.fill").foregroundColor(Tint.green); Text(T("Добавить строку")).font(.system(size: 11.5)) }.frame(height: 28).padding(.leading, 26) }.buttonStyle(.plain)
            }.padding(10)
        }.background(RoundedRectangle(cornerRadius: 9).fill(Theme.side)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line, lineWidth: 0.75))
    }
    private func kind(_ k: ChartKind) -> some View {
        let on = m.look.kind == k
        return Button { m.look.kind = k; if k.round, m.look.legend.isEmpty { m.look.legend = "b" } } label: {
            ChartSample(kind: k, on: on).frame(width: 46, height: 32).padding(5)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Tint.violet.opacity(0.18) : Theme.card)).overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Tint.violet : Theme.line, lineWidth: on ? 2 : 0.75)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(T(k.title))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Sym("chart.bar.xaxis").font(.system(size: 20)).foregroundColor(Tint.violet)
                Text(T(fresh ? "Новая диаграмма" : "Данные диаграммы")).font(.system(size: 15, weight: .bold))
                Spacer()
                Button { m.paste() } label: { Label(T("Вставить таблицу из буфера"), systemImage: "doc.on.clipboard") }.help(T("Скопируйте ячейки в Excel, Numbers или Google Таблицах и нажмите эту кнопку"))
                Button { m.turn() } label: { Label(T("Поменять строки и столбцы"), systemImage: "arrow.triangle.swap") }
            }
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { ForEach(ChartKind.allCases, id: \.self) { kind($0) } }.padding(2) }
            HStack(alignment: .top, spacing: 14) {
                table.frame(minWidth: 380)
                VStack(alignment: .leading, spacing: 10) {
                    ZStack { RoundedRectangle(cornerRadius: 9).fill(Color.white); if let i = m.preview { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).padding(8) } }.frame(height: 270).overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line, lineWidth: 0.75))
                    HStack(spacing: 8) { Sym("textformat").foregroundColor(Tint.blue).frame(width: 18); TextField(T("Заголовок диаграммы"), text: $m.look.title).textFieldStyle(.roundedBorder) }
                    HStack(spacing: 8) {
                        Sym("list.bullet.rectangle").foregroundColor(Tint.violet).frame(width: 18); Text(T("Легенда")).font(.system(size: 12)); Spacer()
                        Picker("", selection: $m.look.legend) { Text(T("Нет")).tag(""); Text(T("Снизу")).tag("b"); Text(T("Сверху")).tag("t"); Text(T("Справа")).tag("r"); Text(T("Слева")).tag("l") }.labelsHidden().frame(width: 130)
                    }
                    Toggle(T(m.look.kind.round ? "Проценты на долях" : "Числа на диаграмме"), isOn: $m.look.labels).toggleStyle(.checkbox).font(.system(size: 12))
                    if !m.look.kind.round { Toggle(T("Линии сетки"), isOn: $m.look.grid).toggleStyle(.checkbox).font(.system(size: 12)) }
                    if m.look.kind.round, m.names.count > 1 { Label(T("Круговая диаграмма показывает только первый ряд"), systemImage: "info.circle").font(.system(size: 11)).foregroundColor(.secondary) }
                    if m.isBad { Label(T("В красных ячейках не число: они не попадут в диаграмму"), systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundColor(Tint.red) }
                }.frame(width: 390)
            }
            HStack {
                Text(T("Tab — следующая ячейка. Доли пишите со знаком %")).font(.system(size: 11)).foregroundColor(.secondary)
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction).disabled(m.isEmpty)
            }
        }.padding(16).background(Theme.bar)
    }
}

/// Маленький рисунок вида диаграммы
struct ChartSample: View {
    let kind: ChartKind, on: Bool
    private static let a: [CGFloat] = [0.55, 0.85, 0.40, 0.70], b: [CGFloat] = [0.35, 0.50, 0.75, 0.45]
    var body: some View {
        Canvas { g, z in
            let one = GraphicsContext.Shading.color(Tint.violet), two = GraphicsContext.Shading.color(Tint.teal.opacity(0.85)), w = z.width, h = z.height
            func rect(_ x: CGFloat, _ y: CGFloat, _ ww: CGFloat, _ hh: CGFloat, _ s: GraphicsContext.Shading) { g.fill(Path(CGRect(x: x, y: y, width: ww, height: hh)), with: s) }
            func line(_ v: [CGFloat], close: Bool) -> Path {
                var p = Path()
                for (i, k) in v.enumerated() { let q = CGPoint(x: w * CGFloat(i) / 3, y: h * (1 - k)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } }
                if close { p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.closeSubpath() }
                return p
            }
            let sum = zip(ChartSample.a, ChartSample.b).map { ($0 + $1) * 0.62 }
            switch kind {
            case .column, .columnStack, .columnFull:
                for i in 0..<4 {
                    let x = w * CGFloat(i) / 4, p = ChartSample.a[i], q = ChartSample.b[i]
                    if kind == .column { rect(x + 1, h * (1 - p), w * 0.09, h * p, one); rect(x + 1 + w * 0.10, h * (1 - q), w * 0.09, h * q, two) } else {
                        let k: CGFloat = kind == .columnFull ? 1 / (p + q) : 0.62
                        rect(x + 2, h * (1 - p * k), w * 0.16, h * p * k, one); rect(x + 2, h * (1 - (p + q) * k), w * 0.16, h * q * k, two)
                    }
                }
            case .bar, .barStack:
                for i in 0..<3 {
                    let y = h * CGFloat(i) / 3, p = ChartSample.a[i], q = ChartSample.b[i]
                    if kind == .bar { rect(0, y + 1, w * p, h * 0.12, one); rect(0, y + 1 + h * 0.13, w * q, h * 0.12, two) } else { rect(0, y + 2, w * p * 0.62, h * 0.21, one); rect(w * p * 0.62, y + 2, w * q * 0.62, h * 0.21, two) }
                }
            case .line, .lineMark:
                g.stroke(line(ChartSample.a, close: false), with: one, lineWidth: 2); g.stroke(line(ChartSample.b, close: false), with: two, lineWidth: 2)
                if kind == .lineMark { for (i, k) in ChartSample.a.enumerated() { g.fill(Path(ellipseIn: CGRect(x: w * CGFloat(i) / 3 - 2.6, y: h * (1 - k) - 2.6, width: 5.2, height: 5.2)), with: one) } }
            case .area: g.fill(line(ChartSample.a, close: true), with: one); g.fill(line(ChartSample.b.map { $0 * 0.7 }, close: true), with: two)
            case .areaStack: g.fill(line(sum, close: true), with: two); g.fill(line(ChartSample.a.map { $0 * 0.62 }, close: true), with: one)
            case .pie, .doughnut:
                let c = CGPoint(x: w / 2, y: h / 2), r = min(w, h) / 2
                for (from, to, s) in [(-90.0, 60.0, one), (60.0, 180.0, two), (180.0, 270.0, GraphicsContext.Shading.color(Tint.orange))] {
                    var p = Path()
                    if kind == .doughnut {
                        p.addArc(center: c, radius: r * 0.8, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
                        g.stroke(p, with: s, lineWidth: r * 0.4)
                    } else {
                        p.move(to: c); p.addArc(center: c, radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false); p.closeSubpath()
                        g.fill(p, with: s)
                    }
                }
            }
        }
    }
}

struct ChartGallery: View {
    let pick: (ChartKind) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DropTitle(T("Вид диаграммы"))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 8), count: 4), spacing: 8) {
                ForEach(ChartKind.allCases, id: \.self) { k in
                    Button { dismiss(); pick(k) } label: {
                        VStack(spacing: 5) { ChartSample(kind: k, on: false).frame(width: 58, height: 38); Text(T(k.title)).font(.system(size: 10.5)).multilineTextAlignment(.center).lineLimit(2).frame(height: 27, alignment: .top) }.padding(.top, 7).frame(width: 104)
                    }.buttonStyle(RibbonButton(tint: Tint.violet))
                }
            }
        }.padding(10)
    }
}

extension Editor {
    /// Выбранная диаграмма: на листе или в строке
    private var chartNode: XNode? {
        if let s = spot { return s.box.chart ? s.box.node : nil }
        return pictureBox.flatMap { $0.chart ? $0.node : nil }
    }
    private var chartPart: String? { chartNode.flatMap { Chart.part($0, book.pack, now.part) } }
    /// Данные выбранной диаграммы; nil — такой вид здесь не правится
    var chart: ChartData? { chartPart.flatMap { ChartData.read(book.pack.tree($0)) } }
    var hasChart: Bool { chartNode != nil }

    func addChart(_ k: ChartKind) {
        if wholeNote { unpick() }
        var d = ChartData.sample
        d.kind = k
        if k.round { d.cats = [T("Первая доля"), T("Вторая доля"), T("Третья доля")]; d.names = [T("Доли")]; d.vals = [[50, 30, 20]]; d.src = [nil]; d.labels = true }
        let id = book.pack.addRel(now.part, kind: "chart", target: book.pack.addChart(d)), room = store.path(sel.location).cell.map { $0.width - 12 } ?? now.room
        let w = max(120, min(room, 440)), h = w * 0.58, num = FBox.fresh()
        let n = XNode.make("<w:drawing><wp:inline xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"\(emu(w))\" cy=\"\(emu(h))\"/><wp:docPr id=\"\(num)\" name=\"Chart \(num)\"/><wp:cNvGraphicFramePr/><a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" r:id=\"\(id)\"/></a:graphicData></a:graphic></wp:inline></w:drawing>")
        if home, store.path(sel.location).cell == nil { dropFloat(n) } else {
            let at = sel.location
            put(piece("\u{FFFC}", [.dxObj: OBox(W("r", nil, [], [n])), .attachment: Art.object(n, book, now.part, room)]), "Диаграмма")
            pane?.setSelectedRange(NSRange(location: at, length: 1))
        }
        editChart(fresh: true)
    }
    func editChart(fresh: Bool = false) {
        guard let part = chartPart, let old = chart, let t = book.pack.tree(part), let win = pane?.window ?? scroll?.window else { NSSound.beep(); return }
        let m = ChartModel(book, t, state.box.width > 1 ? state.box : CGSize(width: 440, height: 255), old), v = win.contentView?.bounds.size ?? NSSize(width: 1080, height: 720)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: min(1080, max(820, v.width - 40)), height: min(720, max(520, v.height - 40))), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: ChartView(m: m, fresh: fresh, done: { [weak self] in
            guard let e = self else { return }
            let new = m.data
            if e.book.pack.chartLoses(part, old, new) {
                let a = NSAlert()
                a.messageText = T("Таблица внутри диаграммы будет собрана заново")
                a.informativeText = T("В ней есть формулы, другие листы или лишние ячейки. Останутся только подписи и числа, которые видны здесь. ⌘Z вернёт прежнюю.")
                a.addButton(withTitle: T("Собрать заново")); a.addButton(withTitle: T("Отмена"))
                if a.runModal() != .alertFirstButtonReturn { return }
            }
            close()
            if new != old { e.setChart(old, new) }
        }, cancel: { close() }))
        win.beginSheet(w)
    }
    func setChart(_ old: ChartData, _ new: ChartData) {
        guard new != old, let part = chartPart, let p = book.pack.newChart(part, old, new) else { return }
        let id = book.pack.addRel(now.part, kind: "chart", target: p)
        rewrite("Диаграмма") { n in
            guard let c = Chart.link(n) else { return }
            c.attrs = c.attrs.map { $0.k.hasSuffix(":id") ? (k: $0.k, v: id) : $0 }
        }
    }
    /// Одна перемена вида прямо с ленты
    func tuneChart(_ f: (inout ChartData) -> Void) {
        guard let old = chart else { NSSound.beep(); return }
        var d = old
        f(&d)
        setChart(old, d)
    }
}

struct ChartGroup: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        if let d = e.chart {
            Group2(title: T("Диаграмма")) {
                Big(icon: "tablecells.badge.ellipsis", title: T("Изменить данные"), tint: Tint.violet) { e.editChart() }
                Drop(icon: "chart.bar.fill", text: T("Вид"), help: T("Вид диаграммы"), tint: Tint.violet) { ChartGallery { k in e.tuneChart { $0.kind = k } } }
                VStack(alignment: .leading, spacing: 2) {
                    Small(icon: "number", help: T("Числа на диаграмме"), on: d.labels, text: T("Числа"), tint: Tint.blue) { e.tuneChart { $0.labels.toggle() } }
                    Small(icon: "list.bullet.rectangle", help: T("Легенда"), on: !d.legend.isEmpty, text: T("Легенда"), tint: Tint.violet) { e.tuneChart { $0.legend = $0.legend.isEmpty ? "b" : "" } }
                    if !d.kind.round { Small(icon: "line.3.horizontal", help: T("Линии сетки"), on: d.grid, text: T("Сетка"), tint: Tint.gray) { e.tuneChart { $0.grid.toggle() } } }
                }
            }
        }
    }
}
