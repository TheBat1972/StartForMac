// Проверка презентации перед показом или отправкой: пустые места, мелкий и не поместившийся текст, чужие шрифты, рисунки без описания.
import AppKit
import SwiftUI
import Combine

struct Issue: Identifiable {
    enum Kind: String, CaseIterable {
        case empty, overflow, small, outside, font, title, alt, hidden, open
        var title: String {
            switch self {
            case .empty: return "Пустые заполнители"
            case .overflow: return "Текст не помещается"
            case .small: return "Мелкий текст"
            case .outside: return "Объекты за краем слайда"
            case .font: return "Шрифта нет на этом Mac"
            case .title: return "Слайды без заголовка"
            case .alt: return "Рисунки без описания"
            case .hidden: return "Скрытые слайды"
            case .open: return "Открытые примечания"
            }
        }
        var hint: String {
            switch self {
            case .empty: return "В показе их не видно, но в файле они остаются"
            case .overflow: return "Уменьшите текст или увеличьте рамку"
            case .small: return "Мельче 12 пунктов из зала не прочитать"
            case .outside: return "В показе их не видно совсем"
            case .font: return "Вместо него показан похожий, строки могут переноситься иначе"
            case .title: return "По заголовкам слайды находят в списках и ссылках"
            case .alt: return "Описание читают вслух тем, кто не видит экран"
            case .hidden: return "Зрители их не увидят"
            case .open: return "Проверьте, что на них ответили"
            }
        }
        var icon: String {
            switch self {
            case .empty: return "square.dashed"
            case .overflow: return "arrow.down.to.line"
            case .small: return "textformat.size.smaller"
            case .outside: return "arrow.up.right.square"
            case .font: return "textformat"
            case .title: return "text.badge.xmark"
            case .alt: return "text.below.photo"
            case .hidden: return "eye.slash.fill"
            case .open: return "text.bubble.fill"
            }
        }
        /// Красное испортит показ, оранжевое стоит посмотреть, остальное — для порядка
        var tint: Color { [.overflow, .outside].contains(self) ? Tint.red : ([.empty, .small, .font, .open].contains(self) ? Tint.orange : Tint.steel) }
    }
    let kind: Kind, slide: Int, spid: String, text: String
    var id: String { "\(kind.rawValue)#\(slide)#\(spid)#\(text)" }
}

enum Check {
    static func isBlank(_ n: XNode) -> Bool {
        guard n.local == "sp", Ctx.ph(n) != nil, let ps = n.first("txBody")?.all("p") else { return false }
        return ps.allSatisfy { p in !p.elements.contains { !["pPr", "endParaRPr"].contains($0.local) } } && n.first("spPr")?.first("blipFill") == nil
    }
    static func label(_ n: XNode) -> String {
        let t = n.first("txBody")?.all("p").map { $0.innerText.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return t.isEmpty ? n.descend("cNvPr")?["name"] ?? ObjectKind.of(n).title : t
    }

    static func run(_ e: Editor) -> [Issue] {
        var out: [Issue] = []
        let z = e.deck.size, full = CGRect(origin: .zero, size: z)
        for (i, p) in e.slides.enumerated() {
            let r = Renderer(Ctx(e.deck, p), number: i + 1), kids = r.ctx.slide.at("cSld/spTree")?.kids ?? []
            var titled = false
            for k in kids where Ctx.ph(k).map({ ["title", "ctrTitle"].contains($0["type"] ?? "") }) == true { if !isBlank(k) { titled = true } }
            if !titled { out.append(Issue(kind: .title, slide: i, spid: "", text: "")) }
            if e.deck.isHidden(p) { out.append(Issue(kind: .hidden, slide: i, spid: "", text: "")) }
            let open = Remarks.list(e.deck, p).filter { !$0.done }.count
            if open > 0 { out.append(Issue(kind: .open, slide: i, spid: "", text: Tf("Примечаний: %@", String(open)))) }

            var seen = Set<String>(), fonts = Set<String>()
            for it in r.items() where it.part == p {
                guard let top = it.path.first, top < kids.count else { continue }
                let id = Editor.animID(kids[top]), n = it.node
                if n.descend("cNvPr")?.flag("hidden") == true { continue }
                func add(_ k: Issue.Kind, _ s: String) { if seen.insert(k.rawValue + id + s).inserted { out.append(Issue(kind: k, slide: i, spid: id, text: s)) } }
                if isBlank(n) { add(.empty, n.descend("cNvPr")?["name"] ?? ""); continue }
                let box = it.frame.rect.applying(it.frame.transform(flip: false)).applying(it.outer)
                if it.frame.w > 0 || it.frame.h > 0, !box.insetBy(dx: -0.5, dy: -0.5).intersects(full) { add(.outside, label(n)); continue }
                if n.local == "pic" || (n.local == "graphicFrame" && ObjectKind.of(n) != .table), !Cameo.isCameo(n), it.path.count == 1 {
                    let c = n.descend("cNvPr")
                    let plain = c?.descend("decorative")?.flag("val") == true
                    if (c?["descr"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty, !plain { add(.alt, label(n)) }
                }
                guard n.local == "sp", let b = n.first("txBody"), !b.innerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let t = r.textBox(it, b), (l, _) = r.measure(t)
                var least = 1000.0
                l.storage.enumerateAttribute(.font, in: NSRange(location: 0, length: l.storage.length)) { v, g, _ in
                    guard let f = v as? NSFont, !(l.storage.string as NSString).substring(with: g).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    least = min(least, Double(f.pointSize))
                }
                if least < 11.5 { add(.small, String(format: "%g", (least * 10).rounded() / 10) + " " + T("пт") + " · " + label(n)) }
                // Рамка, которая растёт за текстом, не переполняется; остальным даётся небольшой запас
                let grows = b.first("bodyPr")?.first("spAutoFit") != nil
                if !grows, t.vertical == 0, l.height > Double(t.area.height) + max(6, Double(t.area.height) * 0.08) {
                    let bottom = Double(t.area.minY) + l.height
                    if bottom > Double(z.height) || l.height > Double(t.area.height) * 1.25 { add(.overflow, label(n)) }
                }
                b.walk { x in if ["latin", "cs"].contains(x.local), let f = x["typeface"], !f.isEmpty, !f.hasPrefix("+") { fonts.insert(f) } }
            }
            for f in fonts.sorted() where Fonts.missing.contains(f) { out.append(Issue(kind: .font, slide: i, spid: "", text: f)) }
        }
        return out
    }
}

struct CheckPane: View {
    @ObservedObject var e: Editor
    @State private var list: [Issue] = []
    @State private var stamp = -1
    @State private var shut: Set<String> = []
    @State private var words: [String: String] = [:]
    init(e: Editor) { self.e = e }

    private func refresh() { list = Check.run(e); stamp = e.revision }
    private func open(_ f: Issue) {
        if f.slide != e.index { e.go(f.slide) }
        if let o = e.animObject(f.spid) { e.selection = [o] }
        if f.kind == .open { e.side = .remarks }
    }
    private func clear() {
        let bad = Dictionary(grouping: list.filter { $0.kind == .empty }, by: { $0.slide })
        e.edit("Удаление пустых заполнителей") {
            for (s, l) in bad where s < e.slides.count {
                let t = e.deck.edit(e.slides[s]), ids = Set(l.map { $0.spid })
                t.at("cSld/spTree")?.kids.removeAll { ids.contains(Editor.animID($0)) && Check.isBlank($0) }
                Editor.cleanTiming(t, ids)
            }
            e.selection = []
        }
    }
    private func describe(_ f: Issue) {
        guard let s = words[f.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, f.slide < e.slides.count else { return }
        e.edit("Описание рисунка") {
            let t = e.deck.edit(e.slides[f.slide])
            t.at("cSld/spTree")?.kids.first { Editor.animID($0) == f.spid }?.descend("cNvPr")?["descr"] = s
        }
        words[f.id] = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHead(icon: "checkmark.shield.fill", title: T("Проверка презентации"), tint: Tint.green, close: { e.side = nil }) {
                Button { refresh() } label: { Sym("arrow.clockwise").font(.system(size: 12, weight: .semibold)).foregroundColor(Tint.steel) }.buttonStyle(.plain).help(T("Проверить снова"))
            }
            if list.isEmpty {
                VStack(spacing: 10) {
                    Sym("checkmark.seal.fill").font(.system(size: 38)).foregroundColor(Tint.green)
                    Text(T("Замечаний нет")).font(.system(size: 13, weight: .semibold))
                    Text(T("Можно показывать")).font(.system(size: 12)).foregroundColor(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Issue.Kind.allCases, id: \.self) { k in
                            let l = list.filter { $0.kind == k }
                            if !l.isEmpty { group(k, l) }
                        }
                    }.padding(9)
                }
            }
        }
        .background(Theme.side)
        .onAppear { refresh() }
        .onReceive(e.$revision.debounce(for: .seconds(0.7), scheduler: DispatchQueue.main)) { r in if r != stamp { refresh() } }
    }

    private func group(_ k: Issue.Kind, _ l: [Issue]) -> some View {
        let closed = shut.contains(k.rawValue)
        return VStack(alignment: .leading, spacing: 3) {
            Button { if closed { shut.remove(k.rawValue) } else { shut.insert(k.rawValue) } } label: {
                HStack(spacing: 7) {
                    Sym(k.icon).font(.system(size: 13)).foregroundColor(k.tint).frame(width: 20)
                    Text(T(k.title)).font(.system(size: 12, weight: .semibold))
                    Text(String(l.count)).font(.system(size: 10.5, weight: .bold)).foregroundColor(.white).padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(k.tint))
                    Spacer()
                    Image(systemName: closed ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !closed {
                Text(T(k.hint)).font(.system(size: 10.5)).foregroundColor(.secondary).padding(.leading, 27)
                ForEach(l.prefix(60)) { f in row(f) }
                if l.count > 60 { Text(Tf("И ещё %@", String(l.count - 60))).font(.system(size: 11)).foregroundColor(.secondary).padding(.leading, 27) }
                if k == .empty { Button(T("Удалить пустые")) { clear() }.font(.system(size: 11)).padding(.leading, 27).padding(.top, 2) }
            }
        }
        .padding(9).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.line, lineWidth: 0.75))
    }
    private func row(_ f: Issue) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { open(f) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(String(f.slide + 1)).font(.system(size: 10.5, weight: .bold).monospacedDigit()).foregroundColor(f.kind.tint).frame(width: 20, alignment: .trailing)
                    Text(f.text.isEmpty ? Tf("Слайд %@", String(f.slide + 1)) : f.text).font(.system(size: 11.5)).lineLimit(1)
                    Spacer(minLength: 0)
                }.padding(.vertical, 2).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if f.kind == .alt, f.slide == e.index {
                TextField(T("Что на рисунке? Enter — сохранить"), text: Binding(get: { words[f.id] ?? "" }, set: { words[f.id] = $0 }), onCommit: { describe(f) }).textFieldStyle(.roundedBorder).font(.system(size: 11)).padding(.leading, 27)
            }
        }
    }
}
