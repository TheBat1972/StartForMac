// Область идей дизайна: подбор раскладок и стилей, показ вариантов, применение.
import AppKit
import SwiftUI
import Combine

final class IdeaModel: ObservableObject {
    struct Shot: Identifiable { let id: String, title: String, look: String, image: NSImage, clever: Bool }
    struct Plan { let id: String, idea: Idea, look: IdeaLook, accent: Int, clever: Bool }
    @Published private(set) var shots: [Shot] = []
    @Published private(set) var busy = false
    @Published private(set) var more = false                // есть ли что показать ещё
    @Published private(set) var thinking = false            // ждём ответа ИИ
    @Published var trouble = ""
    @Published var wish = Habit.text("ideas.wish") ?? "" { didSet { Habit.set("ideas.wish", wish.isEmpty ? nil : wish) } }
    @Published private(set) var canThink = false            // есть из чего выбирать
    @Published private(set) var advised = false
    @Published private(set) var empty = false
    @Published var accent = min(6, max(1, Int(Habit.number("ideas.accent", 1)))) { didSet { Habit.set("ideas.accent", Double(accent)) } }
    @Published var style = Habit.text("ideas.look") ?? "" { didSet { Habit.set("ideas.look", style.isEmpty ? nil : style) } }
    var part0: Bool { !part.isEmpty }
    private var run = 0, seen: XNode?, tone = 0, kind = "", list: [Plan] = [], place = 0, limit = 0, bad = Set<String>()
    private var prints: [[Int]] = []
    private var clean: Deck?, part = "", number = 1
    static let portion = 18
    /// Слайд до применения идеи: следующая идея строится от него, а не поверх предыдущей
    private static var memo: [String: (deck: ObjectIdentifier, before: XNode, after: XNode, idea: String)] = [:]
    /// Каким стилем уже оформляли эту презентацию, в том числе придуманным ИИ: на других слайдах он предлагается первым
    private static var habit: [ObjectIdentifier: IdeaLook] = [:]
    /// Что ответил ИИ про слайд
    private static var minds: [String: (before: XNode, advice: Mind.Advice)] = [:]

    private static func known(_ e: Editor, _ p: String) -> (before: XNode, idea: String)? {
        guard let m = memo[p], m.deck == ObjectIdentifier(e.deck), let t = e.deck.tree(p), t === m.after else { return nil }
        return (m.before, m.idea)
    }
    static func applied(_ e: Editor) -> String? { e.part.flatMap { known(e, $0)?.idea } }

    func refresh(_ e: Editor, force: Bool = false) {
        guard let p = e.part, let t = e.deck.tree(p) else { run += 1; shots = []; list = []; busy = false; more = false; canThink = false; return }
        // Идею только что применили: варианты те же самые
        let same = seen === t || (seen != nil && seen === IdeaModel.known(e, p)?.before)
        if !force, tone == accent, kind == style, same { return }
        if !same { trouble = "" }
        let base = IdeaModel.known(e, p)?.before ?? t
        seen = base; tone = accent; kind = style; part = p; number = e.index + 1
        let d = Deck(copy: e.deck)
        if base !== t { d.putXML(p, base) }
        clean = d
        let st = Stuff.read(d, p)
        let usual = Idea.list(st), own = IdeaModel.habit[ObjectIdentifier(e.deck)]
        canThink = st.others == 0 && !(st.title.isEmpty && st.items.isEmpty && st.pics.isEmpty && st.parts.isEmpty)
        empty = st.empty
        list = []; advised = false
        if let m = IdeaModel.minds[p], m.before === base { list = clever(m.advice, st); advised = true }
        list += plan(usual, own)
        shots = []; prints = []; place = 0; bad = []; limit = IdeaModel.portion
        run += 1; busy = true
        step(run)
    }
    /// Придуманное ИИ — в варианты.
    private func clever(_ v: Mind.Advice, _ st: Stuff) -> [Plan] {
        var out: [Plan] = [], kept: [Poster] = [], s = st
        for x in v.posters {
            guard let p = x.checked(st), !kept.contains(where: { $0.twin(p) }) else { continue }
            kept.append(p)
            out.append(Plan(id: "ai." + p.id, idea: Idea(name: "ai." + p.id, title: p.name.isEmpty ? "Идея дизайна" : p.name, looks: IdeaLook.flat, st: st, make: { p.make($0) }), look: .soft, accent: 1, clever: true))
        }
        s.main = min(v.main, max(0, st.items.count - 1))
        s.marks = v.marks.count == st.items.count ? v.marks : []
        if !s.iconic { s.marks = [] }                   // тогда значки подберёт сама программа
        let all = v.picks.isEmpty ? [] : Idea.list(s)
        for (n, x) in v.picks.enumerated() {
            guard let i = all.first(where: { $0.name == x.layout }) else { continue }
            out.insert(Plan(id: "ai." + x.look.id, idea: i, look: x.look.fitted(i), accent: 1, clever: true), at: min(out.count, n * 2))
        }
        return out
    }
    /// Отпечаток картинки: одинаковые варианты под разными названиями не показываются
    private static func trace(_ i: NSImage) -> [Int] {
        guard let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil), let r = Raster(c, maxSide: 32) else { return [] }
        return (0..<(r.w * r.h)).flatMap { [Int(r.px[$0 * 4]), Int(r.px[$0 * 4 + 1]), Int(r.px[$0 * 4 + 2])] }
    }
    private func seenBefore(_ p: [Int]) -> Bool {
        prints.contains { (o: [Int]) -> Bool in
            guard o.count == p.count, !p.isEmpty else { return false }
            var d = 0, big = 0
            for k in 0..<p.count { let v = abs(o[k] - p[k]); d += v; if v > 40 { big += 1 } }
            return d < p.count * 5 && big < p.count * 4 / 100
        }
    }
    /// Сначала каждая раскладка по разу, и у соседних стили разные; потом то же в других стилях
    private func plan(_ l: [Idea], _ own: IdeaLook?) -> [Plan] {
        var out: [Plan] = []
        for r in 0..<IdeaLook.all.count {
            for (i, x) in l.enumerated() {
                var k = x.looks
                if !style.isEmpty { k = k.filter { $0.id == style } }
                guard r < k.count else { continue }
                var q = k[(i + r) % k.count]
                if let o = own, r == 0, i % 3 == 0, style.isEmpty, x.looks.count > 1 { q = o.fitted(x) }      // стиль презентации
                let id = x.name + "." + q.id
                if !out.contains(where: { $0.id == id }) { out.append(Plan(id: id, idea: x, look: q, accent: accent, clever: false)) }
            }
        }
        return out
    }
    private func build(_ d: Deck, _ x: Plan) -> Bool {
        guard let b = Board(d, part, x.idea.st, accent: x.accent, look: x.look) else { return false }
        if !x.idea.keep { b.clear() }
        b.ground()
        Idea.adorn(b)
        guard x.idea.make(b) else { return false }
        Idea.crown(b)
        if !x.idea.keep { b.sweep() }
        return true
    }
    /// По одному за раз: пока считается, программа отзывается
    private func step(_ me: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let m = self, m.run == me, let c = m.clean else { return }
            while m.place < m.list.count, m.bad.contains(m.key(m.list[m.place])) { m.place += 1 }
            guard m.place < m.list.count, m.shots.count < m.limit else { m.busy = false; m.more = m.place < m.list.count; return }
            let x = m.list[m.place]
            m.place += 1
            autoreleasepool {
                let d = Deck(copy: c)
                if m.build(d, x), let img = Renderer.image(d, m.part, number: m.number, width: 300) {
                    let p = IdeaModel.trace(img)
                    if !m.seenBefore(p) { m.prints.append(p); m.shots.append(Shot(id: x.id, title: x.idea.title, look: x.idea.looks.count > 1 ? x.look.title : "", image: img, clever: x.clever)) }
                } else { m.bad.insert(m.key(x)) }
            }
            m.step(me)
        }
    }
    /// Не поместилось в одном стиле — не поместится и в остальных
    private func key(_ x: Plan) -> String { x.idea.name }
    func next() { limit = shots.count + IdeaModel.portion; run += 1; busy = true; step(run) }

    /// id: nil — вернуть слайд, каким он был
    func use(_ e: Editor, _ id: String?) {
        guard let p = e.part, let t = e.deck.tree(p) else { return }
        e.commit()
        let base = IdeaModel.known(e, p)?.before ?? e.deck.tree(p) ?? t, x = id.flatMap { i in list.first { $0.id == i } }
        // Слайд успели изменить, а варианты ещё от прежнего
        guard id == nil || (x != nil && p == part && base === seen) else { NSSound.beep(); refresh(e); return }
        e.edit(id == nil ? "Без идеи дизайна" : "Идея дизайна") {
            let s = e.deck.edit(p), c = base.copy()
            s.attrs = c.attrs; s.kids = c.kids
            if let i = x { _ = build(e.deck, i) }
            // Картинки, которых в этой идее нет, понадобятся следующей и кнопке «Вернуть как было»
            e.deck.spare[p] = x == nil ? nil : base
            e.deck.pruneImages(p)
            e.selection = []
        }
        if let i = x, let now = e.deck.tree(p) {
            IdeaModel.memo[p] = (ObjectIdentifier(e.deck), base, now, i.id)
            if i.idea.looks.count > 1 { IdeaModel.habit[ObjectIdentifier(e.deck)] = i.look }
        } else { IdeaModel.memo[p] = nil; seen = e.deck.tree(p); if let m = IdeaModel.minds[p], m.before === base, let now = seen { IdeaModel.minds[p] = (now, m.advice) } }
        objectWillChange.send()
    }

    /// Спросить у ИИ, как лучше оформить слайд. Текст слайда при этом не меняется
    func think(_ e: Editor) {
        guard !thinking, let p = e.part, let d = clean, p == part, let base = seen else { return }
        let st = Stuff.read(d, p), c = Ctx(d, p)
        let colors = (1...6).map { (i: Int) -> String in
            let x = c.themeColor("accent\(i)")
            return String(format: "%02X%02X%02X", Int(x.r * 255), Int(x.g * 255), Int(x.b * 255))
        }
        trouble = ""; thinking = true
        let view = Renderer.image(d, p, number: number, width: 768, scale: 1)?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
        let before = IdeaModel.minds[p].flatMap { $0.before === base ? $0.advice : nil } ?? Mind.Advice()
        var fresh = Mind.Advice(), sad: String?
        Mind.design(st, Idea.list(st), colors, wish: wish.trimmingCharacters(in: .whitespacesAndNewlines), old: before, view: view) { [weak self, weak e] r in
            guard let m = self else { return }
            switch r {
            case .some(.failure(let f)): sad = f.text
            case .some(.success(let v)):
                MindLink.shared.worked()
                // Ответы приходят по очереди и сразу показываются; прежние варианты остаются ниже
                fresh.picks += v.picks; fresh.posters += v.posters
                if !v.marks.isEmpty { fresh.marks = v.marks; fresh.main = v.main }
                var all = fresh
                all.picks = Array((fresh.picks + before.picks).prefix(18)); all.posters = Array((fresh.posters + before.posters).prefix(30))
                if all.marks.isEmpty { all.marks = before.marks; all.main = before.main }
                IdeaModel.minds[p] = (base, all)
                if let x = e, x.part == p { m.refresh(x, force: true) }
            case .none:
                m.thinking = false
                if fresh.picks.isEmpty, fresh.posters.isEmpty { m.trouble = sad ?? T("ИИ ответил непонятно. Попробуйте ещё раз.") }
            }
        }
    }
}

struct IdeaPane: View {
    @ObservedObject var e: Editor
    @StateObject private var m = IdeaModel()
    @State private var even = ""          // ответ кнопки «Выровнять»
    init(e: Editor) { self.e = e }

    private func chip(_ id: String, _ title: String) -> some View {
        let on = m.style == id
        return Button { m.style = id; m.refresh(e) } label: {
            Text(title).font(.system(size: 11, weight: on ? .semibold : .regular)).foregroundColor(on ? .white : .primary).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(on ? Tint.violet : Color.primary.opacity(0.07))).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
    private var smart: some View {
        VStack(alignment: .leading, spacing: 6) {
            if m.empty { Text(T("Слайд пока пустой, поэтому меняется только фон. Напишите заголовок или список, вставьте фотографию — и появятся десятки раскладок.")).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            else if !m.canThink, !m.busy, m.part0 { Text(T("Этот слайд — схема, таблица или группа фигур. Их части связаны местами, поэтому переставлять их программа не будет.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            TextField(T("Пожелание: строже, в синих тонах…"), text: $m.wish, onCommit: { if m.canThink { m.think(e) } }).textFieldStyle(.roundedBorder).font(.system(size: 11.5))
            Button { m.think(e) } label: {
                HStack(spacing: 6) {
                    if m.thinking { ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 16, height: 16) } else { Sym("sparkles").font(.system(size: 13)) }
                    Text(T(m.thinking ? "ИИ придумывает…" : (m.advised ? "Придумать ещё" : "Придумать с ИИ"))).font(.system(size: 12, weight: .medium))
                }.frame(maxWidth: .infinity).frame(height: 28)
            }.buttonStyle(RibbonButton(on: true, tint: Tint.violet)).disabled(!m.canThink || m.thinking)
                .help(T("ИИ посмотрит на слайд и придумает оформление: палитру, фон, узор, раскладку и значки. Текст он не меняет"))
            Button { even = e.tidyUp() ? "" : T("Здесь уже всё ровно") } label: {
                HStack(spacing: 6) { Sym("align.horizontal.left.fill").font(.system(size: 12)); Text(even.isEmpty ? T("Выровнять") : even).font(.system(size: 12, weight: .medium)) }.frame(maxWidth: .infinity).frame(height: 26)
            }.buttonStyle(RibbonButton(on: true, tint: Tint.teal))
                .help(T("Почти ровное станет ровным: общие края, одинаковые размеры и промежутки, значки в середине кружков. Дизайн не меняется. Если выделено несколько объектов, выравниваются только они"))
            HStack(alignment: .firstTextBaseline, spacing: 5) { MindDot(); Text(m.trouble.isEmpty ? Mind.place : m.trouble).font(.system(size: 10.5)).foregroundColor(m.trouble.isEmpty ? .secondary : Tint.red).fixedSize(horizontal: false, vertical: true) }
        }.padding(.horizontal, 12).padding(.vertical, 9)
    }
    private func card(_ x: IdeaModel.Shot, _ now: String?, _ ratio: CGFloat) -> some View {
        let on = x.id == now, name = x.look.isEmpty ? T(x.title) : (x.clever ? T(x.look) : T(x.title) + " · " + T(x.look))
        return Button { m.use(e, x.id) } label: {
            VStack(spacing: 4) {
                Image(nsImage: x.image).resizable().interpolation(.high).aspectRatio(ratio, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Tint.violet : Theme.line, lineWidth: on ? 3 : 1))
                    .overlay(Group { if x.clever { Sym("sparkles").font(.system(size: 9)).foregroundColor(.white).padding(3).background(Circle().fill(Tint.violet)).padding(4) } }, alignment: .topTrailing)
                Text(name).font(.system(size: 10.5, weight: on ? .semibold : .regular)).foregroundColor(on ? Tint.violet : .primary).lineLimit(1).truncationMode(.tail)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(name)
    }

    var body: some View {
        let now = IdeaModel.applied(e), z = e.deck.size, c = e.part.map { Ctx(e.deck, $0) }, ratio = z.width / max(1, z.height)
        VStack(spacing: 0) {
            PaneHead(icon: "wand.and.stars", title: T("Идеи дизайна"), tint: Tint.violet, close: { e.side = nil }) {
                if m.busy { ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 16, height: 16) }
            }
            smart
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 8) {
                Text(T("Цвет")).font(.system(size: 11.5)).foregroundColor(.secondary)
                ForEach(1..<7, id: \.self) { i in
                    Button { m.accent = i; m.refresh(e) } label: { Circle().fill(Color(nsColor: (c?.themeColor("accent\(i)") ?? .black).ns)).frame(width: 19, height: 19).overlay(Circle().stroke(Color.primary.opacity(m.accent == i ? 0.85 : 0.15), lineWidth: m.accent == i ? 2 : 1)) }.buttonStyle(.plain).help(T("Цвет темы для идей"))
                }
                Spacer()
            }.padding(.horizontal, 12).frame(height: 34)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    chip("", T("Все стили"))
                    ForEach(IdeaLook.all) { l in chip(l.id, T(l.title)) }
                }.padding(.horizontal, 12)
            }.frame(height: 30)
            Rectangle().fill(Theme.line).frame(height: 1).padding(.top, 3)
            // Закреплено: видно, как бы далеко ни прокрутили варианты
            if now != nil {
                Button { m.use(e, nil) } label: { Label(T("Вернуть как было"), systemImage: "arrow.uturn.backward").font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 28) }
                    .buttonStyle(RibbonButton(on: true, tint: Tint.orange)).padding(.horizontal, 12).padding(.vertical, 7)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            ScrollView {
                VStack(spacing: 10) {
                    if m.shots.isEmpty, !m.busy {
                        VStack(spacing: 9) {
                            Sym("wand.and.stars").font(.system(size: 30)).foregroundColor(Tint.violet.opacity(0.7))
                            Text(T(m.style.isEmpty ? "Для этого слайда идей нет. Лучше всего получается с заголовком, списком или фотографией." : "В этом стиле для слайда ничего не подошло. Выберите «Все стили».")).font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center)
                        }.padding(24)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 10)], spacing: 12) {
                        ForEach(m.shots) { x in card(x, now, ratio) }
                    }
                    if m.more, !m.busy { Button { m.next() } label: { Label(T("Ещё варианты"), systemImage: "plus").font(.system(size: 12)).frame(maxWidth: .infinity).frame(height: 28) }.buttonStyle(RibbonButton(on: true, tint: Tint.violet)) }
                }.padding(11)
            }
        }
        .background(Theme.side)
        .onAppear { m.refresh(e); MindLink.shared.wake() }
        .onChange(of: even) { x in if !x.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { even = "" } } }
        .onReceive(e.$revision.debounce(for: .seconds(0.6), scheduler: DispatchQueue.main)) { _ in m.refresh(e) }
        .onChange(of: e.index) { _ in DispatchQueue.main.async { m.refresh(e) } }
        .onReceive(NotificationCenter.default.publisher(for: .mindChanged)) { _ in m.trouble = "" }
    }
}
