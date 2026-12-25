// Окно «Символы»: разделы, поиск по русским названиям, крупный образец. Щелчок вставляет знак, окно остаётся открытым.
import AppKit
import SwiftUI

enum Signs {
    struct Sign: Identifiable, Hashable { let c: String, name: String; var id: String { c } }
    struct Page: Identifiable { let name: String, icon: String, tint: Color, list: [Sign]; var id: String { name } }

    private static func list(_ s: String) -> [Sign] {
        s.components(separatedBy: ";").compactMap { x in
            // Первый «=» ищется после самого знака: знаком может быть и он сам
            guard let c = x.first, let k = x.dropFirst().firstIndex(of: "=") else { return nil }
            return Sign(c: k == x.index(after: x.startIndex) ? String(c) : String(x[..<k]), name: String(x[x.index(after: k)...]))
        }
    }
    /// Знаки подряд по кодам: название берётся из Юникода
    private static func run(_ r: [ClosedRange<UInt32>]) -> [Sign] {
        r.flatMap { $0 }.compactMap { UnicodeScalar($0) }.filter { $0.properties.generalCategory != .unassigned && $0.properties.generalCategory != .control }.map { Sign(c: String($0), name: title(String($0))) }
    }
    static func title(_ c: String) -> String { c.unicodeScalars.map { ($0.properties.name ?? "").lowercased() }.joined(separator: " + ") }

    static let pages: [Page] = [
        Page(name: "Частые", icon: "star.fill", tint: Tint.orange, list: list("«=кавычка-ёлочка открывающая;»=кавычка-ёлочка закрывающая;„=кавычка-лапка открывающая;“=кавычка-лапка закрывающая;”=английская кавычка закрывающая;—=длинное тире;–=короткое тире, диапазон;−=минус;…=многоточие;№=номер;§=параграф;©=авторское право, копирайт;®=зарегистрированный знак;™=товарный знак;°=градус;±=плюс-минус;×=умножить;÷=разделить;≈=приблизительно равно;≠=не равно;≤=меньше или равно;≥=больше или равно;‰=промилле;₽=рубль;$=доллар;€=евро;·=точка посередине;•=маркер, точка;→=стрелка вправо;←=стрелка влево;✓=галочка;✗=крестик;²=квадрат, вторая степень;³=куб, третья степень;½=одна вторая, половина;¼=одна четвёртая;¾=три четверти;′=минута, фут, штрих;″=секунда, дюйм")),
        Page(name: "Пробелы и невидимые", icon: "space", tint: Tint.gray, list: list("\u{A0}=неразрывный пробел;\u{202F}=узкий неразрывный пробел;\u{2009}=тонкий пробел;\u{2003}=широкий пробел, круглая;\u{2002}=средний пробел, полукруглая;\u{2011}=неразрывный дефис;\u{AD}=мягкий перенос;\u{200B}=место возможного переноса, нулевой пробел") + [Sign(c: "\u{301}", name: "знак ударения, ставится после буквы")]),
        Page(name: "Математика", icon: "sum", tint: Tint.blue, list: list("+=плюс;−=минус;±=плюс-минус;∓=минус-плюс;×=умножить;·=умножить, точка;÷=разделить;∕=дробная черта;==равно;≠=не равно;≈=приблизительно равно;≡=тождественно;≅=конгруэнтно;∼=подобно;∝=пропорционально;<=меньше;>=больше;≤=меньше или равно;≥=больше или равно;≪=много меньше;≫=много больше;√=корень квадратный;∛=корень кубический;∜=корень четвёртой степени;∞=бесконечность;∑=сумма;∏=произведение;∫=интеграл;∬=двойной интеграл;∮=контурный интеграл;∂=частная производная;∇=набла;∆=приращение, дельта;∈=принадлежит;∉=не принадлежит;∋=содержит;⊂=подмножество;⊃=надмножество;⊆=подмножество или равно;⊇=надмножество или равно;∪=объединение;∩=пересечение;∅=пустое множество;∖=разность множеств;∀=для любого;∃=существует;∄=не существует;¬=не, отрицание;∧=и, конъюнкция;∨=или, дизъюнкция;⊕=сумма по модулю два;⊗=тензорное произведение;∴=следовательно;∵=так как;∠=угол;⊥=перпендикулярно;∥=параллельно;△=треугольник;°=градус;ℝ=вещественные числа;ℕ=натуральные числа;ℤ=целые числа;ℚ=рациональные числа;ℂ=комплексные числа;ℓ=литр, эль;ℏ=постоянная Планка;‖=норма;⌈=потолок открывающая;⌉=потолок закрывающая;⌊=пол открывающая;⌋=пол закрывающая;⟨=угловая скобка открывающая;⟩=угловая скобка закрывающая")),
        Page(name: "Дроби и степени", icon: "textformat.superscript", tint: Tint.teal, list: list("½=одна вторая;⅓=одна третья;⅔=две третьих;¼=одна четвёртая;¾=три четверти;⅕=одна пятая;⅖=две пятых;⅗=три пятых;⅘=четыре пятых;⅙=одна шестая;⅚=пять шестых;⅛=одна восьмая;⅜=три восьмых;⅝=пять восьмых;⅞=семь восьмых;⁰=степень ноль;¹=степень один;²=степень два, квадрат;³=степень три, куб;⁴=степень четыре;⁵=степень пять;⁶=степень шесть;⁷=степень семь;⁸=степень восемь;⁹=степень девять;⁺=степень плюс;⁻=степень минус;ⁿ=степень эн;₀=индекс ноль;₁=индекс один;₂=индекс два;₃=индекс три;₄=индекс четыре;₅=индекс пять;₆=индекс шесть;₇=индекс семь;₈=индекс восемь;₉=индекс девять;%=процент;‰=промилле;‱=базисный пункт")),
        Page(name: "Стрелки", icon: "arrow.right", tint: Tint.violet, list: list("→=стрелка вправо;←=стрелка влево;↑=стрелка вверх;↓=стрелка вниз;↔=стрелка в обе стороны;↕=стрелка вверх и вниз;↗=стрелка вправо вверх;↘=стрелка вправо вниз;↙=стрелка влево вниз;↖=стрелка влево вверх;⇒=двойная стрелка вправо, следует;⇐=двойная стрелка влево;⇑=двойная стрелка вверх;⇓=двойная стрелка вниз;⇔=двойная в обе стороны, равносильно;↦=отображается в;↵=ввод;↩=стрелка назад;↪=стрелка вперёд;↺=поворот против часовой стрелки;↻=поворот по часовой стрелке;⟳=обновить;➔=жирная стрелка вправо;➜=стрелка вправо округлая;➡=чёрная стрелка вправо;⬅=чёрная стрелка влево;⬆=чёрная стрелка вверх;⬇=чёрная стрелка вниз;➤=наконечник вправо;▶=треугольник вправо;◀=треугольник влево;▲=треугольник вверх;▼=треугольник вниз;⇄=туда и обратно;⇅=вверх и вниз;⇨=белая стрелка вправо;⟵=длинная стрелка влево;⟶=длинная стрелка вправо")),
        Page(name: "Греческие", icon: "textformat.alt", tint: Tint.steel, list: list("α=альфа;β=бета;γ=гамма;δ=дельта;ε=эпсилон;ζ=дзета;η=эта;θ=тета;ι=йота;κ=каппа;λ=лямбда;μ=мю;ν=ню;ξ=кси;ο=омикрон;π=пи;ρ=ро;σ=сигма;ς=сигма конечная;τ=тау;υ=ипсилон;φ=фи;χ=хи;ψ=пси;ω=омега;Α=Альфа прописная;Β=Бета прописная;Γ=Гамма прописная;Δ=Дельта прописная;Ε=Эпсилон прописная;Ζ=Дзета прописная;Η=Эта прописная;Θ=Тета прописная;Ι=Йота прописная;Κ=Каппа прописная;Λ=Лямбда прописная;Μ=Мю прописная;Ν=Ню прописная;Ξ=Кси прописная;Ο=Омикрон прописная;Π=Пи прописная;Ρ=Ро прописная;Σ=Сигма прописная;Τ=Тау прописная;Υ=Ипсилон прописная;Φ=Фи прописная;Χ=Хи прописная;Ψ=Пси прописная;Ω=Омега прописная")),
        Page(name: "Валюты", icon: "rublesign.circle.fill", tint: Tint.green, list: list("₽=рубль;$=доллар;€=евро;£=фунт стерлингов;¥=иена, юань;₴=гривна;₸=тенге;₼=манат;₾=лари;֏=драм;₺=турецкая лира;₹=индийская рупия;₪=шекель;₩=вона;₫=донг;฿=бат;₿=биткоин;¢=цент;₣=франк;₮=тугрик;¤=знак валюты")),
        Page(name: "Знаки и фигуры", icon: "checkmark.seal.fill", tint: Tint.red, list: list("✓=галочка;✔=жирная галочка;✗=крестик;✘=жирный крестик;☐=пустой квадрат, флажок;☑=квадрат с галочкой;☒=квадрат с крестиком;•=маркер;◦=белый маркер;‣=треугольный маркер;▪=малый квадрат;▫=малый белый квадрат;■=квадрат;□=белый квадрат;●=круг;○=белый круг;◆=ромб;◇=белый ромб;▲=треугольник;△=белый треугольник;★=звезда;☆=белая звезда;✦=четырёхконечная звезда;❖=ромб из ромбов;♥=сердце, червы;♡=белое сердце;♦=бубны;♣=трефы;♠=пики;☎=телефон;✆=трубка телефона;✉=конверт, письмо;✎=карандаш;✂=ножницы;☞=рука указывает вправо;⚠=внимание, предупреждение;⚡=молния;☀=солнце;☁=облако;☂=зонт;❄=снежинка;☕=чашка кофе;♪=нота;♫=ноты;☺=улыбка;☹=грусть;♂=мужской;♀=женский;♻=переработка;☢=радиация;☣=биологическая опасность;⚙=шестерёнка;⌛=песочные часы;⌚=часы;†=крестик, сноска;‡=двойной крестик, сноска;¶=знак абзаца;※=примечание;❶=один в круге;❷=два в круге;❸=три в круге;❹=четыре в круге;❺=пять в круге;①=один в кружке;②=два в кружке;③=три в кружке;④=четыре в кружке;⑤=пять в кружке;⑥=шесть в кружке;⑦=семь в кружке;⑧=восемь в кружке;⑨=девять в кружке;⑩=десять в кружке;Ⅰ=римская один;Ⅱ=римская два;Ⅲ=римская три;Ⅳ=римская четыре;Ⅴ=римская пять;Ⅵ=римская шесть;Ⅶ=римская семь;Ⅷ=римская восемь;Ⅸ=римская девять;Ⅹ=римская десять")),
        Page(name: "Клавиши Mac", icon: "command", tint: Tint.gray, list: list("⌘=Command, команда;⌥=Option, вариант;⌃=Control;⇧=Shift;⇪=Caps Lock;⎋=Esc;⇥=Tab;↩=Enter, ввод;⌫=удалить назад;⌦=удалить вперёд;␣=пробел;⏏=извлечь;⇞=страница вверх;⇟=страница вниз;↖=в начало;↘=в конец")),
        Page(name: "Буквы с акцентами", icon: "character", tint: Tint.pink, list: run([0xC0...0xD6, 0xD8...0xF6, 0xF8...0x17F, 0x1E9E...0x1E9E])),
        Page(name: "Другая кириллица", icon: "character.book.closed.fill", tint: Tint.blue, list: run([0x400...0x40F, 0x450...0x45F, 0x460...0x481, 0x490...0x4FF])),
        Page(name: "Рамки", icon: "square.grid.2x2", tint: Tint.steel, list: run([0x2500...0x259F]))]
    static let byID: [String: Sign] = Dictionary(pages.flatMap { $0.list }.map { ($0.c, $0) }, uniquingKeysWith: { a, _ in a })
    /// Невидимые знаки показаны подписью
    static func face(_ c: String) -> String? {
        ["\u{A0}": "НРП", "\u{202F}": "узк", "\u{2009}": "тонк", "\u{2003}": "шир", "\u{2002}": "сред", "\u{2011}": "‑", "\u{AD}": "пер", "\u{301}": "а\u{301}", "\u{200B}": "ноль"][c]
    }
    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recentSymbols") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(48)), forKey: "recentSymbols") }
    }
    /// Знаки, которые есть в шрифте
    static func all(_ family: String) -> [Sign] {
        let set = CTFontCopyCharacterSet(CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary), 12, nil)) as NSCharacterSet as CharacterSet
        var out: [Sign] = []
        for v in Array(UInt32(0x21)...UInt32(0x2FFF)) + Array(UInt32(0xE000)...UInt32(0xF8FF)) + Array(UInt32(0xFB00)...UInt32(0xFB4F)) {
            guard let u = UnicodeScalar(v), set.contains(u), u.properties.generalCategory != .control, u.properties.generalCategory != .unassigned else { continue }
            out.append(Sign(c: String(u), name: byID[String(u)]?.name ?? title(String(u))))
            if out.count >= 6000 { break }
        }
        return out
    }
}

final class SymbolPanel: NSPanel {
    private static var panel: SymbolPanel?
    override func close() {
        parent?.removeChildWindow(self)
        super.close()
        contentView = nil
        if SymbolPanel.panel === self { SymbolPanel.panel = nil }
    }
    static func open(_ e: Editor) {
        if let p = panel { p.close(); return }
        guard let win = e.scroll?.window else { return }
        let p = SymbolPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 520), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = T("Символы"); p.isReleasedWhenClosed = false; p.hidesOnDeactivate = true
        p.contentView = NSHostingView(rootView: SymbolView(e: e))
        let f = win.frame
        p.setFrameTopLeftPoint(NSPoint(x: max(f.minX + 20, f.maxX - 690), y: f.maxY - 190))
        win.addChildWindow(p, ordered: .above)
        p.makeKeyAndOrderFront(nil)
        panel = p
    }
}

struct SymbolView: View {
    @ObservedObject var e: Editor
    @State private var query = ""
    @State private var now = Habit.text("symbols.page") ?? "Частые"
    @State private var over: Signs.Sign?
    @State private var recent = Signs.recent
    @State private var family = Habit.text("symbols.font") ?? "Wingdings"
    @State private var face: [Signs.Sign] = []

    private var rows: [SectionList.Row] {
        var r: [SectionList.Row] = []
        if !recent.isEmpty { r.append(SectionList.Row(id: "recent", title: T("Недавние"), icon: "clock.fill", tint: Tint.gray, count: recent.count)) }
        r += Signs.pages.map { SectionList.Row(id: $0.name, title: T($0.name), icon: $0.icon, tint: $0.tint, count: $0.list.count) }
        return r + [SectionList.Row(id: "font", title: T("Все знаки шрифта"), icon: "textformat", tint: Tint.violet, count: face.count)]
    }
    private var list: [Signs.Sign] {
        let q = Words.list(query)
        if !q.isEmpty {
            // Искать можно словом, самим знаком или его кодом: 2192, U+2192
            let code = query.uppercased().replacingOccurrences(of: "U+", with: "").trimmingCharacters(in: .whitespaces)
            var seen = Set<String>(), out: [Signs.Sign] = []
            if code.count >= 3, code.count <= 6, let v = UInt32(code, radix: 16), v > 32, let u = UnicodeScalar(v) { out.append(Signs.Sign(c: String(u), name: Signs.title(String(u)))); seen.insert(String(u)) }
            for s in Signs.pages.flatMap({ $0.list }) where !seen.contains(s.c) && (s.c == query || Words.fits(Words.plain(s.name + " " + Signs.title(s.c)), q)) { seen.insert(s.c); out.append(s) }
            return out
        }
        if now == "recent" { return recent.map { Signs.byID[$0] ?? Signs.Sign(c: $0, name: Signs.title($0)) } }
        if now == "font" { return face }
        return Signs.pages.first { $0.name == now }?.list ?? Signs.pages[0].list
    }
    private func use(_ s: Signs.Sign) {
        e.symbol(s.c, font: now == "font" && query.isEmpty ? family : nil)
        if now != "font" || !query.isEmpty { recent = [s.c] + recent.filter { $0 != s.c }; Signs.recent = recent }
    }
    private func load() { face = now == "font" ? Signs.all(family) : face }
    private func glyph(_ s: Signs.Sign, _ z: CGFloat) -> some View {
        Group {
            if let t = Signs.face(s.c) { Text(t).font(.system(size: z * (t.count > 2 ? 0.42 : 0.9))).foregroundColor(t.count > 2 ? .secondary : .primary) }
            else { Text(s.c).font(now == "font" && query.isEmpty ? .custom(family, size: z) : .system(size: z)) }
        }
    }
    var body: some View {
        let l = list
        VStack(spacing: 0) {
            SearchField(hint: "Найти символ: стрелка, градус, рубль, 2192…", text: $query).padding(10)
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 0) {
                SectionList(rows: rows, now: Binding(get: { query.isEmpty ? now : "" }, set: { now = $0; query = ""; Habit.set("symbols.page", $0 as String?); load() }))
                Rectangle().fill(Theme.line).frame(width: 1)
                VStack(spacing: 0) {
                    if now == "font", query.isEmpty {
                        HStack(spacing: 8) {
                            Text(T("Шрифт")).font(.system(size: 12))
                            Picker("", selection: Binding(get: { family }, set: { family = $0; Habit.set("symbols.font", $0 as String?); load() })) { ForEach(FontList.all().map { $0.family }, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 260)
                            Spacer()
                        }.padding(.horizontal, 12).frame(height: 38)
                        Rectangle().fill(Theme.line).frame(height: 1)
                    }
                    if l.isEmpty { Spacer(); Text(T("Ничего не найдено")).foregroundColor(.secondary); Spacer() } else {
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(41), spacing: 3), count: 10), alignment: .leading, spacing: 3) {
                                ForEach(l) { s in
                                    Button { use(s) } label: { glyph(s, 20).frame(width: 41, height: 38) }.buttonStyle(RibbonButton(tint: Tint.blue)).background(RoundedRectangle(cornerRadius: 6).fill(Theme.card)).help(s.name)
                                        .onHover { on in if on { over = s } }
                                }
                            }.padding(10)
                        }.id(now + (query.isEmpty ? "" : "?") + family)
                    }
                }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 14) {
                if let s = over ?? l.first {
                    glyph(s, 34).frame(width: 62, height: 54).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.name.prefix(1).uppercased() + s.name.dropFirst()).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                        Text(s.c.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")).font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
                    }
                }
                Spacer()
                Text(T("Щелчок вставляет знак у курсора")).font(.system(size: 11)).foregroundColor(.secondary)
            }.padding(.horizontal, 14).frame(height: 74).background(Theme.side)
        }.frame(width: 660, height: 520).onAppear { load() }
    }
}

extension Editor {
    /// Знак встаёт у курсора. Для знака из выбранного шрифта записывается и сам шрифт
    func symbol(_ c: String, font f: String?) {
        let at = wholeNote ? nil : sel.location, u = undo
        u?.beginUndoGrouping()
        put(piece(c), "Символ")
        if let a = at, let x = f {
            pane?.setSelectedRange(NSRange(location: a, length: (c as NSString).length))
            run("Символ") { n in n.set(W("rFonts", nil, [("ascii", x), ("hAnsi", x), ("cs", x)]), "rFonts", Order.run) }
            pane?.setSelectedRange(NSRange(location: a + (c as NSString).length, length: 0))
        }
        u?.endUndoGrouping()
    }
}
