// Правка колонтитула прямо на листе и окно ссылки.
import AppKit
import SwiftUI

final class HeadEdit {
    let part: String, top: Bool, scene: Story, pane: TextPane, undo = UndoManager()
    private(set) weak var sheet: Sheet?
    private let layout = PageLayout(), first: String
    private let frame = NSView()
    init(_ e: Editor, _ s: Sheet, top: Bool, _ p: String) {
        part = p; self.top = top; sheet = s
        let root = e.book.pack.tree(p) ?? XNode("w:hdr")
        scene = Story(e.book, p, root, room: s.geo.width)
        let box = NSTextContainer(size: NSSize(width: s.geo.width, height: 100000))
        box.lineFragmentPadding = 0
        layout.addTextContainer(box)
        scene.store.addLayoutManager(layout)
        pane = TextPane(frame: NSRect(x: 0, y: 0, width: s.geo.width, height: 30), textContainer: box)
        first = HeadEdit.text(scene)
        frame.wantsLayer = true
        frame.layer?.borderColor = Tint.blueNS.withAlphaComponent(0.6).cgColor; frame.layer?.borderWidth = 1; frame.layer?.cornerRadius = 3
        s.addSubview(frame); s.addSubview(pane)
        pane.setup(e)
        e.watch(scene.store)
        fit()
    }
    private static func text(_ s: Story) -> String { var o = ""; for n in Writer(s.store).write() { n.write(&o) }; return o }
    func fit() {
        guard let s = sheet, let c = pane.textContainer else { return }
        layout.ensureLayout(for: c)
        let h = max(16, layout.usedRect(for: c).height)
        pane.frame = NSRect(x: s.geo.left, y: top ? s.geo.head : s.geo.h - s.geo.foot - Double(h), width: s.geo.width, height: Double(h))
        frame.frame = pane.frame.insetBy(dx: -5, dy: -4)
    }
    /// Новое содержимое части или nil, если ничего не изменилось
    func result() -> XNode? {
        guard HeadEdit.text(scene) != first, let r = scene.book.pack.tree(part) else { return nil }
        return XNode(r.name, r.attrs, Writer(scene.store).write())
    }
    func close() { pane.removeFromSuperview(); frame.removeFromSuperview(); sheet?.needsDisplay = true }
}

final class LinkModel: ObservableObject { @Published var address = ""; @Published var text = ""; var had = false }
enum LinkAct { case set, remove, cancel }
struct LinkView: View {
    @ObservedObject var m: LinkModel
    let done: (LinkAct) -> Void
    @FocusState private var typing: Bool
    init(m: LinkModel, done: @escaping (LinkAct) -> Void) { self.m = m; self.done = done }
    private func field(_ t: String, _ v: Binding<String>, _ hint: String) -> some View {
        HStack { Text(T(t)).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 60, alignment: .leading); TextField(hint, text: v).textFieldStyle(.roundedBorder) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) { Sym("link").font(.system(size: 17)).foregroundColor(Tint.blue); Text(T("Ссылка")).font(.system(size: 15, weight: .bold)) }
            field("Адрес", $m.address, "https://").focused($typing)
            field("Текст", $m.text, "")
            Spacer(minLength: 0)
            HStack {
                if m.had { Button(T("Удалить ссылку")) { done(.remove) } }
                Spacer()
                Button(T("Отмена")) { done(.cancel) }.keyboardShortcut(.cancelAction)
                Button(T("Готово")) { done(.set) }.keyboardShortcut(.defaultAction).disabled(m.address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }.padding(18).frame(width: 440, height: 190).onAppear { typing = true }
    }
}
