// Переходы между слайдами: список, варианты и запись в файл так, как это делает PowerPoint.
import AppKit

/// Переход одного слайда вместе со временем
struct Transit: Equatable {
    var id = "none"                    // «other» — переход из PowerPoint, которого у нас нет: он сохраняется как есть
    var opt = ""
    var dur = 0.7
    var click = true                   // дальше по щелчку
    var after: Double?                 // дальше само, через столько секунд
}

struct TransitOpt {
    let id: String, title: String, icon: String
    let x: Double, y: Double, o: Double      // направление и вариант для видеокарты
    let xml: String
    let node: XNode
    init(_ id: String, _ title: String, _ icon: String, _ x: Double, _ y: Double, _ o: Double, _ xml: String) {
        self.id = id; self.title = title; self.icon = icon; self.x = x; self.y = y; self.o = o; self.xml = xml; node = XNode.make(xml)
    }
    init(_ id: String, _ title: String, _ icon: String, _ xml: String) { self.init(id, title, icon, 0, 0, 0, xml) }
}

struct TransitKind: Identifiable {
    let id: String, title: String
    let group: Int                     // 0 плавные, 1 яркие, 2 движение содержимого
    let gpu: Int                       // номер в TransitShader; −1 — трансформация, −2 — случайный
    let dur: Double
    var live = false                   // движется содержимое, фон остаётся на месте
    let opts: [TransitOpt]
    func opt(_ id: String) -> TransitOpt { opts.first { $0.id == id } ?? opts[0] }

    static let groups = ["Плавные", "Яркие", "Движение содержимого"]

    // Откуда приходит новый слайд; в файле пишется, куда он движется
    private static let ways: [String: (title: String, icon: String, x: Double, y: Double)] = [
        "l": ("Справа", "arrow.left", -1, 0), "r": ("Слева", "arrow.right", 1, 0), "u": ("Снизу", "arrow.up", 0, -1), "d": ("Сверху", "arrow.down", 0, 1),
        "lu": ("Справа снизу", "arrow.up.left", -1, -1), "ru": ("Слева снизу", "arrow.up.right", 1, -1), "ld": ("Справа сверху", "arrow.down.left", -1, 1), "rd": ("Слева сверху", "arrow.down.right", 1, 1)]
    private static func to(_ dirs: String, _ o: Double = 0, back: Bool = false, _ xml: (String) -> String) -> [TransitOpt] {
        dirs.split(separator: " ").compactMap { d in
            guard let w = ways[String(d)] else { return nil }
            return TransitOpt(String(d), w.title, w.icon, back ? -w.x : w.x, back ? -w.y : w.y, o, xml(String(d)))
        }
    }
    private static let four = "l r u d", eight = "l r u d lu ru ld rd"
    /// vert — вертикальные полосы
    private static func bars(_ xml: (String) -> String, flip: Bool = false) -> [TransitOpt] {
        [TransitOpt("vert", "Вертикально", "rectangle.split.3x1", flip ? 0 : 1, flip ? 1 : 0, 0, xml("vert")), TransitOpt("horz", "Горизонтально", "rectangle.split.1x2", flip ? 1 : 0, flip ? 0 : 1, 0, xml("horz"))]
    }
    private static func one(_ xml: String, _ o: Double = 0) -> [TransitOpt] { [TransitOpt("", "", "", 0, 0, o, xml)] }
    private static func office(_ name: String) -> [TransitOpt] { [TransitOpt("l", "Справа", "arrow.left", -1, 0, 0, "<p15:prstTrans prst=\"\(name)\"/>"), TransitOpt("r", "Слева", "arrow.right", 1, 0, 0, "<p15:prstTrans prst=\"\(name)\" invX=\"1\"/>")] }

    static let all: [TransitKind] = {
        var l: [TransitKind] = []
        // Плавные
        l.append(TransitKind(id: "morph", title: "Трансформация", group: 0, gpu: -1, dur: 1.6, opts: one("<p159:morph option=\"byObject\"/>")))
        l.append(TransitKind(id: "fade", title: "Затухание", group: 0, gpu: 0, dur: 0.7, opts: [
            TransitOpt("soft", "Плавно", "circle.lefthalf.filled", "<p:fade/>"), TransitOpt("black", "Через чёрный", "moon.fill", 0, 0, 1, "<p:fade thruBlk=\"1\"/>")]))
        l.append(TransitKind(id: "push", title: "Сдвиг", group: 0, gpu: 1, dur: 0.9, opts: to(four) { "<p:push dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "wipe", title: "Появление", group: 0, gpu: 2, dur: 0.9, opts: to(four) { "<p:wipe dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "split", title: "Створки", group: 0, gpu: 3, dur: 1.1, opts: [
            TransitOpt("vo", "Вертикально наружу", "arrow.left.and.right", 1, 0, 0, "<p:split orient=\"vert\" dir=\"out\"/>"), TransitOpt("vi", "Вертикально внутрь", "arrow.right.and.line.vertical.and.arrow.left", 1, 0, 1, "<p:split orient=\"vert\" dir=\"in\"/>"),
            TransitOpt("ho", "Горизонтально наружу", "arrow.up.and.down", 0, 1, 0, "<p:split orient=\"horz\" dir=\"out\"/>"), TransitOpt("hi", "Горизонтально внутрь", "arrow.down.and.line.horizontal.and.arrow.up", 0, 1, 1, "<p:split orient=\"horz\" dir=\"in\"/>")]))
        l.append(TransitKind(id: "reveal", title: "Проявление", group: 0, gpu: 6, dur: 2.2, opts: to("l r") { "<p14:reveal dir=\"\($0)\"/>" }
            + [TransitOpt("bl", "Через чёрный, справа", "moon.fill", -1, 0, 1, "<p14:reveal thruBlk=\"1\" dir=\"l\"/>"), TransitOpt("br", "Через чёрный, слева", "moon.fill", 1, 0, 1, "<p14:reveal thruBlk=\"1\" dir=\"r\"/>")]))
        l.append(TransitKind(id: "cover", title: "Наплыв", group: 0, gpu: 4, dur: 0.9, opts: to(eight) { "<p:cover dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "pull", title: "Открывание", group: 0, gpu: 5, dur: 0.9, opts: to(eight) { "<p:pull dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "flash", title: "Вспышка", group: 0, gpu: 7, dur: 0.9, opts: one("<p14:flash/>")))
        l.append(TransitKind(id: "bars", title: "Случайные полосы", group: 0, gpu: 8, dur: 0.9, opts: bars { "<p:randomBar dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "shape", title: "Фигура", group: 0, gpu: 9, dur: 1.0, opts: [
            TransitOpt("circle", "Круг", "circle", "<p:circle/>"), TransitOpt("diamond", "Ромб", "diamond", 0, 0, 1, "<p:diamond/>"), TransitOpt("plus", "Плюс", "plus", 0, 0, 2, "<p:plus/>"),
            TransitOpt("out", "Рамка наружу", "arrow.up.left.and.arrow.down.right", 0, 0, 3, "<p:zoom dir=\"out\"/>"), TransitOpt("in", "Рамка внутрь", "arrow.down.right.and.arrow.up.left", 0, 0, 4, "<p:zoom dir=\"in\"/>")]))
        // Яркие
        l.append(TransitKind(id: "cube", title: "Куб", group: 1, gpu: 23, dur: 1.2, opts: to(four) { "<p14:prism dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "box", title: "Коробка", group: 1, gpu: 23, dur: 1.4, opts: to(four, 1) { "<p14:prism dir=\"\($0)\" isInverted=\"1\"/>" }))
        l.append(TransitKind(id: "doors", title: "Двери", group: 1, gpu: 24, dur: 1.4, opts: bars { "<p14:doors dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "gallery", title: "Галерея", group: 1, gpu: 22, dur: 1.5, opts: to("l r") { "<p14:gallery dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "switch", title: "Переключение", group: 1, gpu: 20, dur: 1.4, opts: to("l r") { "<p14:switch dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "flip", title: "Переворот", group: 1, gpu: 21, dur: 1.2, opts: to("l r") { "<p14:flip dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "page", title: "Скручивание страницы", group: 1, gpu: 27, dur: 1.4, opts: office("pageCurlSingle").map { TransitOpt($0.id, $0.title, $0.icon, $0.x, 0, 1, $0.xml) }))
        l.append(TransitKind(id: "book", title: "Книга", group: 1, gpu: 28, dur: 1.3, opts: office("pageCurlDouble")))
        l.append(TransitKind(id: "peel", title: "Отклеивание", group: 1, gpu: 27, dur: 1.4, opts: office("peelOff")))
        l.append(TransitKind(id: "curtains", title: "Занавес", group: 1, gpu: 25, dur: 2.8, opts: one("<p15:prstTrans prst=\"curtains\"/>")))
        l.append(TransitKind(id: "fall", title: "Падение", group: 1, gpu: 26, dur: 1.3, opts: one("<p15:prstTrans prst=\"fallOver\"/>")))
        l.append(TransitKind(id: "fracture", title: "Перелом", group: 1, gpu: 29, dur: 1.9, opts: one("<p15:prstTrans prst=\"fracture\"/>")))
        l.append(TransitKind(id: "wind", title: "Ветер", group: 1, gpu: 30, dur: 1.8, opts: office("wind")))
        l.append(TransitKind(id: "ripple", title: "Рябь", group: 1, gpu: 15, dur: 1.5, opts: [TransitOpt("c", "Из центра", "dot.radiowaves.left.and.right", "<p14:ripple/>")] + to("lu ru ld rd", back: true) { "<p14:ripple dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "honey", title: "Соты", group: 1, gpu: 16, dur: 2.6, opts: one("<p14:honeycomb/>")))
        l.append(TransitKind(id: "glitter", title: "Блеск", group: 1, gpu: 17, dur: 2.4, opts: to(four) { "<p14:glitter pattern=\"hexagon\" dir=\"\($0)\"/>" }
            + to(four, 1) { "<p14:glitter pattern=\"diamond\" dir=\"\($0)\"/>" }.map { TransitOpt("d" + $0.id, "Ромбы, " + $0.title.lowercased(), $0.icon, $0.x, $0.y, 1, $0.xml) }))
        l.append(TransitKind(id: "vortex", title: "Воронка", group: 1, gpu: 18, dur: 2.2, opts: to(four) { "<p14:vortex dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "shred", title: "Измельчение", group: 1, gpu: 19, dur: 1.7, opts: [
            TransitOpt("so", "Полосы наружу", "arrow.up.left.and.arrow.down.right", 1, 0, 0, "<p14:shred pattern=\"strip\" dir=\"out\"/>"), TransitOpt("si", "Полосы внутрь", "arrow.down.right.and.arrow.up.left", 1, 0, 1, "<p14:shred pattern=\"strip\" dir=\"in\"/>"),
            TransitOpt("ro", "Кусочки наружу", "square.grid.3x3", 0, 0, 0, "<p14:shred pattern=\"rectangle\" dir=\"out\"/>"), TransitOpt("ri", "Кусочки внутрь", "square.grid.3x3.fill", 0, 0, 1, "<p14:shred pattern=\"rectangle\" dir=\"in\"/>")]))
        l.append(TransitKind(id: "dissolve", title: "Растворение", group: 1, gpu: 10, dur: 1.1, opts: one("<p:dissolve/>")))
        l.append(TransitKind(id: "checker", title: "Шахматная доска", group: 1, gpu: 11, dur: 1.6, opts: bars({ "<p:checker dir=\"\($0)\"/>" }, flip: true)))
        l.append(TransitKind(id: "blinds", title: "Жалюзи", group: 1, gpu: 12, dur: 1.5, opts: bars { "<p:blinds dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "clock", title: "Часы", group: 1, gpu: 13, dur: 1.1, opts: [
            TransitOpt("1", "По часовой стрелке", "arrow.clockwise", 0, 0, 1, "<p:wheel spokes=\"1\"/>"), TransitOpt("-1", "Против часовой", "arrow.counterclockwise", 0, 0, -1, "<p14:wheelReverse spokes=\"1\"/>"),
            TransitOpt("w", "Клин", "chart.pie", "<p:wedge/>"), TransitOpt("2", "Два луча", "2.circle", 0, 0, 2, "<p:wheel spokes=\"2\"/>"), TransitOpt("3", "Три луча", "3.circle", 0, 0, 3, "<p:wheel spokes=\"3\"/>"),
            TransitOpt("4", "Четыре луча", "4.circle", 0, 0, 4, "<p:wheel spokes=\"4\"/>"), TransitOpt("8", "Восемь лучей", "8.circle", 0, 0, 8, "<p:wheel spokes=\"8\"/>")]))
        l.append(TransitKind(id: "comb", title: "Гребень", group: 1, gpu: 14, dur: 1.1, opts: bars({ "<p:comb dir=\"\($0)\"/>" }, flip: true)))
        l.append(TransitKind(id: "zoom", title: "Рывок", group: 1, gpu: 31, dur: 1.0, opts: [
            TransitOpt("in", "Внутрь", "plus.magnifyingglass", 0, 0, 0, "<p14:warp dir=\"in\"/>"), TransitOpt("out", "Наружу", "minus.magnifyingglass", 0, 0, 1, "<p14:warp dir=\"out\"/>")]))
        l.append(TransitKind(id: "random", title: "Случайный", group: 1, gpu: -2, dur: 1.3, opts: one("<p:random/>")))
        // Движение содержимого
        l.append(TransitKind(id: "pan", title: "Панорама", group: 2, gpu: 1, dur: 0.9, live: true, opts: to(four) { "<p14:pan dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "ferris", title: "Колесо обозрения", group: 2, gpu: 33, dur: 1.5, live: true, opts: to("l r") { "<p14:ferris dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "conveyor", title: "Конвейер", group: 2, gpu: 34, dur: 1.6, live: true, opts: to("l r") { "<p14:conveyor dir=\"\($0)\"/>" }))
        l.append(TransitKind(id: "rotate", title: "Вращение", group: 2, gpu: 23, dur: 1.4, live: true, opts: to(four) { "<p14:prism dir=\"\($0)\" isContent=\"1\"/>" }))
        l.append(TransitKind(id: "orbit", title: "Орбита", group: 2, gpu: 23, dur: 1.5, live: true, opts: to(four, 1) { "<p14:prism dir=\"\($0)\" isContent=\"1\" isInverted=\"1\"/>" }))
        l.append(TransitKind(id: "fly", title: "Пролёт", group: 2, gpu: 32, dur: 1.0, live: true, opts: [
            TransitOpt("in", "Внутрь", "plus.magnifyingglass", 0, 0, 0, "<p14:flythrough/>"), TransitOpt("out", "Наружу", "minus.magnifyingglass", 0, 0, 1, "<p14:flythrough dir=\"out\"/>"),
            TransitOpt("inb", "Внутрь с отскоком", "arrow.up.and.down.and.sparkles", 0, 0, 2, "<p14:flythrough hasBounce=\"1\"/>"), TransitOpt("outb", "Наружу с отскоком", "arrow.up.and.down.and.sparkles", 0, 0, 3, "<p14:flythrough dir=\"out\" hasBounce=\"1\"/>")]))
        return l
    }()
    private static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    static func of(_ id: String) -> TransitKind? { byID[id] }
}

extension Transit {
    private static let side: Set<String> = ["sndAc", "extLst"]
    private static let p14 = "http://schemas.microsoft.com/office/powerpoint/2010/main"

    static func isTransition(_ n: XNode) -> Bool { n.local == "transition" || (n.local == "AlternateContent" && n.descend("transition") != nil) }

    static func read(_ slide: XNode?) -> Transit {
        var t = Transit()
        guard let box = slide?.kids.first(where: { isTransition($0) }), let x = box.local == "transition" ? box : box.descend("transition") else { return t }
        t.click = x.flag("advClick") ?? true
        t.after = x.dbl("advTm").map { $0 / 1000 }
        t.dur = x.rAttr("dur").flatMap { Double($0) }.map { $0 / 1000 } ?? ["slow": 1.2, "med": 0.8][x["spd"] ?? "fast"] ?? 0.5
        guard let e = x.elements.first(where: { !side.contains($0.local) }) else { return t }
        // Подходит тот вариант, у которого совпало больше свойств
        var best = 0.0
        func plain(_ s: String) -> String { s == "true" ? "1" : (s == "false" ? "0" : s) }
        t.id = "other"
        for k in TransitKind.all {
            for o in k.opts where o.node.local == e.local {
                var score = 1.0
                for a in o.node.attrs {
                    if let v = e[a.k] { score += plain(v) == a.v ? 0.1 : -0.3 } else { score -= a.k == "dir" || a.k == "spokes" || a.k == "orient" || a.k == "pattern" ? 0.02 : 0.3 }
                }
                for a in e.attrs where !a.k.hasPrefix("xmlns") && o.node[a.k] == nil && plain(a.v) != "0" { score -= 0.3 }
                if e.local == "prstTrans", e["prst"] != o.node["prst"] { continue }
                if score > best { best = score; t.id = k.id; t.opt = o.id }
            }
        }
        return t
    }

    func write(_ slide: XNode) {
        let old = slide.kids.first(where: { Transit.isTransition($0) })
        var head = " spd=\"" + (dur < 0.65 ? "fast" : (dur < 1.05 ? "med" : "slow")) + "\"", tail = ""
        if !click { tail += " advClick=\"0\"" }
        if let a = after { tail += " advTm=\"\(Int((a * 1000).rounded()))\"" }
        let ms = Int((dur * 1000).rounded())

        if id == "other" {       // чужой переход не трогаем, меняется только время
            old?.walk { n in
                guard n.local == "transition" else { return }
                n["advClick"] = click ? nil : "0"
                n["advTm"] = after.map { String(Int(($0 * 1000).rounded())) }
                if let i = n.attrs.firstIndex(where: { $0.k.hasSuffix(":dur") }) { n.attrs[i].v = String(ms) }
            }
            return
        }
        let sound = old.flatMap { $0.local == "transition" ? $0 : $0.descend("transition") }?.first("sndAc")
        slide.kids.removeAll { Transit.isTransition($0) }
        guard let k = TransitKind.of(id) else {
            if tail.isEmpty { return }
            slide.insert(XNode.make("<p:transition\(tail)/>"), before: ["timing", "extLst"])
            return
        }
        head += tail
        let o = k.opt(opt), prefix = o.node.name.split(separator: ":").first.map(String.init) ?? "p"
        let long = " xmlns:p14=\"\(Transit.p14)\" p14:dur=\"\(ms)\""
        let spaces = ["p14": "", "p": "", "p15": " xmlns:p15=\"http://schemas.microsoft.com/office/powerpoint/2012/main\"", "p159": " xmlns:p159=\"http://schemas.microsoft.com/office/powerpoint/2015/09/main\""]
        let need = prefix == "p" ? "p14" : prefix, own = need == "p14" ? " xmlns:p14=\"\(Transit.p14)\"" : (spaces[prefix] ?? "")
        var s = "<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><mc:Choice\(own) Requires=\"\(need)\">"
        let time = need == "p14" ? " p14:dur=\"\(ms)\"" : long, plain = prefix == "p" ? o.xml : "<p:fade/>"
        s += "<p:transition\(head)\(time)>\(o.xml)</p:transition></mc:Choice>"
        // Старые программы увидят обычное затухание
        s += "<mc:Fallback xmlns=\"\"><p:transition\(head)>\(plain)</p:transition></mc:Fallback></mc:AlternateContent>"
        let n = XNode.make(s)
        if let x = sound { n.walk { if $0.local == "transition" { $0.kids.append(x.copy()) } } }
        slide.insert(n, before: ["timing", "extLst"])
    }
}

extension Editor {
    var transit: Transit { Transit.read(part.flatMap { deck.tree($0) }) }
    func setTransit(_ t: Transit, all: Bool = false) {
        guard !slides.isEmpty else { return }
        commit()
        let s = slides
        edit("Переход") { for p in all ? s : chosen.map({ s[$0] }) { t.write(deck.edit(p)) } }
    }
}
