// Вкладка «Анимация» и область анимации: список эффектов слайда со временем.
import AppKit
import SwiftUI

private struct StarShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0..<10 {
            let a = CGFloat(i) * .pi / 5 - .pi / 2, k: CGFloat = i % 2 == 0 ? 0.5 : 0.22
            let q = CGPoint(x: r.midX + cos(a) * r.width * k, y: r.midY + sin(a) * r.height * k)
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }
}
private struct Blot: Shape {
    let filter: String, p: Double, out: Bool
    func path(in r: CGRect) -> Path { Path(AnimMask.path(filter, p, out: out, r)) }
}

/// Звезда цвета эффекта. Под мышью эффект играет на ней по-настоящему, тем же исполнителем, что и в показе
struct AnimTile: View {
    let kind: AnimKind?
    var opt = ""
    var width: CGFloat = 62
    var on = false
    let action: () -> Void
    @State private var since: Date?
    private static var made: [String: AnimFx] = [:]

    private func fx(_ k: AnimKind) -> AnimFx? {
        let o = k.opt(opt), key = k.id + "." + o.id
        if let f = AnimTile.made[key] { return f }
        guard let a = k.node(o, spid: "1", group: nil, start: .after) else { return nil }
        let f = AnimFx(a, at: 0, nil)
        AnimTile.made[key] = f
        return f
    }
    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill((kind?.cls.color ?? Color.gray).opacity(0.10))
                    if let k = kind, let f = fx(k) {
                        if let s = since {
                            TimelineView(.animation(minimumInterval: 1.0 / 40)) { x in
                                let len = max(0.5, f.length), t = x.date.timeIntervalSince(s).truncatingRemainder(dividingBy: len + 0.7)
                                star(k, f, t - (f.length <= 0 ? 0.25 : 0))
                            }
                        } else { star(k, f, k.cls == .path ? f.length * 0.62 : (f.length <= 0 ? 1 : f.length * (k.id == "entr.26" ? 0.3 : 0.5))) }
                    } else { Path { p in p.move(to: CGPoint(x: width * 0.3, y: width * 0.5)); p.addLine(to: CGPoint(x: width * 0.7, y: width * 0.18)) }.stroke(Color.secondary, lineWidth: 1.5) }
                }.frame(width: width, height: width * 0.68).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Theme.accent : Theme.line, lineWidth: on ? 2.5 : 0.75))
                Text(T(kind?.title ?? "Нет")).font(.system(size: 10, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.7).foregroundColor(on ? Theme.accent : .primary)
            }.padding(3).frame(width: width + 8)
        }.buttonStyle(RibbonButton(on: on, tint: kind?.cls.color ?? Tint.gray)).help(T(kind?.title ?? "Нет")).onHover { since = $0 ? Date() : nil }
    }

    @ViewBuilder private func star(_ k: AnimKind, _ f: AnimFx, _ t: Double) -> some View {
        let W = width, H = width * 0.68, side = H * 0.66
        let look = view(k, f, t, Double(side / W), Double(side / H))
        let sx = CGFloat(look.w / Double(side / W) * look.sx), sy = CGFloat(look.h / Double(side / H) * look.sy)
        let small: CGFloat = k.cls == .path ? 0.6 : 1
        ZStack {
            if k.cls == .path, let s = path(k) { route(s, W, H).stroke(k.cls.color.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2])) }
            if look.visible {
                blot(StarShape().fill(k.cls.color).overlay(StarShape().stroke(Color.white.opacity(0.65), lineWidth: 1)).frame(width: side, height: side), look)
                    .scaleEffect(x: sx * small, y: sy * small).rotationEffect(.degrees(look.turn)).opacity(look.opacity)
                    .position(x: CGFloat(look.x + look.dx) * W, y: CGFloat(look.y + look.dy) * H)
            }
        }.frame(width: W, height: H)
    }
    @ViewBuilder private func blot<V: View>(_ v: V, _ k: AnimLook) -> some View {
        if let m = k.masks.last { v.mask(Blot(filter: m.filter, p: m.p, out: m.out).fill(style: FillStyle(eoFill: true))) } else { v }
    }
    private func view(_ k: AnimKind, _ f: AnimFx, _ t: Double, _ w: Double, _ h: Double) -> AnimLook {
        var base = AnimLook()
        base.x = 0.5; base.y = 0.5; base.w = w; base.h = h
        if k.cls == .path, let p = path(k), let a = box(p) { base.x = 0.5 - Double(a.midX); base.y = 0.5 - Double(a.midY) }
        var r = base
        r.visible = k.cls != .entr
        f.apply(t, over: false, &r, base)
        return r
    }
    private func path(_ k: AnimKind) -> [CGPoint]? { k.node(k.opt(opt), spid: "1", group: nil, start: .after)?.path.map { AnimPath.points($0) } }
    private func box(_ p: [CGPoint]) -> CGRect? { p.first.map { a in p.reduce(CGRect(origin: a, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) } } }
    private func route(_ s: [CGPoint], _ W: CGFloat, _ H: CGFloat) -> Path {
        let a = box(s) ?? .zero
        return Path { p in for (i, q) in s.enumerated() { let z = CGPoint(x: (0.5 - a.midX + q.x) * W, y: (0.5 - a.midY + q.y) * H); if i == 0 { p.move(to: z) } else { p.addLine(to: z) } } }
    }
}

struct AnimGallery: View {
    @ObservedObject var e: Editor
    let more: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let now = more ? nil : e.currentAnim.flatMap { AnimKind.of(e.anims[$0]) }?.kind.id
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                ForEach([AnimClass.entr, .emph, .exit, .path], id: \.self) { c in
                    Text(T(c.title)).font(.system(size: 12.5, weight: .semibold)).foregroundColor(c.color)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(86), spacing: 5), count: 7), alignment: .leading, spacing: 5) {
                        ForEach(AnimKind.all.filter { $0.cls == c }) { k in
                            AnimTile(kind: k, width: 78, on: now == k.id) {
                                dismiss()
                                if k.id == "path.0" { e.commit(); e.tool = InkHand.way; e.canvas?.takeFocus() } else { e.addAnim(k, more: more) }
                            }
                        }
                    }
                }
            }.padding(16)
        }.frame(width: 672, height: 560)
    }
}

struct AnimTab: View {
    @ObservedObject var e: Editor
    @State private var open = false
    @State private var more = false
    @State private var variants = false
    private static let first = ["entr.10", "entr.2", "entr.22", "entr.53", "entr.26", "emph.26", "emph.8", "exit.10"]
    init(e: Editor) { self.e = e }

    private func shown(_ id: String?) -> [AnimKind] {
        var l = AnimTab.first
        if let i = id, !l.contains(i) { l[l.count - 1] = i }
        return l.compactMap { AnimKind.of($0) }
    }
    private func line<V: View>(_ icon: String, _ title: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack(spacing: 5) { Sym(icon).font(.system(size: 11.5)).foregroundColor(Tint.violet).frame(width: 16); Text(T(title)).font(.system(size: 11.5)).frame(width: 82, alignment: .leading); v() }
    }

    var body: some View {
        let list = e.anims, i = e.currentAnim, a = i.map { list[$0] }, found = a.flatMap { AnimKind.of($0) }, film = a?.cls == .media
        let ready = !e.selection.isEmpty
        Group2(title: T("Просмотр")) {
            Big(icon: "play.circle.fill", title: T("Посмотреть"), tint: Tint.green) { e.previewAnims() }.disabled(!list.contains { $0.cls != .media })
        }
        Group2(title: T(ready ? "Эффект выбранного объекта" : "Сначала выберите объект на слайде")) {
            HStack(spacing: 3) {
                AnimTile(kind: nil, on: ready && a == nil) { if let i = i { e.removeAnims([i]) } }
                ForEach(shown(found?.kind.id)) { k in AnimTile(kind: k, opt: found?.kind.id == k.id ? found?.opt.id ?? "" : "", on: found?.kind.id == k.id) { e.addAnim(k) } }
            }.disabled(!ready)
            Big(icon: "square.grid.3x3.fill", title: T("Все эффекты"), tint: Tint.violet) { open = true }.popover(isPresented: $open, arrowEdge: .bottom) { AnimGallery(e: e, more: false) }.disabled(!ready)
            Big(icon: "plus.circle.fill", title: T("Добавить ещё"), tint: Tint.green) { more = true }.popover(isPresented: $more, arrowEdge: .bottom) { AnimGallery(e: e, more: true) }.disabled(!ready)
        }
        Group2(title: T("Вариант")) {
            let o = found?.opt
            Big(icon: o.map { $0.icon.isEmpty ? "slider.horizontal.3" : $0.icon } ?? "slider.horizontal.3", title: o.map { $0.title.isEmpty ? T("Один вариант") : T($0.title) } ?? T("Направление"), tint: Tint.orange) { variants = true }
                .disabled((found?.kind.opts.count ?? 0) < 2)
                .popover(isPresented: $variants, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(found?.kind.opts ?? [], id: \.id) { x in
                            DropRow(title: T(x.title), tint: x.id == o?.id ? Theme.accent : Tint.orange, action: { if let k = found?.kind { vary(k, x) } }) { Sym(x.icon).font(.system(size: 14)).frame(width: 22, height: 20) }
                        }
                    }.padding(8)
                }
            let split = a.map { $0.para != nil || $0.isBack } ?? false, can = a?.group != nil && a?.cls != .path && !e.animParas.isEmpty
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.fill", help: T("Объект появляется целиком"), on: a != nil && !split, text: T("Целиком"), tint: Tint.blue) { if split { e.splitAnim(false) } }
                Small(icon: "list.bullet.rectangle", help: T("Абзацы текста появляются по одному"), on: split, text: T("По абзацам"), tint: Tint.blue) { if !split { e.splitAnim(true) } }
                let s = a?.spelled
                Drop(icon: "textformat.abc", text: T(s.map { $0.words ? "По словам" : "По буквам" } ?? "Буквы сразу"), help: T("Как появляется текст: сразу, по словам или по буквам"), tint: Tint.blue) {
                    ForEach([["", "Буквы сразу", "text.alignleft"], ["wd", "По словам", "textformat"], ["lt", "По буквам", "textformat.abc"]], id: \.self) { x in
                        DropRow(title: T(x[1]), tint: Tint.blue, action: { e.changeAnim(show: true) { $0.isBack ? $0 : $0.spelling(x[0].isEmpty ? nil : x[0]) } }) { Sym(x[2]).frame(width: 22) }
                    }
                }
            }.disabled(!can)
        }
        Group2(title: T("Время")) {
            VStack(alignment: .leading, spacing: 1) {
                line("cursorarrow.click", "Начало") {
                    Drop(icon: a?.start.icon ?? "cursorarrow.click", text: T(a?.start.title ?? "По щелчку"), help: T("Когда начинается эффект"), tint: Tint.violet) {
                        ForEach(AnimStart.allCases, id: \.self) { s in
                            DropRow(title: T(s.title), tint: s == a?.start ? Theme.accent : Tint.violet, action: { e.changeAnim(all: false) { $0.starting(s) } }) { Sym(s.icon).frame(width: 22) }
                        }
                    }
                }
                line("timer", "Длительность") {
                    NumberField(value: a?.dur ?? 0.5, digits: 2) { x in e.changeAnim(show: true) { $0.lasting(min(max(x, 0.05), 60)) } }.frame(width: 50, height: 19).disabled(film || (a?.dur ?? 0) <= 0)
                    Text(T("с")).font(.system(size: 11)).foregroundColor(.secondary)
                    Drop(icon: "repeat", text: a.map { $0.times.map { "\(Int($0.rounded()))×" } ?? "∞" } ?? "1×", help: T("Сколько раз повторить"), tint: Tint.violet) {
                        ForEach([1.0, 2, 3, 5, 10, 0], id: \.self) { n in
                            DropRow(title: n == 0 ? T("До следующего щелчка") : "\(Int(n))×", tint: Tint.violet, action: { e.changeAnim(show: n > 0) { $0.repeated(n == 0 ? nil : n) } }) { Sym(n == 0 ? "infinity" : "repeat").frame(width: 22) }
                        }
                    }.disabled(film)
                }
                line("hourglass", "Задержка") {
                    NumberField(value: a?.delay ?? 0, digits: 2) { x in e.changeAnim(all: false) { $0.delayed(min(max(x, 0), 600)) } }.frame(width: 50, height: 19)
                    Text(T("с")).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }.fixedSize().disabled(a == nil)
        }
        Group2(title: T("Порядок")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.up", help: T("Показать раньше"), text: T("Раньше"), tint: Tint.steel) { if let i = i { e.moveAnim(i, i - 1) } }.disabled((i ?? 0) == 0)
                Small(icon: "arrow.down", help: T("Показать позже"), text: T("Позже"), tint: Tint.steel) { if let i = i { e.moveAnim(i, i + 2) } }.disabled(i.map { $0 >= list.count - 1 } ?? true)
            }
            Big(icon: "list.bullet.indent", title: T("Область анимации"), tint: Tint.steel, on: e.showAnims) { e.showAnims.toggle() }
        }
    }

    /// Другой вариант того же эффекта: длительность остаётся
    private func vary(_ k: AnimKind, _ o: AnimOpt) {
        let ms = e.currentAnim.map { Int((e.anims[$0].dur * 1000).rounded()) } ?? k.ms
        e.changeAnim(show: true) { a in
            guard let n = k.node(o, spid: a.spid, group: a.group, start: a.start, ms: ms > 1 ? ms : k.ms) else { return a }
            return (a.isBack ? n.aimed(-1) : (a.para.map { n.aimed($0) } ?? n)).delayed(a.delay).repeated(a.times).spelling(as: a)
        }
    }
}

// MARK: - Область анимации

struct AnimPane: View {
    @ObservedObject var e: Editor
    @State private var place: Int?

    private func name(_ a: Anim) -> String {
        guard let i = e.animObject(a.spid), let n = e.spTree?.kids[i] else { return T("Объект") }
        let ps = n.first("txBody")?.all("p").map { $0.innerText.trimmingCharacters(in: .whitespacesAndNewlines) } ?? []
        if let p = a.para, p < ps.count { return ps[p].isEmpty ? T("Абзац") + " \(p + 1)" : ps[p] }
        if let t = ps.first(where: { !$0.isEmpty }) { return t }
        return ObjectKind.of(n).title + (n.descend("cNvPr")?["name"].map { " · " + $0 } ?? "")
    }

    var body: some View {
        let list = e.anims, slide = e.part.flatMap { e.deck.tree($0) }, plan = AnimPlan(list, slide), now = e.currentAnim
        let longest = max(1, plan.steps.map { s in s.map { $0.at + $0.anim.whole + Anims.tail($0.anim, slide) }.max() ?? 0 }.max() ?? 1)
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Sym("list.bullet.indent").foregroundColor(Tint.steel)
                Text(T("Область анимации")).font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button { e.previewAnims() } label: { Sym("play.circle.fill").font(.system(size: 17)).foregroundColor(Tint.green) }.buttonStyle(.plain).help(T("Посмотреть"))
                Button { e.showAnims = false } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary) }.buttonStyle(.plain).help(T("Закрыть"))
            }.padding(.horizontal, 12).frame(height: 38)
            Rectangle().fill(Theme.line).frame(height: 1)
            if list.isEmpty {
                VStack(spacing: 10) {
                    Sym("star").font(.system(size: 30)).foregroundColor(Tint.orange.opacity(0.7))
                    Text(T("На этом слайде анимации нет. Выберите объект и щёлкните эффект на вкладке «Анимация».")).font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center)
                }.padding(24).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(plan.steps.enumerated()), id: \.offset) { s in
                            ForEach(s.element, id: \.index) { x in row(x, x.index == s.element.first?.index ? plan.number(s.offset) : nil, longest, x.anim.whole + Anims.tail(x.anim, slide), x.index == now, list.count) }
                        }
                        Color.clear.frame(height: 50).contentShape(Rectangle()).onDrop(of: [.text], delegate: AnimDrop(e: e, index: list.count, last: true, place: $place))
                    }.padding(8)
                }
            }
        }.background(Theme.side)
    }

    private func row(_ x: AnimPlan.Item, _ number: Int?, _ longest: Double, _ whole: Double, _ on: Bool, _ count: Int) -> some View {
        let a = x.anim, tint = a.cls.color
        return HStack(spacing: 7) {
            Text(number.map { String($0) } ?? "").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundColor(.secondary).frame(width: 16, alignment: .trailing)
            Sym(a.start.icon).font(.system(size: 10.5)).foregroundColor(.secondary).frame(width: 14).help(T(a.start.title))
            Sym(a.cls == .media ? "play.rectangle.fill" : (a.cls == .path ? "point.topleft.down.curvedto.point.bottomright.up" : "star.fill")).font(.system(size: 12)).foregroundColor(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(name(a)).font(.system(size: 11.5, weight: on ? .semibold : .regular)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(AnimKind.title(a)).font(.system(size: 10)).foregroundColor(tint).lineLimit(1).fixedSize()
                    GeometryReader { g in
                        let w = g.size.width, from = CGFloat(x.at / longest) * w
                        Capsule().fill(tint.opacity(0.75)).frame(width: max(4, min(w - from, CGFloat(whole.isFinite ? whole / longest : 1) * w)), height: 5).offset(x: from, y: 4)
                    }.frame(height: 13)
                }
            }
            if on { Button { e.removeAnims([x.index]) } label: { Sym("trash").font(.system(size: 11.5)).foregroundColor(Tint.red) }.buttonStyle(.plain).help(T("Убрать анимацию")) }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(on ? tint.opacity(0.16) : Color.clear))
        .overlay(alignment: .top) { PlaceMark(on: place == x.index, across: false).offset(y: -8) }
        .overlay(alignment: .bottom) { PlaceMark(on: place == count && x.index == count - 1, across: false).offset(y: 8) }
        .contentShape(Rectangle())
        .onTapGesture { pick(x) }
        .onDrag { NSItemProvider(object: "anim:\(x.index)" as NSString) }
        .onDrop(of: [.text], delegate: AnimDrop(e: e, index: x.index, last: false, place: $place))
        .contextMenu {
            Button(T("Посмотреть")) { pick(x); e.previewAnims([x.index]) }
            Divider()
            ForEach(AnimStart.allCases, id: \.self) { s in Button { pick(x); e.changeAnim(all: false) { $0.starting(s) } } label: { if a.start == s { Label(T(s.title), systemImage: "checkmark") } else { Text(T(s.title)) } } }
            Divider()
            Button(T("Убрать анимацию")) { e.removeAnims([x.index]) }
        }
    }
    private func pick(_ x: AnimPlan.Item) {
        e.commit()
        if let o = e.animObject(x.anim.spid) { e.selection = [o] }
        e.animPick = x.index
        e.tab = "anim"
        e.canvas?.needsDisplay = true
    }
}

private struct AnimDrop: DropDelegate {
    let e: Editor, index: Int, last: Bool
    @Binding var place: Int?
    private func spot(_ i: DropInfo) -> Int { last || i.location.y < 20 ? index : index + 1 }
    func dropEntered(info: DropInfo) { place = spot(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? { let s = spot(info); if place != s { place = s }; return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { place = nil }
    func performDrop(info: DropInfo) -> Bool {
        let to = spot(info)
        place = nil
        guard let p = info.itemProviders(for: [.text]).first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { s, _ in
            guard let t = (s as? NSString) as String?, t.hasPrefix("anim:"), let from = Int(t.dropFirst(5)) else { return }
            DispatchQueue.main.async { e.moveAnim(from, to) }
        }
        return true
    }
}
