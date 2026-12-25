// Дата, номер слайда и нижний колонтитул: окно, запись в слайды и сегодняшняя дата в полях.
import AppKit
import SwiftUI

/// Поле с датой показывает сегодняшний день. Виды — те же, что в PowerPoint
enum Stamp {
    static let kinds = ["datetime1", "datetime5", "datetime3", "datetime2", "datetime6", "datetime7", "datetime8", "datetime9"]
    static let times = ["datetime10", "datetime11", "datetime12", "datetime13"]
    private static let forms: [String: (ru: String, en: String)] = [
        "datetimeFigureOut": ("dd.MM.yyyy", "M/d/yyyy"), "datetime1": ("dd.MM.yyyy", "M/d/yyyy"), "datetime2": ("EEEE, d MMMM yyyy 'г.'", "EEEE, MMMM d, yyyy"),
        "datetime3": ("d MMMM yyyy 'г.'", "d MMMM yyyy"), "datetime4": ("d MMMM yyyy 'г.'", "MMMM d, yyyy"), "datetime5": ("dd.MM.yy", "dd-MMM-yy"), "datetime6": ("LLLL yyyy", "MMMM yy"),
        "datetime7": ("LLL yy", "MMM-yy"), "datetime8": ("dd.MM.yyyy HH:mm", "M/d/yyyy h:mm a"), "datetime9": ("dd.MM.yyyy HH:mm:ss", "M/d/yyyy h:mm:ss a"),
        "datetime10": ("HH:mm", "HH:mm"), "datetime11": ("HH:mm:ss", "HH:mm:ss"), "datetime12": ("h:mm a", "h:mm a"), "datetime13": ("h:mm:ss a", "h:mm:ss a")
    ]
    static func text(_ type: String?, _ lang: String?) -> String? {
        guard let t = type, let f = forms[t] else { return nil }
        let ru = (lang ?? "ru").lowercased().hasPrefix("ru"), d = DateFormatter()
        d.locale = Locale(identifier: ru ? "ru_RU" : "en_US")
        d.dateFormat = ru ? f.ru : f.en
        return d.string(from: Date())
    }
}

/// Что ставится на слайды. Номер, дата и колонтитул — заполнители, как в PowerPoint; время — обычная надпись с полем времени
enum FootKind: String, CaseIterable {
    case number = "sldNum", date = "dt", time = "time", footer = "ftr"
    var title: String { self == .number ? "Номер слайда" : (self == .date ? "Дата" : (self == .time ? "Время" : "Колонтитул")) }
    var icon: String { self == .number ? "number" : (self == .date ? "calendar" : (self == .time ? "clock.fill" : "text.below.photo")) }
    var tint: Color { self == .number ? Tint.steel : (self == .date ? Tint.blue : (self == .time ? Tint.orange : Tint.teal)) }

    func node(_ tree: XNode?) -> XNode? {
        tree?.at("cSld/spTree")?.elements.first { n in
            if self != .time { return Ctx.ph(n)?["type"] == rawValue }
            guard n.local == "sp", Ctx.ph(n) == nil, let b = n.first("txBody") else { return false }
            let l = b.all("p").flatMap { $0.elements }.filter { ["r", "fld", "br"].contains($0.local) }
            return l.count == 1 && l[0].local == "fld" && Stamp.times.contains(l[0]["type"] ?? "")
        }
    }
}

/// Оформление. nil — как в макете
struct FootLook: Equatable {
    var frame: Frame?, font: String?, size: Double?, color: ColorSpec?
    var bold: Bool?, italic: Bool?, under: Bool?, align: String?
    var fresh = false                 // прежнее оформление на слайдах сбрасывается
}

struct FootPart: Equatable {
    var on = false, slides = Set<String>()
    var look = FootLook()
    var auto = true, kind = "", fixed = ""             // дата
    var before = "", after = ""                        // слова вокруг номера
    var text = ""                                      // колонтитул

    /// Содержимое и вид с одного слайда; nil — там этого нет
    static func read(_ d: Deck, _ k: FootKind, _ slide: String) -> FootPart? {
        guard let n = k.node(d.tree(slide)) else { return nil }
        var s = FootPart(on: true)
        s.kind = k == .time ? "datetime10" : "datetime1"
        let p = n.at("txBody/p"), l = p?.elements.filter { ["r", "fld"].contains($0.local) } ?? []
        switch k {
        case .footer: s.text = Compare.text(n)
        case .date, .time:
            if let t = l.first(where: { $0.local == "fld" })?["type"] { if (Stamp.kinds + Stamp.times).contains(t) { s.kind = t } } else { s.auto = false; s.fixed = Compare.text(n) }
        case .number:
            if let i = l.firstIndex(where: { $0.local == "fld" }) {
                s.before = l[..<i].map { $0.first("t")?.innerText ?? "" }.joined(); s.after = l[(i + 1)...].map { $0.first("t")?.innerText ?? "" }.joined()
            }
        }
        s.look.frame = Frame(n.at("spPr/xfrm"))
        s.look.align = p?.first("pPr")?["algn"]
        if let r = l.first?.first("rPr") {
            s.look.font = r.first("latin")?["typeface"]
            s.look.size = r.dbl("sz").map { $0 / 100 }
            s.look.bold = r.flag("b"); s.look.italic = r.flag("i"); s.look.under = r["u"].map { $0 != "none" }
            if let f = r.first("solidFill") { s.look.color = ColorSpec(f, Ctx(d, slide)) }
        }
        return s
    }
    /// По всей презентации: на каких слайдах есть и как выглядит (образец — текущий слайд, а если там нет, то первый подходящий)
    static func gather(_ d: Deck, _ k: FootKind, near: String) -> FootPart {
        let l = d.slides.filter { k.node(d.tree($0)) != nil }
        var s = (l.contains(near) ? near : l.first).flatMap { read(d, k, $0) } ?? FootPart()
        if s.kind.isEmpty { s.kind = k == .time ? "datetime10" : "datetime1" }
        s.slides = Set(l)
        return s
    }
    /// То же без списка слайдов: чтобы понять, изменился ли сам вид
    var plain: FootPart { var s = self; s.on = false; s.slides = []; return s }
}

extension ColorSpec {
    init(_ fill: XNode, _ c: Ctx) {
        if let n = fill.elements.first, n.local == "schemeClr", let v = n["val"], n.elements.allSatisfy({ ["lumMod", "lumOff"].contains($0.local) }) {
            self = .theme(v, mod: (n.first("lumMod")?.int("val") ?? 100000) / 1000, off: (n.first("lumOff")?.int("val") ?? 0) / 1000)
        } else { self = .rgb((c.color(in: fill) ?? .black).hex) }
    }
}

extension Deck {
    func isTitle(_ slide: String) -> Bool { related(slide, "slideLayout").flatMap { tree($0)?["type"] } == "title" }

    func setFoot(_ slide: String, _ k: FootKind, _ s: FootPart, _ on: Bool) {
        guard let t = edit(slide).at("cSld/spTree") else { return }
        if !on || s.look.fresh, let old = k.node(edit(slide)) {
            t.kids.removeAll { $0 === old }
            Editor.cleanTiming(edit(slide), [Editor.animID(old)])
        }
        guard on else { return }
        func run(_ x: String) -> [XNode] { x.isEmpty ? [] : [XNode("a:r", [], [XNode("a:rPr", [(k: "lang", v: "ru-RU")]), XNode("a:t", [], [.textNode(x)])])] }
        func field(_ type: String, _ x: String) -> [XNode] { [XNode("a:fld", [(k: "id", v: "{" + UUID().uuidString + "}"), (k: "type", v: type)], [XNode("a:rPr", [(k: "lang", v: "ru-RU")]), XNode("a:t", [], [.textNode(x)])])] }
        let words: [XNode]
        switch k {
        case .number: words = run(s.before) + field("slidenum", String((slides.firstIndex(of: slide) ?? 0) + 1)) + run(s.after)
        case .date: words = s.auto ? field(s.kind, Stamp.text(s.kind, "ru") ?? "") : run(s.fixed)
        case .time: words = field(s.kind, Stamp.text(s.kind, "ru") ?? "")
        case .footer: words = run(s.text)
        }
        let n = k.node(edit(slide)) ?? place(slide, k, t)
        let b = n.ensure("p:txBody", before: ["extLst"])
        b.ensure("a:bodyPr", before: ["lstStyle", "p"])
        let p = b.first("p") ?? XNode("a:p")
        b.kids.removeAll { $0.local == "p" }
        // Своё оформление букв остаётся
        let look = p.elements.first { ["r", "fld"].contains($0.local) }?.first("rPr")?.copy()
        p.kids.removeAll { !["pPr", "endParaRPr"].contains($0.local) }
        for w in words {
            if let l = look { w.remove("rPr"); w.kids.insert(l.copy(), at: 0) }
            if let r = w.first("rPr") { dress(r, s.look) }
        }
        if let a = s.look.align {
            if let q = p.first("pPr") { q["algn"] = a } else { p.kids.insert(XNode("a:pPr", [(k: "algn", v: a)]), at: 0) }
        }
        p.kids.insert(contentsOf: words, at: p.kids.first?.local == "pPr" ? 1 : 0)
        b.kids.append(p)
        if let f = s.look.frame { Editor.setFrame(n, f) }
    }
    private func dress(_ r: XNode, _ l: FootLook) {
        if let v = l.size { RunEdit.size(v).apply(r, currentSize: 12) }
        if let v = l.color { RunEdit.color(v).apply(r, currentSize: 12) }
        if let v = l.font { RunEdit.font(v).apply(r, currentSize: 12) }
        if let v = l.bold { RunEdit.bold(v).apply(r, currentSize: 12) }
        if let v = l.italic { RunEdit.italic(v).apply(r, currentSize: 12) }
        if let v = l.under { RunEdit.underline(v).apply(r, currentSize: 12) }
    }
    /// Место берётся из макета, а если его там нет — из образца
    private func place(_ slide: String, _ k: FootKind, _ t: XNode) -> XNode {
        let W = Double(size.width), H = Double(size.height), h = H * 0.068, y = H - h * 1.35
        var id = 1
        t.walk { if $0.local == "cNvPr", let i = $0.int("id") { id = max(id, i) } }
        if k == .time {
            // Над датой: внизу обычно уже занято
            let n = Snip.textBox(id: id + 1, name: "Time \(id)", wrap: true, Frame(x: W * 0.06, y: y - h, w: W * 0.24, h: h))
            n.at("txBody/bodyPr")?["anchor"] = "ctr"
            n.at("txBody/bodyPr")?.remove("spAutoFit")
            if let r = n.at("txBody/p/endParaRPr") { r["sz"] = "1200" }
            n.at("txBody/p")?.kids.insert(XNode("a:r", [], [XNode("a:rPr", [(k: "lang", v: "ru-RU"), (k: "sz", v: "1200")]), XNode("a:t", [], [.textNode("0")])]), at: 0)
            t.insert(n, before: ["extLst"])
            return n
        }
        let type = k.rawValue, lay = related(slide, "slideLayout"), l = k.node(lay.flatMap { tree($0) }), m = k.node(lay.flatMap { related($0, "slideMaster") }.flatMap { tree($0) })
        let ph = (l ?? m).flatMap { Ctx.ph($0)?.copy() } ?? XNode("p:ph", [(k: "type", v: type), (k: "sz", v: "quarter"), (k: "idx", v: k == .date ? "10" : (k == .footer ? "11" : "12"))])
        let n = Snip.placeholder(id: id + 1, name: (k == .date ? "Date" : (k == .footer ? "Footer" : "Slide Number")) + " Placeholder \(id)", ph: ph)
        if l == nil {
            let f = k == .date ? Frame(x: W * 0.06, y: y, w: W * 0.24, h: h) : (k == .footer ? Frame(x: W * 0.33, y: y, w: W * 0.34, h: h) : Frame(x: W * 0.70, y: y, w: W * 0.24, h: h))
            if let own = m?.at("spPr/xfrm")?.copy() { n.first("spPr")?.kids.insert(own, at: 0) } else { n.first("spPr")?.kids.insert(XNode.make(Snip.xfrm(f)), at: 0) }
            if m == nil {
                let al = k == .date ? "l" : (k == .footer ? "ctr" : "r")
                n.at("txBody/lstStyle")?.kids = [XNode.make("<a:lvl1pPr marL=\"0\" indent=\"0\" algn=\"\(al)\"><a:buNone/><a:defRPr sz=\"1200\"/></a:lvl1pPr>")]
            }
        }
        t.insert(n, before: ["extLst"])
        return n
    }
}

// MARK: - Окно

final class FootModel: ObservableObject {
    /// Как это выглядит на самом деле, вместе с тем, что пришло из макета
    struct Shown { var frame = Frame(x: 0, y: 0, w: 100, h: 20), font = "", size = 12.0, bold = false, italic = false, under = false, align = "l" }
    @Published var parts: [FootKind: FootPart] { didSet { draw() } }
    @Published var active = FootKind.number
    private(set) var image: NSImage?, shown: [FootKind: Shown] = [:]
    let was: [FootKind: FootPart], deck: Deck, part: String, number: Int, titles: Set<String>, k: CGFloat

    init(_ d: Deck, _ p: String, _ n: Int) {
        deck = d; part = p; number = n
        titles = Set(d.slides.filter { d.isTitle($0) })
        k = min(430 / d.size.width, 300 / d.size.height)
        var l: [FootKind: FootPart] = [:]
        for x in FootKind.allCases { l[x] = FootPart.gather(d, x, near: p) }
        was = l; parts = l
        if let f = FootKind.allCases.first(where: { l[$0]?.on == true }) { active = f }
        draw()
    }
    var now: FootPart { get { parts[active] ?? FootPart() } set { parts[active] = newValue } }
    var seen: Shown { shown[active] ?? Shown() }

    func toggle(_ x: FootKind) {
        var s = parts[x] ?? FootPart()
        s.on.toggle()
        if s.on, s.slides.isEmpty { s.slides = Set(deck.slides) }
        if s.on, x == .footer, s.text.isEmpty { s.text = T("Текст колонтитула") }
        parts[x] = s; active = x
    }
    private func draw() {
        let d = Deck(copy: deck)
        for x in FootKind.allCases { if let s = parts[x] { d.setFoot(part, x, s, s.on) } }
        image = Renderer.image(d, part, number: number, width: Double(d.size.width * k))
        let c = Ctx(d, part)
        shown = [:]
        for x in FootKind.allCases {
            guard let n = x.node(c.slide), let f = c.frame(n, part) else { continue }
            var v = Shown()
            v.frame = f
            let st = TextStyle(c, shape: n, part: part), p = n.at("txBody/p"), a = st.runAttributes(p?.elements.first { ["r", "fld"].contains($0.local) }?.first("rPr") ?? p?.first("endParaRPr"), p?.first("pPr"))
            if let q = a[.font] as? NSFont {
                v.font = q.familyName ?? ""; v.size = Double(q.pointSize) / max(0.01, st.scale)
                let tr = NSFontManager.shared.traits(of: q)
                v.bold = tr.contains(.boldFontMask); v.italic = tr.contains(.italicFontMask)
            }
            v.under = a[.underlineStyle] != nil
            let al = st.paragraphStyle(p?.first("pPr"), size: 18).0.alignment
            v.align = al == .center ? "ctr" : (al == .right ? "r" : "l")
            shown[x] = v
        }
    }
    /// Готовые места: к краям и в середину, сверху и снизу
    func put(_ x: Int, top: Bool) {
        var f = seen.frame, s = now
        let W = Double(deck.size.width), H = Double(deck.size.height), side = W * 0.05, edge = H * 0.035
        f.w = min(f.w, W - side * 2)
        f.x = x == 0 ? side : (x == 1 ? (W - f.w) / 2 : W - side - f.w)
        f.y = top ? edge : H - edge - f.h
        s.look.frame = f; s.look.align = x == 0 ? "l" : (x == 1 ? "ctr" : "r")
        now = s
    }
    var hasChanges: Bool { parts != was }
}

struct FootView: View {
    @ObservedObject var m: FootModel
    let e: Editor
    let done: () -> Void, cancel: () -> Void
    @State private var shift = CGSize.zero
    @State private var grow: CGFloat = 0
    init(m: FootModel, e: Editor, done: @escaping () -> Void, cancel: @escaping () -> Void) { self.m = m; self.e = e; self.done = done; self.cancel = cancel }

    // MARK: Что показывать
    private func card(_ x: FootKind) -> some View {
        let on = m.parts[x]?.on == true, now = m.active == x
        return HStack(spacing: 6) {
            Toggle("", isOn: Binding(get: { on }, set: { _ in m.toggle(x) })).toggleStyle(.checkbox).labelsHidden()
            Button { m.active = x } label: {
                HStack(spacing: 6) { Sym(x.icon).font(.system(size: 13)).foregroundColor(x.tint).frame(width: 18); Text(T(x.title)).font(.system(size: 12.5, weight: now ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 0) }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(.horizontal, 8).frame(height: 32).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(now ? x.tint.opacity(0.16) : Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(now ? x.tint.opacity(0.6) : Theme.line))
    }
    private func title(_ s: String) -> some View { Text(T(s)).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary) }

    @ViewBuilder private var content: some View {
        switch m.active {
        case .number:
            HStack(spacing: 6) {
                TextField(T("Слово до"), text: $m.now.before).textFieldStyle(.roundedBorder)
                Text(String(m.number)).font(.system(size: 13, weight: .bold)).foregroundColor(Tint.steel)
                TextField(T("Слово после"), text: $m.now.after).textFieldStyle(.roundedBorder)
            }
        case .date:
            Picker("", selection: $m.now.auto) { Text(T("Сегодняшняя, обновляется сама")).tag(true); Text(T("Постоянная")).tag(false) }.pickerStyle(.radioGroup).labelsHidden().font(.system(size: 12))
            if m.now.auto { forms(Stamp.kinds) } else { TextField("24.12.2026", text: $m.now.fixed).textFieldStyle(.roundedBorder) }
        case .time: forms(Stamp.times)
        case .footer: TextField(T("Текст колонтитула"), text: $m.now.text).textFieldStyle(.roundedBorder)
        }
    }
    private func forms(_ l: [String]) -> some View {
        let all = l.contains(m.now.kind) ? l : l + [m.now.kind]
        return Picker("", selection: $m.now.kind) { ForEach(all, id: \.self) { k in Text(Stamp.text(k, "ru") ?? k).tag(k) } }.labelsHidden()
    }
    private func spot(_ icon: String, _ help: String, _ x: Int, _ top: Bool) -> some View {
        Button { m.put(x, top: top) } label: { Sym(icon).font(.system(size: 12, weight: .medium)).foregroundColor(Tint.violet).frame(width: 34, height: 24) }.buttonStyle(RibbonButton(tint: Tint.violet)).help(T(help))
    }
    private var look: some View {
        let v = m.seen
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                FontPicker(e: e, current: v.font, picked: { m.now.look.font = $0 }).frame(height: 23)
                Combo(value: String(format: "%g", (v.size * 10).rounded() / 10), items: ["8", "9", "10", "11", "12", "14", "16", "18", "20", "24", "28", "32", "36", "40", "48"]) { s in
                    if let d = Double(s.replacingOccurrences(of: ",", with: ".")), d >= 1 { m.now.look.size = min(d, 400) }
                }.frame(width: 58, height: 22)
            }
            HStack(spacing: 2) {
                Small(icon: "bold", help: T("Полужирный"), on: v.bold, tint: Tint.blue) { m.now.look.bold = !v.bold }
                Small(icon: "italic", help: T("Курсив"), on: v.italic, tint: Tint.blue) { m.now.look.italic = !v.italic }
                Small(icon: "underline", help: T("Подчёркнутый"), on: v.under, tint: Tint.blue) { m.now.look.under = !v.under }
                ColorButton(e: e, icon: "character", help: T("Цвет текста"), key: "foot", last: .theme("tx1", mod: 50, off: 50)) { c in if let c = c { m.now.look.color = c } }
                Spacer(minLength: 0)
                ForEach([("l", "text.alignleft", "По левому краю"), ("ctr", "text.aligncenter", "По центру"), ("r", "text.alignright", "По правому краю")], id: \.0) { a in
                    Small(icon: a.1, help: T(a.2), on: v.align == a.0, tint: Tint.blue) { m.now.look.align = a.0 }
                }
            }
        }
    }
    private var left: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) { ForEach(FootKind.allCases, id: \.self) { card($0) } }
            if m.now.on {
                title(m.active == .date || m.active == .time ? "Вид" : "Текст")
                content
                title("Шрифт")
                look
                title("Место")
                HStack(spacing: 12) {
                    VStack(spacing: 2) {
                        HStack(spacing: 2) { spot("arrow.up.left", "Сверху слева", 0, true); spot("arrow.up", "Сверху в середине", 1, true); spot("arrow.up.right", "Сверху справа", 2, true) }
                        HStack(spacing: 2) { spot("arrow.down.left", "Снизу слева", 0, false); spot("arrow.down", "Снизу в середине", 1, false); spot("arrow.down.right", "Снизу справа", 2, false) }
                    }.padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                    Text(T("Или перетащите рамку на слайде справа")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Button { m.now.look = FootLook(fresh: true) } label: { Label(T("Вернуть вид и место из макета"), systemImage: "arrow.uturn.backward") }.controlSize(.small)
            } else {
                Text(T("Поставьте галочку, чтобы это появилось на слайдах")).font(.system(size: 12)).foregroundColor(.secondary).padding(.top, 4)
            }
            Spacer(minLength: 0)
        }.frame(width: 320)
    }

    // MARK: Слайд, на котором рамки двигают мышью
    private func handle(_ x: FootKind) -> some View {
        let f = m.shown[x]?.frame ?? Frame(x: 0, y: 0, w: 10, h: 10), now = m.active == x, k = m.k
        let dx = now ? shift.width : 0, dy = now ? shift.height : 0, dw = now ? grow : 0
        let w = max(12, CGFloat(f.w) * k + dw), h = max(8, CGFloat(f.h) * k)
        return ZStack(alignment: .trailing) {
            Rectangle().fill(x.tint.opacity(now ? 0.12 : 0.03)).overlay(Rectangle().stroke(x.tint, style: StrokeStyle(lineWidth: now ? 1.5 : 0.75, dash: now ? [] : [3, 2])))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { g in
                    if m.active != x { m.active = x }
                    shift = snap(f, g.translation)
                }.onEnded { g in
                    let s = snap(f, g.translation)
                    shift = .zero
                    guard abs(s.width) + abs(s.height) > 1 else { return }
                    var n = f
                    n.x += Double(s.width / k); n.y += Double(s.height / k)
                    m.now.look.frame = n
                })
            if now {
                Circle().fill(Color.white).overlay(Circle().stroke(x.tint, lineWidth: 1.5)).frame(width: 9, height: 9).offset(x: 4.5)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { g in grow = g.translation.width }.onEnded { g in
                        grow = 0
                        var n = f
                        n.w = max(20, n.w + Double(g.translation.width / k))
                        m.now.look.frame = n
                    }).help(T("Ширина рамки"))
            }
        }.frame(width: w, height: h).position(x: CGFloat(f.x) * k + w / 2 + dx, y: CGFloat(f.y) * k + h / 2 + dy).zIndex(now ? 1 : 0)
    }
    /// Рамка прилипает к середине слайда и не уходит за его край
    private func snap(_ f: Frame, _ t: CGSize) -> CGSize {
        let k = m.k, W = m.deck.size.width * k, H = m.deck.size.height * k
        var x = t.width, y = t.height
        let mid = (CGFloat(f.x + f.w / 2)) * k + x - W / 2
        if abs(mid) < 5 { x -= mid }
        x = min(max(x, -CGFloat(f.x) * k), max(-CGFloat(f.x) * k, W - CGFloat(f.x + f.w) * k))
        y = min(max(y, -CGFloat(f.y) * k), max(-CGFloat(f.y) * k, H - CGFloat(f.y + f.h) * k))
        return CGSize(width: x, height: y)
    }
    private var stage: some View {
        let z = CGSize(width: m.deck.size.width * m.k, height: m.deck.size.height * m.k)
        return ZStack(alignment: .topLeading) {
            if let i = m.image { Image(nsImage: i).resizable().interpolation(.high) } else { Color.white }
            ForEach(FootKind.allCases.filter { m.parts[$0]?.on == true && m.shown[$0] != nil }, id: \.self) { handle($0) }
        }.frame(width: z.width, height: z.height).clipped().overlay(Rectangle().stroke(Theme.line)).shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }

    // MARK: На каких слайдах
    private var where_: some View {
        let all = m.deck.slides, tint = m.active.tint, z = m.deck.size
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Sym(m.active.icon).foregroundColor(tint)
                Text(Tf("Показывать на слайдах: %@ из %@", String(m.now.slides.intersection(all).count), String(all.count))).font(.system(size: 12, weight: .medium))
                Spacer()
                Button(T("Все")) { m.now.slides = Set(all) }
                if !m.titles.isEmpty { Button(T("Кроме титульных")) { m.now.slides = Set(all).subtracting(m.titles) } }
                Button(T("Ни одного")) { m.now.slides = [] }
            }.controlSize(.small)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(Array(all.enumerated()), id: \.element) { x in
                        let on = m.now.slides.contains(x.element)
                        Button { if on { m.now.slides.remove(x.element) } else { m.now.slides.insert(x.element) } } label: {
                            VStack(spacing: 3) {
                                Group { if let i = Thumbs.image(m.deck, x.element, x.offset + 1) { Image(nsImage: i).resizable().interpolation(.high) } else { Color.white } }
                                    .aspectRatio(z.width / max(1, z.height), contentMode: .fit).frame(height: 54).opacity(on ? 1 : 0.45)
                                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? tint : Theme.line, lineWidth: on ? 2 : 1))
                                    .overlay(Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 13, weight: .semibold)).foregroundColor(on ? tint : .secondary).background(Circle().fill(Color.white)).padding(3), alignment: .topTrailing)
                                Text(String(x.offset + 1)).font(.system(size: 10.5)).foregroundColor(on ? tint : .secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(6)
            }.frame(height: 90).background(RoundedRectangle(cornerRadius: 8).fill(Theme.side))
        }.disabled(!m.now.on).opacity(m.now.on ? 1 : 0.4)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) { Sym("number.square.fill").font(.system(size: 20)).foregroundColor(Tint.steel); Text(T("Номер, дата, время и колонтитул")).font(.system(size: 15, weight: .bold)) }
            HStack(alignment: .top, spacing: 18) {
                left
                stage.frame(width: 430, height: 300)
            }
            where_
            HStack {
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 804, height: 700).background(Theme.bar)
    }
}

extension Editor {
    func editFooters() {
        commit()
        guard !masterMode, let p = part, let win = canvas?.window else { NSSound.beep(); return }
        let m = FootModel(deck, p, index + 1), w = Editor.dialog(804, 700)
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: FootView(m: m, e: self, done: { [weak self] in
            close()
            guard let e = self, m.hasChanges else { return }
            e.edit("Колонтитулы") {
                for k in FootKind.allCases {
                    guard let s = m.parts[k], let old = m.was[k], s != old else { continue }
                    let same = s.plain == old.plain
                    for x in e.slides {
                        let want = s.on && s.slides.contains(x), has = old.slides.contains(x)
                        if want ? has && same : !has { continue }          // на этом слайде ничего не изменилось
                        e.deck.setFoot(x, k, s, want)
                    }
                }
                // PowerPoint должен знать, что на титульных слайдах этого нет намеренно
                if !m.titles.isEmpty {
                    let bare = m.titles.allSatisfy { t in m.parts.values.allSatisfy { !$0.on || !$0.slides.contains(t) } }
                    if (e.deck.pres.flag("showSpecialPlsOnTitleSld") == false) != bare { e.deck.edit(e.deck.presPart)["showSpecialPlsOnTitleSld"] = bare ? "0" : nil }
                }
                e.selection = []
            }
        }, cancel: { close() }))
        win.beginSheet(w)
    }
}
