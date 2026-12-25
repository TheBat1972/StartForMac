// Сортировщик: все слайды плитками. Порядок меняют мышью, действия работают сразу для нескольких выбранных.
import AppKit
import SwiftUI

extension Editor {
    /// Номера слайдов, к которым относятся действия
    var chosen: [Int] {
        let s = slides
        guard let p = part, picked.contains(p) else { return s.isEmpty ? [] : [index] }
        return s.indices.filter { picked.contains(s[$0]) }
    }

    func setSorting(_ on: Bool) {
        guard on != sorting, !(on && masterMode) else { return }
        if on {
            commit()
            tool = nil
            selection = []
            if let p = part, !picked.contains(p) { picked = [p] }
        }
        sorting = on
        // Рабочее поле под плитками прячется: иначе оно перехватывало бы мышь и перетаскивание
        var v: NSView? = scroll, split: NSView?
        while let x = v { if x is NSSplitView { split = x }; v = x.superview }
        split?.isHidden = on
        if !on, let c = canvas { c.reload(); c.window?.makeFirstResponder(c) }
    }

    /// Щелчок по плитке: ⌘ добавляет и убирает, ⇧ выделяет подряд
    func pick(_ i: Int, _ m: NSEvent.ModifierFlags) {
        let s = slides
        guard i < s.count else { return }
        if m.contains(.shift), let a = anchor.flatMap({ s.firstIndex(of: $0) }) {
            picked = Set(s[min(a, i)...max(a, i)])
        } else if m.contains(.command) {
            if picked.contains(s[i]), picked.count > 1 {
                picked.remove(s[i])
                if i == index, let n = s.firstIndex(where: { picked.contains($0) }) { go(n, keep: true) }
                return
            }
            picked.insert(s[i]); anchor = s[i]
        } else { picked = [s[i]]; anchor = s[i] }
        go(i, keep: true)
    }

    /// Выбранные слайды встают подряд перед слайдом с номером to
    func moveSlides(_ from: [Int], _ to: Int) {
        if masterMode { NSSound.beep(); return }
        let s = slides, parts = from.filter { $0 < s.count }.map { s[$0] }
        guard !parts.isEmpty else { return }
        let next = to < s.count ? s[to...].first(where: { !parts.contains($0) }) : nil
        var order = s.filter { !parts.contains($0) }
        order.insert(contentsOf: parts, at: next.flatMap { order.firstIndex(of: $0) } ?? order.count)
        guard order != s else { return }
        let now = part
        edit("Перемещение слайда") {
            for p in parts {
                let l = slides
                guard let a = l.firstIndex(of: p) else { continue }
                deck.moveSlide(from: a, to: next.flatMap { l.firstIndex(of: $0) } ?? l.count)
            }
            if let n = now, let i = slides.firstIndex(of: n) { index = i }
        }
    }
}

/// Принимает клавиши, пока открыты плитки
struct GridKeys: NSViewRepresentable {
    let e: Editor, columns: Int
    final class V: NSView {
        weak var e: Editor?
        var columns = 1
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { [weak self] in
            guard let v = self else { return }
            v.window?.makeFirstResponder(v)
        } }
        override func keyDown(with ev: NSEvent) {
            guard let e = e, !e.slides.isEmpty else { return }
            let shift = ev.modifierFlags.intersection(.shift)
            func to(_ i: Int) { e.pick(min(max(i, 0), e.slides.count - 1), shift) }
            switch ev.keyCode {
            case 123: to(e.index - 1)
            case 124: to(e.index + 1)
            case 126: if e.index >= columns { to(e.index - columns) }
            case 125: to(e.index + columns)
            case 115: to(0)
            case 119: to(e.slides.count - 1)
            case 51, 117: e.deleteSlide()
            case 53 where !e.cutting.isEmpty: e.cancelCut()
            case 36, 76, 53: e.setSorting(false)
            default: super.keyDown(with: ev)
            }
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.e = e; v.columns = columns; e.grid = v; return v }
    func updateNSView(_ v: V, context: Context) { v.columns = columns }
}

struct SlideGrid: View {
    @ObservedObject var e: Editor
    @State private var place: Int?          // перед каким слайдом встанут перетаскиваемые
    private let gap: CGFloat = 20

    var body: some View {
        GeometryReader { g in
            let w = CGFloat(e.tile), n = max(1, Int((g.size.width - 24) / (w + gap)))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: gap), count: n), spacing: gap) {
                        ForEach(e.groups) { q in
                            Section {
                                if !q.isReal || !e.folded.contains(q.id) { ForEach(q.items, id: \.element) { x in tile(x.offset, x.element, w) } }
                            } header: { if q.isReal { ChapterBar(e: e, g: q).frame(width: CGFloat(n) * (w + gap) - gap) } }
                        }
                    }.padding(.vertical, 20).frame(maxWidth: .infinity)
                }
                .onChange(of: e.index) { i in if i < e.slides.count { proxy.scrollTo(e.slides[i]) } }
                .onAppear { if let p = e.part { proxy.scrollTo(p, anchor: .center) } }
            }
            .background(GridKeys(e: e, columns: n))
        }.background(Theme.side)
    }

    private func tile(_ i: Int, _ part: String, _ w: CGFloat) -> some View {
        let on = e.picked.contains(part), hidden = e.deck.isHidden(part), s = e.deck.size, h = w * s.height / s.width
        return VStack(spacing: 6) {
            Group {
                if let im = Thumbs.image(e.deck, part, i + 1, wide: w > 200) { Image(nsImage: im).resizable().interpolation(.high) } else { Color.white }
            }
            .frame(width: w, height: h).opacity(e.cutting.contains(part) ? 0.3 : (hidden ? 0.4 : 1)).background(Color.white.opacity(hidden ? 0.3 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line, lineWidth: 1))
            .overlay { if e.cutting.contains(part) { CutMark() } }
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            .padding(4)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Theme.accent : Color.clear, lineWidth: 3))
            .padding(-4)
            HStack(spacing: 5) {
                Text("\(i + 1)").font(.system(size: 11.5, weight: on ? .bold : .medium)).foregroundColor(on ? .white : .secondary)
                    .padding(.horizontal, 7).padding(.vertical, 1.5).background(Capsule().fill(on ? Theme.accent : Color.gray.opacity(0.15)))
                if hidden { Sym("eye.slash.fill").font(.system(size: 11)).foregroundColor(Tint.gray).help(T("Слайд скрыт")) }
                SlideMarks(e: e, part: part)
                Spacer(minLength: 0)
            }
        }
        .frame(width: w)
        // Черта показывает, куда встанет слайд
        .overlay(alignment: .leading) { PlaceMark(on: place == i, across: true).offset(x: -gap / 2 - 7) }
        .overlay(alignment: .trailing) { PlaceMark(on: place == i + 1 && i + 1 == e.slides.count, across: true).offset(x: gap / 2 + 7) }
        .zIndex(place == i || place == i + 1 ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture {
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { e.go(i); e.setSorting(false); return }
            e.pick(i, NSEvent.modifierFlags)
            if let v = e.grid { v.window?.makeFirstResponder(v) }
        }
        .onDrag { NSItemProvider(object: "slide:\(i)" as NSString) } preview: { SlideDrag(e: e, index: i) }
        .onDrop(of: [.text], delegate: SlideDrop(e: e, index: i, length: w, across: true, place: $place))
        .contextMenu { menu(i, part, hidden) }
        .id(part)
    }

    @ViewBuilder private func menu(_ i: Int, _ part: String, _ hidden: Bool) -> some View {
        let take = { if !e.picked.contains(part) { e.pick(i, []) } }       // меню по невыбранной плитке относится к ней
        Button(T("Открыть слайд")) { e.go(i); e.setSorting(false) }
        Divider()
        Button(Keys.menu("Создать слайд")) { take(); e.newSlide() }
        Button(Keys.menu("Дублировать слайд")) { take(); e.duplicateSlide() }
        Button(Keys.menu("Вырезать")) { take(); e.cutSlide() }
        Button(Keys.menu("Копировать")) { take(); e.copySlide() }
        Button(Keys.menu("Вставить")) { take(); e.paste() }
        Divider()
        Button(T("Переместить в начало")) { take(); e.moveSlides(e.chosen, 0) }
        Button(T("Переместить в конец")) { take(); e.moveSlides(e.chosen, e.slides.count) }
        Divider()
        Button(T(hidden ? "Показывать слайд" : "Скрыть слайд")) { take(); e.go(i, keep: true); e.toggleHidden() }
        Button(T("Начать раздел с этого слайда…")) { take(); e.go(i, keep: true); e.addChapter() }
        Button(Keys.menu("Удалить слайд")) { take(); e.deleteSlide() }
    }
}

/// Пометка вырезанного слайда
struct CutMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).stroke(Tint.red, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            Image(systemName: "scissors").font(.system(size: 15, weight: .bold)).foregroundColor(.white).frame(width: 30, height: 30).background(Circle().fill(Tint.red))
        }
    }
}

/// Куда встанут слайды: тонкая линия с колечком в начале, поверх соседних слайдов
struct PlaceMark: View {
    let on: Bool, across: Bool        // across — между плитками, линия стоит вертикально
    var body: some View {
        if on {
            ZStack(alignment: across ? .top : .leading) {
                Capsule().fill(Theme.accent).frame(width: across ? 2.5 : nil, height: across ? nil : 2.5).padding(across ? .top : .leading, 7)
                Circle().stroke(Theme.accent, lineWidth: 2).frame(width: 6, height: 6)
            }
            .frame(width: across ? 14 : nil, height: across ? nil : 14)
            .allowsHitTesting(false)
        }
    }
}

/// Что едет под мышью: слайд и сколько их всего
struct SlideDrag: View {
    let e: Editor, index: Int
    var body: some View {
        let s = e.slides, n = index < s.count && e.picked.contains(s[index]) ? e.picked.count : 1
        ZStack(alignment: .topTrailing) {
            Group { if index < s.count, let i = Thumbs.image(e.deck, s[index], index + 1) { Image(nsImage: i).resizable() } else { Color.white } }
                .frame(width: 116, height: 116 * e.deck.size.height / max(1, e.deck.size.width)).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.accent, lineWidth: 2)).opacity(0.45).padding(9)      // сквозь него видно, куда он встанет
            if n > 1 { Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundColor(.white).padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Theme.accent)) }
        }
    }
}

/// Приём слайдов между плитками (across) или строками панели. length — ширина плитки или высота строки
struct SlideDrop: DropDelegate {
    let e: Editor, index: Int, length: CGFloat, across: Bool
    @Binding var place: Int?
    private func spot(_ i: DropInfo) -> Int { (across ? i.location.x : i.location.y) < length / 2 ? index : min(index + 1, e.slides.count) }
    func dropEntered(info: DropInfo) { place = spot(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? { let s = spot(info); if place != s { place = s }; return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { place = nil }
    func performDrop(info: DropInfo) -> Bool {
        let to = spot(info)
        place = nil
        guard let p = info.itemProviders(for: [.text]).first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { s, _ in
            guard let t = (s as? NSString) as String?, t.hasPrefix("slide:"), let from = Int(t.dropFirst(6)) else { return }
            DispatchQueue.main.async {
                let l = e.slides
                guard from < l.count else { return }
                // Потянули за одну из выбранных — едут все выбранные
                if !e.picked.contains(l[from]) { e.pick(from, []) }
                e.moveSlides(l.indices.filter { e.picked.contains(l[$0]) }, to)
            }
        }
        return true
    }
}
