// Вкладка «Конструктор»: сначала готовая тема одним щелчком, рядом оформление, затем его части по отдельности и сама страница.
import AppKit
import SwiftUI

private func paint(_ c: RGBA) -> Color { Color(nsColor: c.ns) }

/// Маленький лист, нарисованный тем же набором, что применится к документу
struct DesignSample: View {
    let d: DesignSet, colors: [RGBA], major: String, minor: String, k: CGFloat, deep: Bool
    private func tone(_ s: ColorSpec?) -> RGBA {
        guard let s = s else { return .black }
        switch s {
        case .rgb(let h): return RGBA(hex: h) ?? .black
        case .theme(let n, let m, let o):
            let i = Looks.slots.firstIndex(of: Book.slot(n)) ?? 0, c = colors.indices.contains(i) ? colors[i] : .black
            if m == 100, o == 0 { return c }
            let h = c.hsl
            return RGBA(h: h.h, s: h.s, l: h.l * Double(m) / 100 + Double(o) / 100, a: 1)
        }
    }
    private func edge(_ t: Trait, _ e: String, _ side: Alignment) -> some View {
        let w = max(0.7, CGFloat(t.thick) * k), on = t.rims.contains(e) && t.fill == nil, flat = e == "top" || e == "bottom"
        return Group { if on { Rectangle().fill(paint(tone(t.rim))).frame(width: flat ? nil : w, height: flat ? w : nil) } }
    }
    private func word(_ s: String, _ t: Trait, _ f: String) -> some View {
        let z = CGFloat(t.size) * k, a: Alignment = t.align == "center" ? .center : .leading
        let line = Text(t.caps || t.small ? s.uppercased() : s).font(Font(Fonts.font(f, Double(z) * (t.small ? 0.85 : 1), bold: t.bold, italic: t.italic) as CTFont)).tracking(CGFloat(t.track) * k).foregroundColor(paint(tone(t.ink))).lineLimit(1).fixedSize()
        return line.padding(.horizontal, t.fill != nil || t.rims.contains("left") ? 3 : 0).padding(.vertical, t.rims.isEmpty ? 0 : 1.5)
            .frame(maxWidth: .infinity, alignment: a)
            .background(t.fill == nil ? Color.clear : paint(tone(t.fill)))
            .overlay(edge(t, "top", .top), alignment: .top).overlay(edge(t, "bottom", .bottom), alignment: .bottom).overlay(edge(t, "left", .leading), alignment: .leading)
    }
    private func lines(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 3.2 * CGFloat(d.body.line)) {
            ForEach(0..<n, id: \.self) { i in
                HStack(spacing: 0) {
                    if i == 0, d.body.first > 0 { Spacer().frame(width: 7) }
                    Capsule().fill(Color.black.opacity(0.22)).frame(maxWidth: .infinity).frame(height: 1.6)
                    if i == n - 1 { Spacer().frame(width: 26) }
                }
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: deep ? 6 : 3.5) {
            word(T("Название"), d.title, major)
            word(T("Заголовок"), d.heads[0], major)
            lines(deep ? 3 : 2)
            if deep { word(T("Подзаголовок"), d.heads[1], major); lines(3) }
            Spacer(minLength: 0)
        }.padding(deep ? 9 : 5.5).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct DesignTile: View {
    @ObservedObject var e: Editor
    let d: DesignSet, on: Bool, deep: Bool
    let after: () -> Void
    init(e: Editor, d: DesignSet, on: Bool, deep: Bool = false, after: @escaping () -> Void = {}) { self.e = e; self.d = d; self.on = on; self.deep = deep; self.after = after }
    var body: some View {
        Button { after(); e.setDesign(d) } label: {
            VStack(spacing: 3) {
                DesignSample(d: d, colors: Looks.slots.map { e.book.themeColor($0) }, major: e.book.major, minor: e.book.minor, k: deep ? 0.55 : 0.33, deep: deep)
                    .frame(width: deep ? 150 : 88, height: deep ? 118 : 48)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Tint.violet : Theme.line, lineWidth: on ? 2 : 0.75))
                Text(T(d.name)).font(.system(size: deep ? 11.5 : 10, weight: on ? .semibold : .regular)).foregroundColor(on ? Tint.violet : .secondary).lineLimit(1).fixedSize()
            }.padding(deep ? 3 : 1)
        }.buttonStyle(RibbonButton(tint: Tint.violet)).help(T(d.name))
    }
}

struct DesignTab: View {
    @ObservedObject var e: Editor
    @State private var themes = false
    @State private var sets = false
    @State private var fonts = false
    @State private var water = false
    @State private var paper = false
    @State private var rim = false
    init(e: Editor) { self.e = e }

    private func strip(_ c: [String], _ w: CGFloat, _ h: CGFloat) -> some View {
        HStack(spacing: 0) { ForEach(4..<10, id: \.self) { i in Rectangle().fill(paint(RGBA(hex: c[i]) ?? .black)).frame(width: w, height: h) } }.clipShape(RoundedRectangle(cornerRadius: 3))
    }
    private var themeGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            DropTitle(T("Тема меняет сразу всё: заголовки, цвета, шрифты и интервалы"))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(162), spacing: 6), count: 4), spacing: 6) {
                ForEach(0..<Looks.themes.count, id: \.self) { i in
                    let t = Looks.themes[i], c = Looks.palettes[t.palette].colors
                    Button { themes = false; e.setTheme(i) } label: {
                        VStack(spacing: 4) {
                            DesignSample(d: DesignSet.byID[t.set] ?? DesignSet.all[0], colors: c.map { RGBA(hex: $0) ?? .black }, major: t.major, minor: t.minor, k: 0.55, deep: true).frame(width: 150, height: 118).overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line))
                            HStack { Text(T(t.name)).font(.system(size: 11.5, weight: .medium)); Spacer(); strip(c, 7, 9) }.frame(width: 148)
                        }.padding(5)
                    }.buttonStyle(RibbonButton(tint: Tint.violet))
                }
            }
        }.padding(12)
    }
    private var setGrid: some View {
        let now = e.current?.id
        return VStack(alignment: .leading, spacing: 8) {
            DropTitle(T("Меняются только стили: Название, Подзаголовок, Заголовки и обычный текст"))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(162), spacing: 6), count: 4), spacing: 6) { ForEach(DesignSet.all) { d in DesignTile(e: e, d: d, on: d.id == now, deep: true) { sets = false } } }
        }.padding(12)
    }

    private func role(_ n: String, _ icon: String, _ t: String, _ shown: String? = nil) -> some View {
        let id = n == "normal" ? e.book.normal : e.book.named(n)?["w:styleId"]
        return Small(icon: icon, help: shown ?? T(t), on: id != nil && e.state.style == id, text: shown ?? T(t), tint: Tint.blue) { e.role(n) }
    }

    @ViewBuilder var body: some View {
        let now = e.current?.id, pal = e.palette, gap = e.gap
        Group2(title: T("Этот абзац — это")) {
            VStack(alignment: .leading, spacing: 0) { role("title", "textformat.size.larger", "Название"); role("subtitle", "textformat.size", "Подзаголовок"); role("normal", "text.alignleft", "Обычный текст") }
            VStack(alignment: .leading, spacing: 0) { role("heading 1", "1.square", "Заголовок 1", Tf("Заголовок %@", "1")); role("heading 2", "2.square", "Заголовок 2", Tf("Заголовок %@", "2")); role("heading 3", "3.square", "Заголовок 3", Tf("Заголовок %@", "3")) }
            Big(icon: "text.magnifyingglass", title: T("Найти заголовки"), tint: Tint.teal) { e.findHeads() }.help(T("Строки, выделенные вручную крупными или жирными буквами, станут настоящими заголовками"))
        }
        Group2(title: T("Всё сразу")) {
            Big(icon: "wand.and.stars", title: T("Темы"), tint: Tint.violet) { themes = true }.popover(isPresented: $themes, arrowEdge: .bottom) { themeGrid }
        }
        Group2(title: T("Оформление")) {
            // Нынешний набор всегда на виду, даже если он в конце списка
            let first = Array(DesignSet.all.prefix(5)), shown = now == nil || first.contains { $0.id == now } ? first : [DesignSet.byID[now!]!] + first.prefix(4)
            HStack(spacing: 2) { ForEach(shown) { d in DesignTile(e: e, d: d, on: d.id == now) } }
            Small(icon: "chevron.down.square", help: T("Все наборы"), tint: Tint.violet) { sets = true }.popover(isPresented: $sets, arrowEdge: .bottom) { setGrid }
        }
        Group2(title: T("По отдельности")) {
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: "paintpalette.fill", text: T("Цвета"), help: T("Цвета темы"), tint: Tint.pink) {
                    DropTitle(T("Цвета темы"))
                    ForEach(0..<Looks.palettes.count, id: \.self) { i in
                        DropRow(title: T(Looks.palettes[i].name) + (pal == i ? "  ✓" : ""), tint: Tint.pink, action: { e.setPalette(i) }) { strip(Looks.palettes[i].colors, 15, 16) }
                    }
                }
                Button { fonts = true } label: {
                    HStack(spacing: 5) { Sym("textformat").font(.system(size: 13)).foregroundColor(Tint.blue).frame(width: 19, height: 18); Text(T("Шрифты")).font(.system(size: 11.5)); Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.secondary) }.padding(.horizontal, 4).frame(height: 22)
                }.buttonStyle(RibbonButton(on: fonts, tint: Tint.blue)).help(T("Шрифты темы")).popover(isPresented: $fonts, arrowEdge: .bottom) { FontPairs(e: e) { fonts = false } }
                Drop(icon: "arrow.up.and.down.text.horizontal", text: T("Интервалы"), help: T("Интервалы между абзацами и строками"), tint: Tint.teal) {
                    DropTitle(T("Интервалы во всём документе"))
                    ForEach(0..<Looks.gaps.count, id: \.self) { i in
                        let g = Looks.gaps[i], on = abs(gap.after - g.after) < 0.3 && abs(gap.line - g.line) < 0.02
                        DropRow(title: T(g.name) + (on ? "  ✓" : ""), tint: Tint.teal, action: { e.setGap(g.after, g.line) }) { GapSample(after: g.after, line: g.line) }
                    }
                }
            }
        }
        Group2(title: T("Страница")) {
            Big(icon: "drop.triangle", title: T("Подложка"), tint: Tint.steel, on: e.water != nil) { water = true }.popover(isPresented: $water, arrowEdge: .bottom) { WaterPanel(e: e) { water = false } }
            Big(icon: "paintbrush.fill", title: T("Цвет страницы"), tint: Tint.orange, on: e.book.paper != nil) { paper = true }.popover(isPresented: $paper, arrowEdge: .bottom) { PaperPanel(e: e) { paper = false } }
            Big(icon: "square.dashed.inset.filled", title: T("Рамка"), tint: Tint.green, on: e.rim != nil) { rim = true }.popover(isPresented: $rim, arrowEdge: .bottom) { RimPanel(e: e) }
        }
        Group2(title: T("Новые документы")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "checkmark.seal.fill", help: T("Новые документы будут начинаться с этого вида"), text: T("Начинать с этого вида"), tint: Tint.green) { e.keepForNew() }
                if Editor.hasStart { Small(icon: "arrow.counterclockwise", help: T("Вернуть новым документам обычный вид"), text: T("Вернуть обычный"), tint: Tint.gray) { e.forgetNew() } }
            }
        }
    }
}

private struct GapSample: View {
    let after: Double, line: Double
    var body: some View {
        VStack(spacing: CGFloat(after) * 0.45 + 1.5) {
            ForEach(0..<2, id: \.self) { _ in VStack(spacing: CGFloat(line) * 2.2) { ForEach(0..<2, id: \.self) { _ in Capsule().frame(width: 30, height: 1.6) } } }
        }.frame(width: 34, height: 26)
    }
}

/// Пара шрифтов: готовая или своя
private struct FontPairs: View {
    @ObservedObject var e: Editor
    let close: () -> Void
    @State private var major: String
    @State private var minor: String
    init(e: Editor, close: @escaping () -> Void) { self.e = e; self.close = close; _major = State(initialValue: e.book.major); _minor = State(initialValue: e.book.minor) }
    private func menu(_ t: String, _ v: Binding<String>) -> some View {
        let all = FontList.all().map { $0.family }
        return HStack { Text(T(t)).font(.system(size: 12)).frame(width: 76, alignment: .leading); Picker("", selection: v) { ForEach(all.contains(v.wrappedValue) ? all : [v.wrappedValue] + all, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 190) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            DropTitle(T("Заголовки + текст"))
            ForEach(0..<Looks.fonts.count, id: \.self) { i in
                let f = Looks.fonts[i], on = f.0 == e.book.major && f.1 == e.book.minor
                Button { close(); e.setFonts(f.0, f.1) } label: {
                    HStack(spacing: 10) {
                        Text("Аа").font(Font(Fonts.font(f.0, 17, bold: true, italic: false) as CTFont)).foregroundColor(Tint.blue).frame(width: 34)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(f.0).font(Font(Fonts.font(f.0, 12.5, bold: true, italic: false) as CTFont))
                            Text(f.1).font(Font(Fonts.font(f.1, 11, bold: false, italic: false) as CTFont)).foregroundColor(.secondary)
                        }
                        Spacer()
                        if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundColor(Tint.blue) }
                    }.padding(.horizontal, 7).frame(width: 278, height: 36)
                }.buttonStyle(RibbonButton(tint: Tint.blue))
            }
            Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 5)
            menu("Заголовки", $major)
            menu("Текст", $minor)
            HStack { Spacer(); Button(T("Применить")) { close(); e.setFonts(major, minor) }.controlSize(.small) }.padding(.top, 5)
        }.padding(10).frame(width: 300)
    }
}

/// Подложка: готовые слова, свой текст или рисунок
private struct WaterPanel: View {
    @ObservedObject var e: Editor
    let close: () -> Void
    @State private var text = Habit.text("water.text") ?? ""
    @State private var diagonal = Habit.flag("water.diagonal", true)
    @State private var color = Habit.text("water.color") ?? "BFBFBF"
    @State private var alpha = Habit.number("water.alpha", 0.5)
    init(e: Editor, close: @escaping () -> Void) { self.e = e; self.close = close }
    private static let words = ["ЧЕРНОВИК", "ОБРАЗЕЦ", "КОНФИДЕНЦИАЛЬНО", "НЕ КОПИРОВАТЬ", "СРОЧНО", "КОПИЯ"]
    private static let inks = ["BFBFBF", "7F9CC9", "E08A8A", "8FBF9A", "D9B36C"]
    private func use(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Habit.set("water.diagonal", diagonal); Habit.set("water.color", color as String?); Habit.set("water.alpha", alpha)
        close()
        e.setWater(Water(text: t, diagonal: diagonal, color: RGBA(hex: color) ?? .black, alpha: alpha, font: e.book.major))
    }
    private func sheet(_ s: String) -> some View {
        ZStack {
            Color.white
            VStack(spacing: 5) { ForEach(0..<9, id: \.self) { _ in Capsule().fill(Color.black.opacity(0.13)).frame(height: 1.4) } }.padding(.horizontal, 9)
            Text(s).font(.system(size: 30, weight: .medium)).minimumScaleFactor(0.1).lineLimit(1).foregroundColor(paint(RGBA(hex: color) ?? .black).opacity(min(1, alpha + 0.25))).frame(width: diagonal ? 88 : 68).rotationEffect(.degrees(diagonal ? -45 : 0))
        }.frame(width: 78, height: 98).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                Picker("", selection: $diagonal) { Text(T("Наискосок")).tag(true); Text(T("Прямо")).tag(false) }.pickerStyle(.segmented).labelsHidden().frame(width: 170)
                HStack(spacing: 5) { ForEach(WaterPanel.inks, id: \.self) { c in Button { color = c } label: { Circle().fill(paint(RGBA(hex: c) ?? .black)).frame(width: 17, height: 17).overlay(Circle().stroke(color == c ? Color.primary : Color.clear, lineWidth: 1.5).padding(-2.5)) }.buttonStyle(.plain).frame(width: 23, height: 23) } }
            }
            HStack(spacing: 8) { Text(T("Бледнее")).font(.system(size: 11)).foregroundColor(.secondary); Slider(value: $alpha, in: 0.15...1).controlSize(.small); Text(T("Ярче")).font(.system(size: 11)).foregroundColor(.secondary) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(96), spacing: 6), count: 3), spacing: 6) {
                ForEach(WaterPanel.words, id: \.self) { w in
                    Button { use(T(w)) } label: { VStack(spacing: 4) { sheet(T(w)); Text(T(w).capitalized).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7) }.padding(4).frame(width: 94) }.buttonStyle(RibbonButton(tint: Tint.steel))
                }
            }
            HStack(spacing: 6) {
                TextField(T("Свой текст"), text: $text).textFieldStyle(.roundedBorder).onSubmit { Habit.set("water.text", text as String?); use(text) }
                Button(T("Поставить")) { Habit.set("water.text", text as String?); use(text) }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack {
                Button { close(); DispatchQueue.main.async { e.waterPicture() } } label: { Label(T("Рисунок…"), systemImage: "photo") }
                Spacer()
                if e.water != nil { Button { close(); e.setWater(nil) } label: { Label(T("Убрать подложку"), systemImage: "trash") } }
            }
        }.padding(14).frame(width: 326)
    }
}

private struct PaperPanel: View {
    @ObservedObject var e: Editor
    let close: () -> Void
    init(e: Editor, close: @escaping () -> Void) { self.e = e; self.close = close }
    // Светлые оттенки, на которых чёрный текст читается без усилий
    private static let soft = [("Слоновая кость", "FFFBF0"), ("Сепия", "F6ECD9"), ("Лён", "F3EFE6"), ("Мята", "EDF7F0"), ("Небо", "EDF4FB"), ("Лаванда", "F3F0FA"), ("Роза", "FCF0F2"), ("Серый", "F2F2F2")]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                Text(T("Спокойная бумага")).font(.system(size: 11, weight: .semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(54), spacing: 6.6), count: 4), alignment: .leading, spacing: 7) {
                    ForEach(PaperPanel.soft, id: \.1) { p in
                        let on = e.book.paper?.hex == p.1
                        Button { close(); e.paperColor(.rgb(p.1)) } label: {
                            RoundedRectangle(cornerRadius: 5).fill(paint(RGBA(hex: p.1) ?? .white)).overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Tint.orange : Theme.line, lineWidth: on ? 2 : 1)).frame(width: 54, height: 34)
                        }.buttonStyle(.plain).help(T(p.0))
                    }
                }
            }.padding(.horizontal, 12).padding(.top, 12)
            Palette(e: e, none: T("Без цвета")) { c in close(); e.paperColor(c) }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(alignment: .top, spacing: 7) {
                Sym("printer").font(.system(size: 11)).foregroundColor(.secondary)
                Text(T("На печать цвет страницы не выводится, в PDF он остаётся")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 12).padding(.vertical, 11)
        }.frame(width: 260).background(Theme.bar)
    }
}

private struct RimPanel: View {
    @ObservedObject var e: Editor
    @State private var r: PageRim
    init(e: Editor) { self.e = e; _r = State(initialValue: e.rim ?? PageRim()) }
    private func set(_ f: (inout PageRim) -> Void) { f(&r); e.pageRim(r) }
    private var sheet: some View {
        Canvas { g, z in
            g.fill(Path(CGRect(origin: .zero, size: z)), with: .color(.white))
            for i in 0..<9 { g.fill(Path(CGRect(x: 24, y: 28 + Double(i) * 9, width: i == 8 ? 34 : 62, height: 1.6)), with: .color(.black.opacity(0.16))) }
            let d: CGFloat = r.text ? 17 : 7
            g.withCGContext { cg in r.draw(CGRect(origin: .zero, size: z).insetBy(dx: d, dy: d), cg, k: 0.8) }
        }.frame(width: 110, height: 138).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line))
    }
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 8) {
                sheet
                if e.rim == nil { Button(T("Поставить рамку")) { e.pageRim(r) }.controlSize(.small) } else { Button { e.pageRim(nil) } label: { Label(T("Убрать рамку"), systemImage: "trash") }.controlSize(.small) }
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 3) {
                    ForEach(PageRim.kinds, id: \.0) { k in
                        Button { set { $0.kind = k.0 } } label: {
                            Canvas { g, z in var p = PageRim(); p.kind = k.0; p.width = 1.5; p.color = "2F8F57"; g.withCGContext { cg in p.draw(CGRect(origin: .zero, size: z).insetBy(dx: 5, dy: 5), cg) } }.frame(width: 40, height: 34)
                        }.buttonStyle(RibbonButton(on: r.kind == k.0, tint: Tint.green)).help(T(k.1))
                    }
                }
                HStack(spacing: 8) {
                    Text(T("Толщина")).font(.system(size: 12)); Spacer()
                    Picker("", selection: Binding(get: { r.width }, set: { v in set { $0.width = v } })) { ForEach([0.5, 1, 1.5, 2.25, 3, 4.5, 6], id: \.self) { Text(String(format: "%g ", $0) + T("пт")).tag($0) } }.labelsHidden().frame(width: 90)
                    ColorButton(e: e, icon: "pencil", help: T("Цвет рамки"), key: "rim", first: .rgb("000000")) { c in if let c = c { set { $0.color = e.book.rgb(c).hex } } }
                }
                HStack(spacing: 8) {
                    Text(T("Где")).font(.system(size: 12)); Spacer()
                    Picker("", selection: Binding(get: { r.text }, set: { v in set { $0.text = v; $0.space = v ? 10 : 24 } })) { Text(T("По краю листа")).tag(false); Text(T("Вокруг текста")).tag(true) }.labelsHidden().frame(width: 160)
                }
                HStack(spacing: 8) {
                    Text(T("Отступ")).font(.system(size: 12))
                    Slider(value: $r.space, in: 0...31, step: 1) { on in if !on { e.pageRim(r) } }.controlSize(.small)
                    Text(String(format: "%.0f ", r.space) + T("пт")).font(.system(size: 11).monospacedDigit()).frame(width: 36, alignment: .trailing)
                }
                HStack(spacing: 8) {
                    Text(T("Страницы")).font(.system(size: 12)); Spacer()
                    Picker("", selection: Binding(get: { r.pages }, set: { v in set { $0.pages = v } })) { Text(T("Все")).tag(""); Text(T("Только первая")).tag("firstPage"); Text(T("Все, кроме первой")).tag("notFirstPage") }.labelsHidden().frame(width: 160)
                }
            }.frame(width: 238)
        }.padding(14)
    }
}
