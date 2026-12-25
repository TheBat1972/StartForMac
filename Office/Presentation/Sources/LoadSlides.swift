// «Загрузить слайды»: выбрать презентацию, отметить нужные слайды плитками и добавить их после текущего.
import AppKit
import SwiftUI

final class LoadModel: ObservableObject {
    let here: Deck
    @Published var deck: Deck
    @Published var name: String
    @Published var picked = Set<Int>()
    @Published var keep = UserDefaults.standard.bool(forKey: "loadKeepLook") { didSet { UserDefaults.standard.set(keep, forKey: "loadKeepLook") } }
    private var anchor: Int?
    init(_ here: Deck, _ d: Deck, _ n: String) { self.here = here; deck = d; name = n }

    func tap(_ i: Int) {
        if NSEvent.modifierFlags.contains(.shift), let a = anchor { for k in min(a, i)...max(a, i) { picked.insert(k) } }
        else if picked.contains(i) { picked.remove(i) } else { picked.insert(i) }
        anchor = i
    }
    func change() {
        guard let (d, n) = Editor.openOther(T("Выберите презентацию, из которой взять слайды")) else { return }
        picked = []; anchor = nil; deck = d; name = n
    }
}

struct LoadView: View {
    @ObservedObject var m: LoadModel
    @State private var tile = 210.0
    let cancel: () -> Void, done: () -> Void

    var body: some View {
        let list = m.deck.slides, z = m.deck.size, other = abs(z.width - m.here.size.width) > 2 || abs(z.height - m.here.size.height) > 2
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Sym("square.and.arrow.down.on.square.fill").font(.system(size: 21)).foregroundColor(Tint.steel)
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.name).font(.system(size: 14, weight: .bold)).lineLimit(1).truncationMode(.middle)
                    Text(Tf("Слайдов в файле: %@", String(list.count)) + ". " + T("Щелчок выбирает слайд, ⇧ — все до него")).font(.system(size: 11.5)).foregroundColor(.secondary)
                }
                Spacer()
                Slider(value: $tile, in: 130...380).controlSize(.small).frame(width: 110)
                Button(T("Другой файл…")) { m.change() }
                Button(T(m.picked.count == list.count ? "Снять отметки" : "Выбрать все")) { m.picked = m.picked.count == list.count ? [] : Set(list.indices) }
            }.padding(.horizontal, 16).frame(height: 54)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tile, maximum: tile * 1.5), spacing: 18)], spacing: 16) {
                    ForEach(Array(list.enumerated()), id: \.element) { x in card(x.offset, x.element, z) }
                }.padding(20)
            }.background(Theme.side)
            if other {
                HStack(spacing: 8) { Sym("exclamationmark.triangle.fill").foregroundColor(Tint.orange); Text(T("Размер слайдов в файлах разный: объекты встанут на прежние места, но края могут не совпасть.")).font(.system(size: 11.5)); Spacer() }
                    .padding(.horizontal, 16).frame(height: 32).background(Tint.orange.opacity(0.10))
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 10) {
                Toggle(T("Сохранить исходное оформление"), isOn: $m.keep).toggleStyle(.checkbox).help(T("Включено: слайды придут со своим фоном, шрифтами и цветами. Выключено: примут вид этой презентации"))
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(Tf("Добавить слайды: %@", String(m.picked.count)), action: done).keyboardShortcut(.defaultAction).disabled(m.picked.isEmpty)
            }.padding(.horizontal, 16).frame(height: 52)
        }.background(Theme.bar)
    }
    private func card(_ i: Int, _ part: String, _ z: CGSize) -> some View {
        let on = m.picked.contains(i), hidden = m.deck.isHidden(part)
        return Button { m.tap(i) } label: {
            VStack(spacing: 6) {
                Group { if let p = Thumbs.image(m.deck, part, i + 1, wide: true) { Image(nsImage: p).resizable().interpolation(.high) } else { Color.white } }
                    .aspectRatio(z.width / max(1, z.height), contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Theme.accent : Theme.line, lineWidth: on ? 3.5 : 1))
                    .overlay(alignment: .topTrailing) {
                        ZStack {
                            Circle().fill(on ? Theme.accent : Color.black.opacity(0.28)).frame(width: 23, height: 23)
                            Circle().stroke(Color.white, lineWidth: 1.6).frame(width: 23, height: 23)
                            if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white) }
                        }.padding(7)
                    }
                HStack(spacing: 5) { Text(String(i + 1)).font(.system(size: 12, weight: on ? .bold : .regular)); if hidden { Sym("eye.slash.fill").font(.system(size: 10)).help(T("Скрыт")) } }.foregroundColor(on ? Theme.accent : .secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

extension Editor {
    func loadSlides() {
        commit()
        guard let win = canvas?.window, let (d, name) = Editor.openOther(T("Выберите презентацию, из которой взять слайды")) else { return }
        let m = LoadModel(deck, d, name), w = Editor.sheet(win, 1080, 760)
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: LoadView(m: m, cancel: { close() }, done: { [weak self] in
            close()
            let l = m.deck.slides
            self?.insertSlides(m.deck, m.picked.sorted().filter { $0 < l.count }.map { l[$0] }, keep: m.keep)
        }))
        win.beginSheet(w)
    }
    /// Слайды из другой презентации встают после текущего и остаются выбранными
    func insertSlides(_ from: Deck, _ parts: [String], keep: Bool) {
        guard !parts.isEmpty, !masterMode else { NSSound.beep(); return }
        let first = slides.isEmpty ? 0 : min((chosen.last ?? index) + 1, slides.count)
        edit("Загрузка слайдов") {
            let t = Transfer(from: from, to: deck)
            var new: [String] = []
            for p in parts { if let n = t.slide(p, at: first + new.count, keep: keep) { new.append(n) } }
            index = min(first, max(0, slides.count - 1)); selection = []
            picked = Set(new)
        }
    }
}
