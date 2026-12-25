// Как видео ведёт себя в показе: запуск, окно или весь экран, что в конце, появление и исчезновение.
// Записывается в анимацию слайда так же, как это делает PowerPoint.
import AppKit
import SwiftUI

enum FilmStart: String, CaseIterable {
    case click, auto, queue
    var name: String {
        switch self {
        case .click: return "По щелчку на видео"
        case .auto: return "Автоматически"
        case .queue: return "В последовательности щелчков"
        }
    }
    var icon: String {
        switch self {
        case .click: return "cursorarrow.click"
        case .auto: return "bolt.fill"
        case .queue: return "list.number"
        }
    }
}

enum FilmEnd: String, CaseIterable {
    case stay, rewind, loop
    var name: String {
        switch self {
        case .stay: return "Остаться на последнем кадре"
        case .rewind: return "Перемотать в начало"
        case .loop: return "Повторять до остановки"
        }
    }
    var icon: String {
        switch self {
        case .stay: return "stop.circle"
        case .rewind: return "backward.end.fill"
        case .loop: return "repeat"
        }
    }
}

struct FilmPlan: Equatable {
    var start = FilmStart.click
    var full = false
    var end = FilmEnd.stay
    var fadeIn = 0.0, fadeOut = 0.0      // секунды
}

extension VideoFile {
    private static func target(_ n: XNode) -> String? { n.at("cBhvr/tgtEl/spTgt")?["spid"] }
    private static func plays(_ n: XNode, _ id: String) -> Bool {
        var r = false
        n.walk { if $0.local == "cmd", ($0["cmd"] ?? "").hasPrefix("play"), target($0) == id { r = true } }
        return r
    }
    /// Шаги основной последовательности слайда: каждый начинается щелчком, первый может начаться и сам
    static func steps(_ slide: XNode?) -> [(node: XNode, own: Bool)] {
        let main = slide?.at("timing/tnLst/par/cTn/childTnLst")?.all("seq").first(where: { $0.first("cTn")?["nodeType"] == "mainSeq" })
        return (main?.at("cTn/childTnLst")?.all("par") ?? []).map { p in (node: p, own: p.at("cTn/stCondLst")?.all("cond").contains { $0["evt"] == "onBegin" } ?? false) }
    }
    static func played(_ step: XNode) -> [String] {
        var r: [String] = []
        step.walk { if $0.local == "cmd", ($0["cmd"] ?? "").hasPrefix("play"), let t = target($0) { r.append(t) } }
        return r
    }
    private static func wrapper(_ slide: XNode?, _ id: String) -> XNode? {
        var r: XNode?
        slide?.first("timing")?.walk { if ["video", "audio"].contains($0.local), $0.at("cMediaNode/tgtEl/spTgt")?["spid"] == id { r = $0 } }
        return r
    }

    static func plan(_ slide: XNode?, _ n: XNode) -> FilmPlan {
        let id = n.at("nvPicPr/cNvPr")?["id"] ?? ""
        var p = FilmPlan()
        if let s = steps(slide).first(where: { plays($0.node, id) }) { p.start = s.own ? .auto : .queue }
        let v = wrapper(slide, id), c = v?.at("cMediaNode/cTn")
        p.full = v?.flag("fullScrn") ?? false
        if c?["repeatCount"] == "indefinite" { p.end = .loop } else if c?["fill"] == "remove" { p.end = .rewind }
        let f = n.at("nvPicPr/nvPr/extLst")?.descend("media")?.first("fade")
        p.fadeIn = max(0, (f?.dbl("in") ?? 0) / 1000); p.fadeOut = max(0, (f?.dbl("out") ?? 0) / 1000)
        return p
    }

    static func write(_ p: FilmPlan, _ slide: XNode, _ n: XNode, playing ms: Int) {
        guard let id = n.at("nvPicPr/cNvPr")?["id"], let num = Int(id) else { return }
        let was = plan(slide, n)
        if wrapper(slide, id) == nil, node(slide, id) == nil { Editor.addVideoTiming(slide, num) }
        if let v = wrapper(slide, id), let c = v.at("cMediaNode/cTn") {
            v["fullScrn"] = p.full ? "1" : nil
            c["repeatCount"] = p.end == .loop ? "indefinite" : nil
            c["fill"] = p.end == .rewind ? "remove" : "hold"
        }
        if p.fadeIn != was.fadeIn || p.fadeOut != was.fadeOut, let m = n.at("nvPicPr/nvPr/extLst")?.descend("media") {
            m.remove("fade")
            var a: [(k: String, v: String)] = []
            if p.fadeIn > 0 { a.append((k: "in", v: String(Int((p.fadeIn * 1000).rounded())))) }
            if p.fadeOut > 0 { a.append((k: "out", v: String(Int((p.fadeOut * 1000).rounded())))) }
            if !a.isEmpty { m.insert(XNode(m.name.replacingOccurrences(of: "media", with: "fade"), a), before: ["bmkLst", "extLst"]) }
        }
        if p.start != was.start || !clickable(slide, id) { begin(p.start, slide, id, ms) }
    }
    private static func clickable(_ slide: XNode, _ id: String) -> Bool {
        var r = false
        slide.first("timing")?.walk { if $0.local == "cmd", $0["cmd"] == "togglePause", target($0) == id { r = true } }
        return r
    }

    private static func begin(_ how: FilmStart, _ slide: XNode, _ id: String, _ ms: Int) {
        guard let tm = slide.first("timing"), let root = tm.at("tnLst/par/cTn/childTnLst") else { return }
        // Прежние команды этого видео убираются вместе с опустевшими обёртками; остальная анимация не трогается
        func clean(_ x: XNode) {
            for k in x.kids { clean(k) }
            guard x.local == "childTnLst" else { return }
            x.kids.removeAll { k in
                if k.local == "cmd" { return target(k) == id }
                return ["par", "seq"].contains(k.local) && k.at("cTn/childTnLst")?.elements.isEmpty == true
            }
        }
        clean(root)
        var last = 0
        tm.walk { if $0.local == "cTn" { last = max(last, $0.int("id") ?? 0) } }
        func new() -> Int { last += 1; return last }
        let now = "<p:stCondLst><p:cond delay=\"0\"/></p:stCondLst>", me = "<p:tgtEl><p:spTgt spid=\"\(id)\"/></p:tgtEl>"
        func leaf(_ type: String, _ preset: Int, _ cmd: String, _ dur: Int) -> String {
            let a = new(), b = new()
            return "<p:par><p:cTn id=\"\(a)\" presetID=\"\(preset)\" presetClass=\"mediacall\" presetSubtype=\"0\" fill=\"hold\" nodeType=\"\(type)\">\(now)<p:childTnLst>"
                + "<p:cmd type=\"call\" cmd=\"\(cmd)\"><p:cBhvr><p:cTn id=\"\(b)\" dur=\"\(max(1, dur))\" fill=\"hold\"/>\(me)</p:cBhvr></p:cmd></p:childTnLst></p:cTn></p:par>"
        }
        func inner(_ s: String) -> String { "<p:par><p:cTn id=\"\(new())\" fill=\"hold\">\(now)<p:childTnLst>\(s)</p:childTnLst></p:cTn></p:par>" }

        if how != .click {
            var main = root.all("seq").first(where: { $0.first("cTn")?["nodeType"] == "mainSeq" })
            if main == nil {
                let m = XNode.make("<p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"\(new())\" dur=\"indefinite\" nodeType=\"mainSeq\"><p:childTnLst/></p:cTn>"
                    + "<p:prevCondLst><p:cond evt=\"onPrev\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst>"
                    + "<p:nextCondLst><p:cond evt=\"onNext\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq>")
                root.kids.insert(m, at: 0)
                main = m
            }
            guard let c = main?.first("cTn"), let list = c.first("childTnLst") else { return }
            if how == .auto, let s = steps(slide).first, s.own, let g = s.node.at("cTn/childTnLst")?.first("par")?.at("cTn/childTnLst") {
                g.kids.append(XNode.make(leaf("withEffect", 1, "playFrom(0.0)", ms)))       // слайд уже начинается сам: вместе с первым действием
            } else {
                let begin = how == .auto ? "<p:cond evt=\"onBegin\" delay=\"0\"><p:tn val=\"\(c["id"] ?? "2")\"/></p:cond>" : ""
                let body = inner(leaf(how == .auto ? "afterEffect" : "clickEffect", 1, "playFrom(0.0)", ms))
                let step = XNode.make("<p:par><p:cTn id=\"\(new())\" fill=\"hold\"><p:stCondLst><p:cond delay=\"indefinite\"/>\(begin)</p:stCondLst><p:childTnLst>\(body)</p:childTnLst></p:cTn></p:par>")
                if how == .auto { list.kids.insert(step, at: 0) } else { list.kids.append(step) }
            }
        }
        // Щелчок по самому видео — пуск и пауза при любом способе запуска
        let on = "<p:cond evt=\"onClick\" delay=\"0\">\(me)</p:cond>"
        let body = inner(inner(leaf("clickEffect", 2, "togglePause", 1)))
        root.insert(XNode.make("<p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"\(new())\" restart=\"whenNotActive\" fill=\"hold\" evtFilter=\"cancelBubble\" nodeType=\"interactiveSeq\"><p:stCondLst>\(on)</p:stCondLst>"
            + "<p:endSync evt=\"end\" delay=\"0\"><p:rtn val=\"all\"/></p:endSync><p:childTnLst>\(body)</p:childTnLst></p:cTn><p:nextCondLst>\(on)</p:nextCondLst></p:seq>"), before: ["video", "audio"])
    }
}

extension Editor {
    var plan: FilmPlan {
        guard let p = part, let i = selection.first, let k = spTree?.kids, i < k.count else { return FilmPlan() }
        return VideoFile.plan(deck.tree(p), k[i])
    }
    func setPlan(_ change: (inout FilmPlan) -> Void) {
        guard let p = part, selection.count == 1, let i = selection.first else { return }
        var n = plan
        change(&n)
        guard n != plan else { return }
        let ms = canvas?.films.film.map { Int((($0.to - $0.from) * 1000).rounded()) } ?? 1
        edit("Воспроизведение видео") {
            let s = deck.edit(p)
            guard let x = s.at("cSld/spTree")?.kids[i] else { return }
            VideoFile.write(n, s, x, playing: ms)
        }
    }
}

// MARK: - Лента

struct FilmPlayGroup: View {
    @ObservedObject var e: Editor
    @State private var fades = false
    var body: some View {
        let p = e.plan
        Group2(title: T("Воспроизведение в показе")) {
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: p.start.icon, text: T(p.start.name), help: T("Когда видео запускается"), tint: Tint.pink) {
                    DropTitle(T("Когда видео запускается"))
                    ForEach(FilmStart.allCases, id: \.self) { s in
                        DropRow(title: T(s.name), tint: s == p.start ? Tint.pink : Tint.gray, action: { e.setPlan { $0.start = s } }) { Sym(s == p.start ? "checkmark.circle.fill" : s.icon).frame(width: 24) }
                    }
                }
                Drop(icon: p.full ? "arrow.up.left.and.arrow.down.right" : "rectangle.inset.filled", text: T(p.full ? "На весь экран" : "В окне на слайде"), help: T("Где показывать видео"), tint: Tint.violet) {
                    DropTitle(T("Где показывать видео"))
                    DropRow(title: T("В окне на слайде"), tint: p.full ? Tint.gray : Tint.violet, action: { e.setPlan { $0.full = false } }) { Sym(p.full ? "rectangle.inset.filled" : "checkmark.circle.fill").frame(width: 24) }
                    DropRow(title: T("На весь экран"), tint: p.full ? Tint.violet : Tint.gray, action: { e.setPlan { $0.full = true } }) { Sym(p.full ? "checkmark.circle.fill" : "arrow.up.left.and.arrow.down.right").frame(width: 24) }
                }
                Drop(icon: p.end.icon, text: T(p.end.name), help: T("Что делать, когда видео закончилось"), tint: Tint.teal) {
                    DropTitle(T("Что делать, когда видео закончилось"))
                    ForEach(FilmEnd.allCases, id: \.self) { s in
                        DropRow(title: T(s.name), tint: s == p.end ? Tint.teal : Tint.gray, action: { e.setPlan { $0.end = s } }) { Sym(s == p.end ? "checkmark.circle.fill" : s.icon).frame(width: 24) }
                    }
                }
            }
            Big(icon: "circle.lefthalf.filled", title: T("Появление и исчезновение"), tint: Tint.violet, on: p.fadeIn > 0 || p.fadeOut > 0) { fades = true }
                .popover(isPresented: $fades, arrowEdge: .bottom) { FadePanel(e: e) }
        }
    }
}

struct FadePanel: View {
    @ObservedObject var e: Editor
    @State private var a = 0.0
    @State private var b = 0.0
    @State private var drag = UUID().uuidString

    private func apply() {
        e.merging = drag
        e.setPlan { $0.fadeIn = a; $0.fadeOut = b }
        e.merging = nil
    }
    private func row(_ icon: String, _ title: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Sym(icon).foregroundColor(Tint.violet).frame(width: 20)
            Text(T(title)).font(.system(size: 11.5)).frame(width: 92, alignment: .leading)
            Slider(value: Binding(get: { min(10, v.wrappedValue) }, set: { v.wrappedValue = ($0 * 10).rounded() / 10 }), in: 0...10) { on in if on { drag = UUID().uuidString } else { apply() } }.controlSize(.small)
            NumberField(value: v.wrappedValue, digits: 1) { x in drag = UUID().uuidString; v.wrappedValue = min(max(x, 0), 25); apply() }.frame(width: 44, height: 20)
            Text(T("сек")).font(.system(size: 11)).foregroundColor(.secondary)
        }
    }
    /// Как меняется видимость видео от начала к концу
    private var curve: some View {
        let len = max(e.canvas?.films.film.map { $0.to - $0.from } ?? 0, a + b, 1)
        return GeometryReader { g in
            let w = g.size.width, h = g.size.height, x = CGFloat(a / len) * w, y = w - CGFloat(b / len) * w
            Path { p in p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: x, y: 2)); p.addLine(to: CGPoint(x: y, y: 2)); p.addLine(to: CGPoint(x: w, y: h)); p.closeSubpath() }
                .fill(LinearGradient(colors: [Tint.violet.opacity(0.55), Tint.pink.opacity(0.55)], startPoint: .leading, endPoint: .trailing))
        }.frame(height: 38).background(RoundedRectangle(cornerRadius: 5).fill(Color.gray.opacity(0.14))).clipShape(RoundedRectangle(cornerRadius: 5))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(T("Появление и исчезновение")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { a = 0; b = 0; drag = UUID().uuidString; apply() } label: { Sym("arrow.counterclockwise").foregroundColor(Tint.red).frame(width: 26, height: 22) }
                    .buttonStyle(RibbonButton(tint: Tint.red)).help(T("Сбросить всё"))
            }
            curve
            row("sunrise.fill", "Появление", $a)
            row("sunset.fill", "Исчезновение", $b)
            Text(T("Вместе с картинкой плавно меняется и звук")).font(.system(size: 11)).foregroundColor(.secondary)
        }
        .padding(14).frame(width: 372)
        .onAppear { let p = e.plan; a = p.fadeIn; b = p.fadeOut }
    }
}
