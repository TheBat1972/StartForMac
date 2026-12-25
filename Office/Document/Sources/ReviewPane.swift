// Вкладка «Рецензирование» и область справа: примечания и исправления в том порядке, в каком они стоят в тексте.
import AppKit
import SwiftUI

private struct Badge: View {
    let name: String, mark: String
    var body: some View { Text(mark).font(.system(size: 9.5, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6).frame(width: 24, height: 24).background(Circle().fill(Color(nsColor: Review.tint(name)))) }
}
private func when(_ d: Date?) -> String {
    guard let d = d else { return "" }
    let f = DateFormatter()
    f.locale = Locale(identifier: Loc.english ? "en_US" : "ru_RU")
    f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : (Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "d MMM, HH:mm" : "d MMM yyyy")
    return f.string(from: d)
}

struct ReviewTab: View {
    @ObservedObject var e: Editor
    @State private var naming = false
    @State private var name = DocInfo.owner
    init(e: Editor) { self.e = e }
    private func mode(_ m: ReviewMode, _ icon: String, _ t: String) -> some View { Small(icon: icon, help: T(t), on: e.reviewMode == m, text: T(t), tint: Tint.violet) { e.setMode(m) } }
    var body: some View {
        Group2(title: T("Примечания")) {
            Big(icon: "plus.bubble.fill", title: T("Новое примечание"), tint: Tint.orange) { e.startRemark() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "chevron.up", help: T("Предыдущее примечание"), text: T("Предыдущее"), tint: Tint.orange) { e.stepRemark(-1) }
                Small(icon: "chevron.down", help: T("Следующее примечание"), text: T("Следующее"), tint: Tint.orange) { e.stepRemark(1) }
                Small(icon: "trash", help: T("Удалить все примечания"), text: T("Удалить все"), tint: Tint.red) { e.removeAllRemarks() }
            }.disabled(e.remarks.isEmpty)
        }
        Group2(title: T("Исправления")) {
            Big(icon: "pencil.and.outline", title: T("Записывать исправления"), tint: Tint.red, on: e.tracking) { e.setTracking(!e.tracking) }
            VStack(alignment: .leading, spacing: 0) {
                mode(.all, "text.badge.checkmark", "Все исправления")
                mode(.new, "doc.text.fill", "Как станет")
                mode(.old, "clock.arrow.circlepath", "Как было")
            }
        }
        Group2(title: T("Решение")) {
            Big(icon: "checkmark.circle.fill", title: T("Принять"), tint: Tint.green) { e.decide(true) }.disabled(e.changes.isEmpty)
            Big(icon: "xmark.circle.fill", title: T("Отклонить"), tint: Tint.red) { e.decide(false) }.disabled(e.changes.isEmpty)
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "checkmark.circle", help: T("Принять все исправления"), text: T("Принять все"), tint: Tint.green) { e.resolveAll(accept: true) }
                Small(icon: "xmark.circle", help: T("Отклонить все исправления"), text: T("Отклонить все"), tint: Tint.red) { e.resolveAll(accept: false) }
            }.disabled(e.changes.isEmpty)
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "chevron.up", help: T("Предыдущее исправление"), text: T("Предыдущее"), tint: Tint.steel) { e.stepEdit(-1) }
                Small(icon: "chevron.down", help: T("Следующее исправление"), text: T("Следующее"), tint: Tint.steel) { e.stepEdit(1) }
            }.disabled(e.changes.isEmpty)
        }
        Group2(title: T("Две версии")) { Big(icon: "arrow.left.arrow.right.square.fill", title: T("Сравнить…"), tint: Tint.blue) { e.compare() } }
        Group2(title: T("Показать")) { Big(icon: "sidebar.right", title: T("Список"), tint: Tint.steel, on: e.side) { e.side.toggle(); e.reviewSoon() } }
        Group2(title: T("Автор")) {
            Button { name = DocInfo.owner; naming = true } label: {
                HStack(spacing: 7) { Badge(name: Review.me, mark: Review.initials(Review.me)); Text(Review.me).font(.system(size: 11.5)).lineLimit(1).frame(maxWidth: 120, alignment: .leading).fixedSize() }.padding(.horizontal, 6).frame(height: 40)
            }.buttonStyle(RibbonButton(tint: Tint.violet)).help(T("Имя, которым подписываются ваши правки")).popover(isPresented: $naming, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(T("Имя, которым подписываются ваши правки")).font(.system(size: 11.5)).foregroundColor(.secondary)
                    HStack { TextField(T("Имя"), text: $name).textFieldStyle(.roundedBorder).frame(width: 210).onSubmit(save); Button(T("Готово"), action: save) }
                }.padding(14)
            }
        }
    }
    private func save() { Habit.set("doc.author", name.trimmingCharacters(in: .whitespacesAndNewlines) as String?); naming = false; e.reviewNow(); e.restyled() }
}

struct ReviewPane: View {
    @ObservedObject var e: Editor
    @State private var show = Habit.text("review.show") ?? "all"
    @State private var draft = ""
    @FocusState private var typing: Bool
    init(e: Editor) { self.e = e }
    private enum Row: Identifiable {
        case remark(Remark), edit(Edit)
        var id: String { switch self { case .remark(let r): return "r" + r.id; case .edit(let x): return x.id } }
        var at: Int { switch self { case .remark(let r): return r.range.location; case .edit(let x): return x.range.location } }
    }
    private var rows: [Row] {
        let a: [Row] = show == "edits" ? [] : e.remarks.map { Row.remark($0) }, b: [Row] = show == "remarks" ? [] : e.changes.map { Row.edit($0) }
        return (a + b).sorted { $0.at < $1.at }
    }
    private func add() { let t = draft; draft = ""; e.drafting = false; e.addRemark(t) }
    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) { Badge(name: Review.me, mark: Review.initials(Review.me)); Text(Review.me).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
            TextEditor(text: $draft).font(.system(size: 12.5)).frame(height: 74).padding(4).background(RoundedRectangle(cornerRadius: 6).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Tint.orange, lineWidth: 1)).focused($typing)
            HStack { Spacer(); Button(T("Отмена")) { draft = ""; e.drafting = false; e.focusText() }.keyboardShortcut(.cancelAction); Button(T("Добавить"), action: add).keyboardShortcut(.return, modifiers: .command).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }.controlSize(.small)
        }.padding(10).background(RoundedRectangle(cornerRadius: 9).fill(Tint.orange.opacity(0.10))).padding(10)
            .onAppear { DispatchQueue.main.async { typing = true } }
    }
    var body: some View {
        let l = rows
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Sym("text.bubble.fill").foregroundColor(Tint.orange)
                Text(T("Рецензирование")).font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button { e.startRemark() } label: { Sym("plus.bubble").foregroundColor(Tint.orange) }.buttonStyle(.plain).help(T("Новое примечание"))
                Button { e.side = false; e.drafting = false } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary) }.buttonStyle(.plain).help(T("Закрыть"))
            }.padding(.horizontal, 12).frame(height: 36)
            Picker("", selection: $show) {
                Text(T("Всё")).tag("all")
                Text(T("Примечания") + (e.remarks.isEmpty ? "" : " \(e.remarks.count)")).tag("remarks")
                Text(T("Правки") + (e.changes.isEmpty ? "" : " \(e.changes.count)")).tag("edits")
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.bottom, 8).onChange(of: show) { Habit.set("review.show", $0 as String?) }
            Rectangle().fill(Theme.line).frame(height: 1)
            if e.drafting { composer }
            if l.isEmpty, !e.drafting {
                Spacer()
                VStack(spacing: 8) {
                    Sym("text.bubble").font(.system(size: 30)).foregroundColor(.secondary)
                    Text(T("Здесь появятся примечания и исправления")).font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center)
                }.padding(24)
                Spacer()
            } else {
                ScrollViewReader { sc in
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(l) { r in
                                switch r {
                                case .remark(let x): RemarkCard(e: e, r: x, on: e.focus == x.id).id(r.id)
                                case .edit(let x): EditCard(e: e, x: x).id(r.id)
                                }
                            }
                        }.padding(10)
                    }.onChange(of: e.focus) { f in if let k = f { withAnimation { sc.scrollTo("r" + k) } } }
                }
            }
        }.frame(width: 292).background(Theme.side)
    }
}

private struct EditCard: View {
    @ObservedObject var e: Editor
    let x: Edit
    init(e: Editor, x: Edit) { self.e = e; self.x = x }
    var body: some View {
        let c = x.kind == .add ? Tint.green : (x.kind == .cut ? Tint.red : Tint.violet)
        HStack(alignment: .top, spacing: 9) {
            Badge(name: x.author, mark: Review.initials(x.author))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(T(x.kind == .add ? "Вписано" : (x.kind == .cut ? "Убрано" : "Оформление"))).font(.system(size: 11, weight: .semibold)).foregroundColor(c)
                    Text(when(x.date)).font(.system(size: 10.5)).foregroundColor(.secondary)
                    Spacer()
                    Button { e.resolve(x, accept: true) } label: { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(Tint.green).frame(width: 22, height: 20) }.buttonStyle(RibbonButton(tint: Tint.green)).help(T("Принять"))
                    Button { e.resolve(x, accept: false) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(Tint.red).frame(width: 22, height: 20) }.buttonStyle(RibbonButton(tint: Tint.red)).help(T("Отклонить"))
                }
                Text(String(x.text.prefix(220))).font(.system(size: 12)).strikethrough(x.kind == .cut).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                Text(x.author).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
            }
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line)).contentShape(Rectangle()).onTapGesture { e.jump(x.range) }
    }
}

private struct RemarkCard: View {
    @ObservedObject var e: Editor
    let r: Remark, on: Bool
    @State private var reply = ""
    @State private var editing: String?
    @State private var text = ""
    init(e: Editor, r: Remark, on: Bool) { self.e = e; self.r = r; self.on = on }
    private func send() { let t = reply; reply = ""; e.addRemark(t, to: r) }
    private func one(_ x: Remark) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Badge(name: x.author, mark: x.initials)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(x.author).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    Text(when(x.date)).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize()
                    Spacer(minLength: 0)
                }
                if editing == x.id {
                    TextEditor(text: $text).font(.system(size: 12.5)).frame(height: 66).padding(3).background(RoundedRectangle(cornerRadius: 5).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Tint.orange))
                    HStack { Spacer(); Button(T("Отмена")) { editing = nil }; Button(T("Готово")) { editing = nil; e.editRemark(x.id, text) } }.controlSize(.small)
                } else { Text(x.text).font(.system(size: 12.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
    private var tools: some View {
        HStack(spacing: 2) {
            Button { e.finishRemark(r.id, !r.done) } label: { Label(T(r.done ? "Открыть снова" : "Решено"), systemImage: r.done ? "arrow.uturn.backward" : "checkmark.circle").font(.system(size: 11)).foregroundColor(Tint.green).padding(.horizontal, 6).frame(height: 22) }.buttonStyle(RibbonButton(tint: Tint.green))
            Button { text = r.text; editing = r.id } label: { Label(T("Изменить"), systemImage: "pencil").font(.system(size: 11)).foregroundColor(Tint.blue).padding(.horizontal, 6).frame(height: 22) }.buttonStyle(RibbonButton(tint: Tint.blue))
            Spacer()
            Button { e.removeRemarks(Set([r.id] + r.replies.map { $0.id })) } label: { Image(systemName: "trash").font(.system(size: 11)).foregroundColor(Tint.red).frame(width: 24, height: 22) }.buttonStyle(RibbonButton(tint: Tint.red)).help(T("Удалить примечание с ответами"))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            one(r)
            ForEach(r.replies) { x in one(x).padding(.leading, 14).contextMenu { Button(T("Изменить")) { text = x.text; editing = x.id }; Button(T("Удалить ответ")) { e.removeRemarks([x.id]) } } }
            if on {
                if !r.done {
                    HStack(spacing: 6) {
                        TextField(T("Ответить…"), text: $reply).textFieldStyle(.roundedBorder).font(.system(size: 12)).onSubmit(send)
                        Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 17)).foregroundColor(reply.isEmpty ? .secondary : Tint.orange) }.buttonStyle(.plain).disabled(reply.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                tools
            }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Tint.orange : Theme.line, lineWidth: on ? 1.5 : 1)).opacity(r.done && !on ? 0.55 : 1)
            .contentShape(Rectangle()).onTapGesture { if e.focus != r.id { e.focus = r.id; e.jump(r.range); e.reviewNow() } }
    }
}
