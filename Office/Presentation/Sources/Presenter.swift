// Экран докладчика: живой слайд, справа следующий, снизу заметки. Всё, что можно в показе, можно и здесь.
import AppKit
import SwiftUI

private struct SurfaceHost: NSViewRepresentable {
    let s: Show
    func makeNSView(context: Context) -> ShowSurface {
        ShowSurface(s, audience: false, NSRect(x: 0, y: 0, width: 640, height: 360))
    }
    func updateNSView(_ v: ShowSurface, context: Context) {}
}

/// Кнопка экрана докладчика: значок, подпись и клавиша
private struct StageButton: View {
    let icon: String, title: String
    var key = ""
    var tint = Color.white
    var on = false
    let run: () -> Void
    var body: some View {
        Button(action: run) {
            VStack(spacing: 3) {
                Sym(icon).font(.system(size: 17, weight: .medium)).foregroundColor(on ? .white : tint).frame(height: 21)
                HStack(spacing: 4) {
                    Text(T(title)).font(.system(size: 10.5)).foregroundColor(.white.opacity(0.88)).lineLimit(1)
                    if !key.isEmpty { Text(T(key)).font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.6)).padding(.horizontal, 3.5).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.14))) }
                }
            }.padding(.horizontal, 10).frame(height: 48).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? tint.opacity(0.65) : Color.white.opacity(0.07)))
        }.buttonStyle(.plain).focusable(false)
    }
}

struct PresenterView: View {
    @ObservedObject var s: Show
    @AppStorage("presenterNotes") private var size = 22.0
    @AppStorage("presenterNotesHeight") private var high = 230.0
    private let back = Color(white: 0.09), card = Color(white: 0.145)

    static func clock(_ t: Double) -> String { let n = Int(max(0, t)); return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) }

    var body: some View {
        ZStack {
            back
            GeometryReader { g in
                let most = max(70, Double(g.size.height) - 66 - 14 - 300 - (s.rec == nil ? 0 : 56)), h = min(max(high, 70), most)      // слайду остаётся не меньше 300
                VStack(spacing: 0) {
                    top
                    if let r = s.rec { RecBar(r: r, s: s) }
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 10) {
                            SurfaceHost(s: s).aspectRatio(s.e.deck.size.width / max(1, s.e.deck.size.height), contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.16))).frame(maxWidth: .infinity, maxHeight: .infinity)
                            if let f = s.focus { FilmBar(m: f).frame(maxWidth: 760) }
                            tools
                        }
                        side.frame(width: 290)
                    }.padding(14).frame(maxHeight: .infinity)
                    NotesGrip(height: $high, now: h, most: most)
                    notes.frame(height: CGFloat(h))
                }
            }
            if let r = s.rec { RecCount(r: r) }
            if s.grid { all }
            if s.screens { ScreensPanel(s: s) }
        }.environment(\.colorScheme, .dark).ignoresSafeArea()
    }

    private var top: some View {
        HStack(spacing: 14) {
            TimelineView(.periodic(from: Date(), by: 0.5)) { _ in
                Text(PresenterView.clock(s.elapsed)).font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(s.since == nil ? .white.opacity(0.5) : Color(red: 0.45, green: 0.90, blue: 0.60))
            }
            HStack(spacing: 4) {
                small(s.since == nil ? "play.fill" : "pause.fill", s.since == nil ? "Продолжить отсчёт" : "Остановить отсчёт") { s.toggleTimer() }
                small("arrow.counterclockwise", "Начать отсчёт заново") { s.resetTimer() }
            }
            Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 26)
            TimelineView(.periodic(from: Date(), by: 1)) { t in
                HStack(spacing: 6) { Sym("clock").foregroundColor(.white.opacity(0.6)); Text(t.date, style: .time).font(.system(size: 19, weight: .medium).monospacedDigit()) }.foregroundColor(.white.opacity(0.9))
            }
            Spacer()
            Text(s.isOver ? T("Конец показа") : Tf("Слайд %@ из %@", String(s.number), String(s.e.slides.count))).font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
            Spacer()
            StageButton(icon: "arrow.left.arrow.right", title: NSScreen.screens.count > 1 ? "Поменять экраны" : "Вид зрителей", key: "X", tint: Tint.orange) { s.swap() }
            StageButton(icon: "display.2", title: "Экраны…", tint: Tint.blue, on: s.screens) { s.grid = false; s.screens.toggle() }
            StageButton(icon: "xmark.circle.fill", title: s.rec == nil ? "Завершить показ" : "Закончить и сохранить", key: "Esc", tint: Tint.red) { s.finish() }
        }.padding(.horizontal, 18).frame(height: 66).background(card)
    }

    private func small(_ icon: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Sym(icon).font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.85)).frame(width: 28, height: 28).background(Circle().fill(Color.white.opacity(0.10))) }
            .buttonStyle(.plain).focusable(false).help(T(help))
    }

    private static let inks: [NSColor] = [NSColor(srgbRed: 0.95, green: 0.15, blue: 0.15, alpha: 1), NSColor(srgbRed: 1, green: 0.80, blue: 0.10, alpha: 1), NSColor(srgbRed: 0.15, green: 0.70, blue: 0.35, alpha: 1), NSColor(srgbRed: 0.15, green: 0.45, blue: 1, alpha: 1)]

    private var tools: some View {
        HStack(spacing: 7) {
            StageButton(icon: "chevron.left", title: "Назад", key: "←") { s.step(-1) }
            StageButton(icon: "chevron.right", title: "Дальше", key: "→", tint: Tint.green) { s.step(1) }
            Spacer(minLength: 4)
            StageButton(icon: "dot.radiowaves.left.and.right", title: "Указка", key: "L", tint: Tint.red, on: s.tool == .laser) { s.tool = s.tool == .laser ? .none : .laser }
            StageButton(icon: "pencil.tip", title: "Рисовать", key: "R", tint: Tint.pink, on: s.tool == .pen) { s.tool = s.tool == .pen ? .none : .pen }
            if s.tool == .pen {
                HStack(spacing: 5) {
                    ForEach(0..<PresenterView.inks.count, id: \.self) { i in
                        let c = PresenterView.inks[i]
                        Button { s.ink = c } label: { Circle().fill(Color(nsColor: c)).frame(width: 17, height: 17).overlay(Circle().stroke(Color.white, lineWidth: s.ink == c ? 2.5 : 0)) }.buttonStyle(.plain).focusable(false)
                    }
                }
            }
            StageButton(icon: "eraser", title: "Стереть", key: "E", tint: Tint.gray) { s.erase() }
            Spacer(minLength: 4)
            StageButton(icon: s.black ? "sun.max.fill" : "moon.fill", title: s.black ? "Показать слайд" : "Чёрный экран", key: "B", tint: Tint.violet, on: s.black) { s.shade(!s.black) }
            StageButton(icon: "square.grid.2x2.fill", title: "Все слайды", key: "G", tint: Tint.teal, on: s.grid) { s.screens = false; s.grid.toggle() }
        }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(T("Следующий слайд")).font(.system(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.65))
            if let n = s.next {
                let z = s.e.deck.size
                Button { s.jump(n.number - 1) } label: {
                    Group { if let i = Thumbs.image(s.e.deck, n.part, n.number, wide: true) { Image(nsImage: i).resizable().interpolation(.high) } else { Color.white } }
                        .aspectRatio(z.width / max(1, z.height), contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.18)))
                }.buttonStyle(.plain).focusable(false).help(T("Перейти сразу к этому слайду"))
            } else {
                Text(T("Это последний слайд")).font(.system(size: 13)).foregroundColor(.white.opacity(0.6)).frame(maxWidth: .infinity).frame(height: 130).background(RoundedRectangle(cornerRadius: 5).fill(card))
            }
            if s.waiting > 0 {      // чтобы щелчок не стал неожиданностью
                HStack(spacing: 7) { Sym(s.waitingFilm ? "play.rectangle.fill" : "star.fill").foregroundColor(s.waitingFilm ? Tint.pink : Tint.orange); Text(s.waitingFilm ? T("Следующий щелчок запустит видео") : Tf("Анимация: осталось щелчков — %@", String(s.waiting))).font(.system(size: 12)) }
                    .foregroundColor(.white.opacity(0.9)).padding(9).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 7).fill(Tint.pink.opacity(0.18)))
            }
            Spacer(minLength: 0)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Sym("note.text").foregroundColor(Tint.orange)
                Text(T("Заметки")).font(.system(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                Spacer()
                small("textformat.size.smaller", "Мельче") { size = max(12, size - 2) }
                small("textformat.size.larger", "Крупнее") { size = min(60, size + 2) }
            }.padding(.horizontal, 18).padding(.vertical, 7)
            ScrollView {
                let t = s.notes
                Text(t.isEmpty ? T("К этому слайду заметок нет") : t).font(.system(size: CGFloat(t.isEmpty ? 14 : size))).lineSpacing(CGFloat(size) * 0.22)
                    .foregroundColor(.white.opacity(t.isEmpty ? 0.4 : 0.95)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.bottom, 16)
            }.id(s.part ?? "")
        }.background(card)
    }

    private var all: some View {
        let list = s.e.slides, z = s.e.deck.size
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 18)], spacing: 18) {
                ForEach(Array(list.enumerated()), id: \.element) { x in
                    let on = x.offset + 1 == s.number && !s.isOver, hidden = s.e.deck.isHidden(x.element)
                    Button { s.jump(x.offset) } label: {
                        VStack(spacing: 6) {
                            Group { if let i = Thumbs.image(s.e.deck, x.element, x.offset + 1, wide: true) { Image(nsImage: i).resizable().interpolation(.high) } else { Color.white } }
                                .aspectRatio(z.width / max(1, z.height), contentMode: .fit).opacity(hidden ? 0.45 : 1).clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Theme.accent : Color.white.opacity(0.18), lineWidth: on ? 3.5 : 1))
                            HStack(spacing: 5) { Text("\(x.offset + 1)").font(.system(size: 13, weight: on ? .bold : .medium)); if hidden { Sym("eye.slash.fill").font(.system(size: 11)) } }.foregroundColor(on ? Theme.accent : .white.opacity(0.75))
                        }
                    }.buttonStyle(.plain).focusable(false)
                }
            }.padding(28)
        }.background(back.opacity(0.97)).padding(.top, 66)
    }
}

/// Полоска, за которую меняют высоту заметок. Двойной щелчок возвращает обычную
private struct NotesGrip: View {
    @Binding var height: Double
    let now: Double, most: Double
    @State private var start: Double?
    @State private var hot = false
    var body: some View {
        let on = hot || start != nil
        ZStack {
            Color(white: on ? 0.22 : 0.145)
            Capsule().fill(on ? Tint.orange : Color.white.opacity(0.35)).frame(width: 54, height: 4)
        }
        .frame(height: 14).contentShape(Rectangle())
        .onHover { h in
            hot = h
            if h { NSCursor.resizeUpDown.set() } else if start == nil { NSCursor.arrow.set() }
        }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                let from = start ?? now
                if start == nil { start = now }
                NSCursor.resizeUpDown.set()
                height = min(max(from - Double(v.translation.height), 70), most)
            }
            .onEnded { _ in start = nil; if !hot { NSCursor.arrow.set() } })
        .onTapGesture(count: 2) { height = 230 }
        .help(T("Потяните, чтобы изменить высоту заметок"))
    }
}

/// Список мониторов и чем каждый занят
private struct ScreenRows: View {
    @ObservedObject var s: Show
    var body: some View {
        let all = NSScreen.screens
        VStack(spacing: 8) {
            ForEach(0..<all.count, id: \.self) { i in
                HStack(spacing: 7) {
                    Text(all[i].localizedName + (i == 0 ? " · " + T("главный") : "")).font(.system(size: 12.5)).frame(width: 220, alignment: .leading).lineLimit(1)
                    ForEach(all.count > 1 ? ShowRole.allCases : [ShowRole.presenter, .show], id: \.self) { r in
                        let on = s.roles[all[i].number] == r, id = all[i].number
                        // Окна при смене пересоздаются, поэтому сначала пусть закончится сам щелчок
                        Button { DispatchQueue.main.async { s.assign(id, r) } } label: {
                            HStack(spacing: 5) { Sym(r.icon); Text(T(r.name)) }.font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundColor(on ? .white : .white.opacity(0.75))
                                .padding(.horizontal, 11).frame(height: 28).background(Capsule().fill(on ? r.tint.opacity(0.85) : Color.white.opacity(0.09)))
                        }.buttonStyle(.plain).focusable(false)
                    }
                }
            }
        }
    }
}

/// То же самое на экране показа: появляется, когда мышь уводят в правый верхний угол
struct CornerPanel: View {
    @ObservedObject var s: Show
    var body: some View {
        let many = NSScreen.screens.count > 1
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Sym("display.2").font(.system(size: 16)).foregroundColor(Tint.blue)
                Text(T("Экраны")).font(.system(size: 15, weight: .bold))
                Spacer(minLength: 30)
                StageButton(icon: "arrow.left.arrow.right", title: many ? "Поменять экраны" : "Экран докладчика", key: "X", tint: Tint.orange) { DispatchQueue.main.async { s.swap() } }
                StageButton(icon: "xmark.circle.fill", title: "Завершить показ", key: "Esc", tint: Tint.red) { DispatchQueue.main.async { s.finish() } }
            }
            ScreenRows(s: s)
        }
        .foregroundColor(.white).padding(16).fixedSize()
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.15)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.18)))
        .environment(\.colorScheme, .dark)
    }
}

/// Какой монитор чем занят. Меняется сразу, показ при этом не прерывается
private struct ScreensPanel: View {
    @ObservedObject var s: Show
    var body: some View {
        let all = NSScreen.screens
        let box = all.reduce(CGRect.null) { $0.union($1.frame) }
        let k = min(560 / max(1, box.width), 250 / max(1, box.height))
        ZStack {
            Color.black.opacity(0.55).onTapGesture { s.screens = false }
            VStack(spacing: 16) {
                Text(T("Экраны")).font(.system(size: 19, weight: .bold))
                Text(T("Выберите, что показывать на каждом. Меняется сразу, показ не прерывается.")).font(.system(size: 12.5)).foregroundColor(.white.opacity(0.65))
                // Мониторы нарисованы так, как они стоят в настройках macOS
                ZStack(alignment: .topLeading) {
                    ForEach(0..<all.count, id: \.self) { i in
                        let f = all[i].frame, r = s.roles[all[i].number] ?? .off
                        VStack(spacing: 5) {
                            Sym(r.icon).font(.system(size: 24)).foregroundColor(r.tint)
                            Text(T(r.name)).font(.system(size: 13, weight: .semibold))
                            Text(all[i].localizedName).font(.system(size: 10.5)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        }
                        .frame(width: max(40, f.width * k - 6), height: max(40, f.height * k - 6))
                        .background(RoundedRectangle(cornerRadius: 8).fill(r.tint.opacity(0.22))).overlay(RoundedRectangle(cornerRadius: 8).stroke(r.tint, lineWidth: 2))
                        .offset(x: (f.minX - box.minX) * k + 3, y: (box.maxY - f.maxY) * k + 3)
                    }
                }.frame(width: box.width * k, height: box.height * k, alignment: .topLeading)
                ScreenRows(s: s)
                HStack(spacing: 10) {
                    StageButton(icon: "arrow.left.arrow.right", title: all.count > 1 ? "Поменять экраны" : "Вид зрителей", key: "X", tint: Tint.orange) { s.swap() }
                    StageButton(icon: "checkmark.circle.fill", title: "Готово", tint: Tint.green) { s.screens = false }
                }
            }.foregroundColor(.white).padding(26).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.17))).shadow(radius: 30)
        }
    }
}
