// Вкладка «Рецензирование» и область примечаний.
import AppKit
import SwiftUI
import Combine

/// Что открыто справа от слайда
enum SidePane: String { case anims, remarks, check, ideas }

struct PaneHead<V: View>: View {
    let icon: String, title: String, tint: Color, close: () -> Void
    @ViewBuilder let more: () -> V
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Sym(icon).foregroundColor(tint)
                Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer()
                more()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary) }.buttonStyle(.plain).help(T("Закрыть"))
            }.padding(.horizontal, 12).frame(height: 38)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }
}

/// Кружок с инициалами: у каждого человека свой цвет
struct Face: View {
    let name: String, mark: String
    var size: CGFloat = 26
    static let tints: [NSColor] = [Tint.blueNS, Tint.greenNS, Tint.violetNS, Tint.pinkNS, Tint.tealNS, Tint.orangeNS]
    static func tint(_ n: String) -> NSColor { tints[Int(n.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % UInt32(tints.count))] }
    var body: some View {
        Text(mark).font(.system(size: size * 0.40, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6).frame(width: size, height: size).background(Circle().fill(Color(nsColor: Face.tint(name))))
    }
}

struct RemarkPane: View {
    @ObservedObject var e: Editor
    @State private var new = ""
    @State private var reply = ""
    @State private var edited: String?
    @State private var text = ""
    @FocusState private var focus: String?
    init(e: Editor) { self.e = e }

    private static let when: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.unitsStyle = .short; return f }()
    private func time(_ d: Date?) -> String {
        guard let d = d else { return "" }
        RemarkPane.when.locale = Locale(identifier: Loc.english ? "en" : "ru")
        if Date().timeIntervalSince(d) < 86400 * 6 { return RemarkPane.when.localizedString(for: min(d, Date()), relativeTo: Date()) }
        let f = DateFormatter(); f.locale = RemarkPane.when.locale; f.dateStyle = .medium; f.timeStyle = .none
        return f.string(from: d)
    }

    var body: some View {
        let all = e.remarks, list = all.filter { !$0.done || e.showDone }, solved = all.filter { $0.done }.count
        VStack(spacing: 0) {
            PaneHead(icon: "text.bubble.fill", title: T("Примечания"), tint: Tint.blue, close: { e.side = nil }) {
                Button { e.nextRemark(-1) } label: { Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold)).foregroundColor(Tint.steel) }.buttonStyle(.plain).help(Keys.help(T("Предыдущее примечание")))
                Button { e.nextRemark(1) } label: { Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundColor(Tint.steel) }.buttonStyle(.plain).help(Keys.help(T("Следующее примечание")))
            }
            ScrollViewReader { s in
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        if list.isEmpty {
                            VStack(spacing: 9) {
                                Sym("text.bubble").font(.system(size: 30)).foregroundColor(Tint.blue.opacity(0.7))
                                Text(T(solved > 0 ? "Все примечания этого слайда решены" : "На этом слайде примечаний нет")).font(.system(size: 12)).foregroundColor(.secondary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 26)
                        }
                        ForEach(list) { r in thread(r).id(r.id) }
                        if solved > 0 { Toggle(isOn: $e.showDone) { Text(Tf("Показывать решённые: %@", String(solved))).font(.system(size: 11)) }.toggleStyle(.checkbox).padding(.leading, 4) }
                        others
                    }.padding(9)
                }.onChange(of: e.remark) { v in if let v = v { withAnimation { s.scrollTo(v, anchor: .center) } } }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(alignment: .bottom, spacing: 8) {
                Face(name: Remarks.me, mark: Remarks.initials(Remarks.me))
                Entry(text: $new, hint: T(e.selection.isEmpty ? "Примечание к слайду" : "Примечание к выбранному объекту"), focus: $focus, tag: "new")
                send(new) { e.addRemark(new); new = "" }
            }.padding(9).background(Theme.bar)
        }
        .background(Theme.side)
        .onAppear { if e.writeRemark { e.writeRemark = false; DispatchQueue.main.async { focus = "new" } } }
        .onChange(of: e.writeRemark) { v in if v { e.writeRemark = false; focus = "new" } }
        .onChange(of: e.index) { _ in reply = ""; edited = nil }
    }
    private func send(_ s: String, _ f: @escaping () -> Void) -> some View {
        let on = !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button(action: f) { Sym("arrow.up.circle.fill").font(.system(size: 23)).foregroundColor(on ? Tint.blue : Color.gray.opacity(0.4)) }
            .buttonStyle(.plain).disabled(!on).keyboardShortcut(.return, modifiers: .command).help(T("Отправить") + "  ⌘↩")
    }

    private func thread(_ r: Remark) -> some View {
        let on = e.remark == r.id
        return VStack(alignment: .leading, spacing: 8) {
            note(r, r.id, top: true)
            ForEach(r.replies) { q in note(q, r.id, top: false).padding(.leading, 14) }
            if on, !r.done {
                HStack(alignment: .bottom, spacing: 6) {
                    Entry(text: $reply, hint: T("Ответить…"), focus: $focus, tag: "reply")
                    if focus == "reply" || !reply.isEmpty { send(reply) { e.addRemark(reply, to: r.id); reply = "" } }
                }.padding(.leading, 14)
            }
        }
        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(on ? Tint.blue : Theme.line, lineWidth: on ? 1.6 : 0.75))
        .opacity(r.done ? 0.62 : 1)
        .contentShape(Rectangle())
        .onTapGesture { if e.remark != r.id { reply = ""; e.remark = r.id } }
    }
    private func note(_ r: Remark, _ parent: String, top: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Face(name: r.author, mark: r.initials, size: top ? 26 : 21)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(r.author).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    Text(time(r.date)).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if top {
                        Button { e.resolveRemark(r.id, !r.done) } label: { Sym(r.done ? "checkmark.circle.fill" : "checkmark.circle").font(.system(size: 14)).foregroundColor(Tint.green) }.buttonStyle(.plain).help(T(r.done ? "Открыть снова" : "Решено"))
                    }
                    Menu {
                        Button(T("Изменить")) { edited = r.id; text = r.text; e.remark = parent; DispatchQueue.main.async { focus = "edit" } }
                        Button(T("Скопировать текст")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r.text, forType: .string) }
                        Divider()
                        Button(T(top ? "Удалить вместе с ответами" : "Удалить")) { e.removeRemark(r.id) }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)) }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20)
                }
                if edited == r.id {
                    HStack(alignment: .bottom, spacing: 6) { Entry(text: $text, hint: "", focus: $focus, tag: "edit"); send(text) { e.changeRemark(r.id, text); edited = nil } }
                } else { Text(r.text).strikethrough(r.done && top, color: .secondary).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
    /// Где ещё есть примечания
    @ViewBuilder private var others: some View {
        let l = e.slides.enumerated().compactMap { s -> (n: Int, c: Int)? in
            guard s.offset != e.index, Remarks.any(e.deck, s.element) else { return nil }
            let c = Remarks.list(e.deck, s.element).filter { !$0.done }.count
            if c == 0 { return nil }
            return (n: s.offset, c: c)
        }
        if !l.isEmpty {
            Text(T("На других слайдах")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).padding(.top, 6)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(l, id: \.n) { x in
                    Button { e.go(x.n); e.remark = Remarks.list(e.deck, e.slides[x.n]).first { !$0.done }?.id } label: {
                        HStack(spacing: 5) { Text(String(x.n + 1)).font(.system(size: 11.5, weight: .semibold)); Sym("text.bubble.fill").font(.system(size: 10)).foregroundColor(Tint.blue); Text(String(x.c)).font(.system(size: 10.5)).foregroundColor(.secondary) }
                            .padding(.horizontal, 8).frame(height: 24).background(Capsule().fill(Theme.card)).overlay(Capsule().stroke(Theme.line, lineWidth: 0.75))
                    }.buttonStyle(.plain).help(Tf("Слайд %@", String(x.n + 1)))
                }
            }
        }
    }
}

/// Поле, растущее вместе с текстом
private struct Entry: View {
    @Binding var text: String
    let hint: String
    let focus: FocusState<String?>.Binding, tag: String
    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(text.isEmpty ? " " : text + " ").font(.system(size: 12)).padding(.horizontal, 5).padding(.vertical, 6).opacity(0).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text).font(.system(size: 12)).focused(focus, equals: tag).padding(.vertical, 6)
            if text.isEmpty { Text(hint).font(.system(size: 12)).foregroundColor(.secondary).padding(.horizontal, 5).padding(.vertical, 6).allowsHitTesting(false) }
        }
        .frame(minHeight: 28, maxHeight: 130).fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.line, lineWidth: 0.75))
    }
}

// MARK: - Лента

struct ReviewTab: View {
    @ObservedObject var e: Editor
    @State private var name = Remarks.me
    @State private var who = false
    init(e: Editor) { self.e = e }
    var body: some View {
        let here = e.remarks, now = here.first { $0.id == e.remark }, any = e.slides.contains { Remarks.any(e.deck, $0) }
        Group2(title: T("Проверка")) {
            Big(icon: "textformat.abc.dottedunderline", title: T("Орфография"), tint: Tint.blue) { SpellPanel.open(e) }
            Big(icon: "checkmark.shield.fill", title: T("Проверить презентацию"), tint: Tint.green, on: e.side == .check) { e.side = e.side == .check ? nil : .check }
        }
        Group2(title: T("Примечания")) {
            Big(icon: "plus.bubble.fill", title: T("Создать примечание"), tint: Tint.blue) { e.startRemark() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "chevron.up", help: T("Предыдущее примечание"), text: T("Предыдущее"), tint: Tint.steel) { e.nextRemark(-1) }
                Small(icon: "chevron.down", help: T("Следующее примечание"), text: T("Следующее"), tint: Tint.steel) { e.nextRemark(1) }
            }.disabled(!any)
            Big(icon: now?.done == true ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill", title: T(now?.done == true ? "Открыть снова" : "Решено"), tint: Tint.green) { if let n = now { e.resolveRemark(n.id, !n.done) } }.disabled(now == nil)
            Drop(icon: "trash", text: T("Удалить"), help: T("Удалить примечания"), tint: Tint.red) {
                if let n = now { DropRow(title: T("Выбранное"), tint: Tint.red, action: { e.removeRemark(n.id) }) { Sym("text.bubble").frame(width: 24) } }
                DropRow(title: T("Все решённые"), tint: Tint.red, action: { e.removeRemarks(.done) }) { Sym("checkmark.circle").frame(width: 24) }
                DropRow(title: T("Все на этом слайде"), tint: Tint.red, action: { e.removeRemarks(.slide) }) { Sym("rectangle").frame(width: 24) }
                DropRow(title: T("Все в презентации"), tint: Tint.red, action: { e.removeRemarks(.all) }) { Sym("rectangle.stack").frame(width: 24) }
            }.disabled(!any)
        }
        Group2(title: T("Версии")) {
            Big(icon: "arrow.left.arrow.right.square.fill", title: T("Сравнить с файлом"), tint: Tint.violet) { e.compare() }
        }
        Group2(title: T("Показать")) {
            Big(icon: "text.bubble.fill", title: T("Область примечаний"), tint: Tint.blue, on: e.side == .remarks) { e.side = e.side == .remarks ? nil : .remarks }
            Toggle(isOn: $e.showDone) { Text(T("Решённые\nпримечания")).font(.system(size: 11)).fixedSize() }.toggleStyle(.checkbox).padding(.horizontal, 4)
        }
        Group2(title: T("Автор")) {
            Big(icon: "person.crop.circle.fill", title: Remarks.me, tint: Tint.violet) { name = Remarks.me; who = true }.popover(isPresented: $who, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(T("Чьим именем подписывать примечания")).font(.system(size: 12, weight: .semibold))
                    TextField(NSFullUserName(), text: $name, onCommit: { Remarks.me = name; who = false; e.objectWillChange.send() }).textFieldStyle(.roundedBorder).frame(width: 230)
                    Text(T("Уже написанные примечания останутся с прежним именем")).font(.system(size: 11)).foregroundColor(.secondary)
                }.padding(14)
            }
        }
    }
}

extension Editor {
    func startRemark() { commit(); side = .remarks; writeRemark = true }
}
