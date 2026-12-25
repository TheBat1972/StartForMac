// Область примечаний справа от листа.
import AppKit
import SwiftUI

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
                                Text(T(solved > 0 ? "Все примечания этого листа решены" : "На этом листе примечаний нет")).font(.system(size: 12)).foregroundColor(.secondary)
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
                Entry(text: $new, hint: Tf("Примечание к ячейке %@", e.active.text), focus: $focus, tag: "new")
                send(new) { e.addRemark(new); new = "" }
            }.padding(9).background(Theme.bar)
        }
        .background(Theme.side)
        .onAppear { if e.writeRemark { e.writeRemark = false; DispatchQueue.main.async { focus = "new" } } }
        .onChange(of: e.writeRemark) { v in if v { e.writeRemark = false; focus = "new" } }
        .onChange(of: e.at) { _ in reply = ""; edited = nil }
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
            if on || r.done {
                Button { e.resolveRemark(r.id, !r.done) } label: {
                    HStack(spacing: 5) { Sym(r.done ? "arrow.uturn.backward" : "checkmark").font(.system(size: 10.5, weight: .bold)); Text(T(r.done ? "Открыть снова" : "Решено")).font(.system(size: 11.5, weight: .medium)) }
                        .foregroundColor(Tint.green).padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(Tint.green.opacity(0.14))).contentShape(Capsule())
                }.buttonStyle(.plain).padding(.leading, 14)
            }
        }
        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(on ? Tint.blue : Theme.line, lineWidth: on ? 1.6 : 0.75))
        .opacity(r.done ? 0.62 : 1)
        .contentShape(Rectangle())
        .onTapGesture { if e.remark != r.id { reply = ""; e.goRemark(r) } }
    }
    private func note(_ r: Remark, _ parent: String, top: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Face(name: r.author, mark: r.initials, size: top ? 26 : 21)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(top ? r.at.text + " · " + r.author : r.author).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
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
        let l = e.book.sheets.indices.filter { $0 != e.at && !e.book.sheets[$0].hidden && e.book.sheets[$0].d.remarks.contains { !$0.done } }
        if !l.isEmpty {
            Text(T("На других листах")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).padding(.top, 6)
            ForEach(l, id: \.self) { i in
                Button { e.open(i); if let q = e.remarks.first(where: { !$0.done }) { e.goRemark(q) } } label: {
                    HStack(spacing: 5) { Text(e.book.sheets[i].name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1); Spacer(); Sym("text.bubble.fill").font(.system(size: 10)).foregroundColor(Tint.blue); Text(String(e.book.sheets[i].d.remarks.filter { !$0.done }.count)).font(.system(size: 11)) }
                        .padding(.horizontal, 8).frame(height: 24).background(Capsule().fill(Theme.card)).overlay(Capsule().stroke(Theme.line, lineWidth: 0.75))
                }.buttonStyle(.plain)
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

