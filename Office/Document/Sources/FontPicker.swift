// Выбор шрифта: поиск, образец каждого шрифта, недавние и шрифты темы.
import AppKit
import SwiftUI

enum Words {
    static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }
    /// Все слова запроса должны найтись, в любом порядке
    static func fits(_ text: String, _ query: [String]) -> Bool { query.allSatisfy { text.contains($0) } }
    static func list(_ q: String) -> [String] { plain(q).split(separator: " ").map(String.init) }
}

enum FontList {
    struct Face { let family: String, find: String, cyrillic: Bool, sign: Bool }     // sign — значки вместо букв: такое название пишется обычным шрифтом
    private static var made: [Face] = []
    private static var from: [String] = [], seen: [String: Face] = [:], warming = false, again = false

    /// Список обновляется сам, если шрифтов прибавилось (например, открыли презентацию с вложенными)
    static func all() -> [Face] {
        let now = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
        if now != from {
            for f in now where seen[f] == nil { seen[f] = face(f) }
            made = now.compactMap { seen[$0] }.sorted { $0.family.localizedCaseInsensitiveCompare($1.family) == .orderedAscending }
            from = now
        }
        return made
    }
    /// Готовит список заранее и в стороне: разбор сотен шрифтов занимает секунды, и окно в это время не должно замирать
    static func warm() {
        if warming { again = true; return }
        warming = true
        let known = Set(seen.keys)
        DispatchQueue.global(qos: .utility).async {
            var new: [String: Face] = [:]
            for f in (CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? [] where !f.hasPrefix(".") && !known.contains(f) { new[f] = face(f) }
            let done = new
            DispatchQueue.main.async {
                for (k, v) in done where seen[k] == nil { seen[k] = v }
                warming = false
                if again { again = false; warm() }
            }
        }
    }
    /// Только CoreText: им можно пользоваться не из главного потока
    private static func face(_ f: String) -> Face {
        let d = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: f] as CFDictionary), font = CTFontCreateWithFontDescriptor(d, 12, nil)
        let local = (CTFontCopyLocalizedName(font, kCTFontFamilyNameKey, nil) as String?) ?? f
        let set = CTFontCopyCharacterSet(font) as CharacterSet
        let letters = set.contains(UnicodeScalar(0x0416 as UInt16)!)
        let kind = (CTFontGetSymbolicTraits(font).rawValue >> 28) & 15          // 12 — значки
        let sign = kind == 12 || !set.contains("a")
        return Face(family: f, find: Words.plain(f + " " + local), cyrillic: letters, sign: sign)
    }

    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recentFonts") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(6)), forKey: "recentFonts") }
    }
    static func used(_ f: String) { recent = [f] + recent.filter { $0 != f } }

    /// Набрали «фкшфд» вместо «arial», забыв переключить раскладку
    static func latin(_ s: String) -> String {
        let a = Array("йцукенгшщзхъфывапролджэячсмитьбю"), b = Array("qwertyuiop[]asdfghjkl;'zxcvbnm,.")
        let map = Dictionary(uniqueKeysWithValues: zip(a, b))
        return String(s.map { map[$0] ?? $0 })
    }
    static func find(_ query: String, cyrillic: Bool) -> [Face] {
        let list = all().filter { !cyrillic || $0.cyrillic }, q = Words.list(query)
        guard !q.isEmpty else { return list }
        func search(_ w: [String]) -> [Face] {
            let hit = list.filter { Words.fits($0.find, w) }
            // Сначала те, чьё название начинается с набранного
            let head = w.joined(separator: " ")
            return hit.filter { $0.find.hasPrefix(head) } + hit.filter { !$0.find.hasPrefix(head) }
        }
        let r = search(q)
        return r.isEmpty ? search(Words.list(latin(query.lowercased()))) : r
    }
}

/// Строка поиска: курсор сразу в ней, стрелки ходят по списку, Enter выбирает
private struct FontSearch: NSViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void, enter: () -> Void, cancel: () -> Void
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject, NSSearchFieldDelegate {
        var p: FontSearch
        init(_ p: FontSearch) { self.p = p }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { p.text = f.stringValue } }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            switch s {
            case #selector(NSResponder.moveDown(_:)): p.move(1)
            case #selector(NSResponder.moveUp(_:)): p.move(-1)
            case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): p.move(10)
            case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): p.move(-10)
            case #selector(NSResponder.insertNewline(_:)): p.enter()
            case #selector(NSResponder.cancelOperation(_:)): p.cancel()
            default: return false
            }
            return true
        }
    }
    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = T("Найти шрифт")
        f.delegate = context.coordinator
        f.font = .systemFont(ofSize: 13)
        DispatchQueue.main.async { [weak f] in if let f = f { f.window?.makeFirstResponder(f) } }
        return f
    }
    func updateNSView(_ f: NSSearchField, context: Context) { context.coordinator.p = self; if f.stringValue != text { f.stringValue = text } }
}

struct FontPicker: View {
    @ObservedObject var e: Editor
    let current: String
    var picked: ((String) -> Void)? = nil          // выбор нужен не тексту на слайде, а окну
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 4) {
                Text(current.isEmpty ? T("Шрифт") : current).font(.system(size: 11.5)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundColor(Tint.blue)
            }.padding(.horizontal, 7).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06))).overlay(RoundedRectangle(cornerRadius: 5).stroke(open ? Tint.blue : Theme.line, lineWidth: open ? 1.5 : 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(T("Шрифт") + (current.isEmpty ? "" : ": " + current))
            .popover(isPresented: $open, arrowEdge: .bottom) { FontPanel(e: e, current: current, picked: picked) }
    }
}

private struct FontPanel: View {
    @ObservedObject var e: Editor
    let current: String
    let picked: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    init(e: Editor, current: String, picked: ((String) -> Void)?) { self.e = e; self.current = current; self.picked = picked }
    @AppStorage("fontsCyrillic") private var cyrillic = false
    @State private var query = ""
    @State private var at = -1

    private struct Row: Identifiable { let id: String, face: FontList.Face, value: String, note: String }
    private struct Part { let title: String, rows: [Row] }

    private var parts: [Part] {
        let list = FontList.find(query, cyrillic: cyrillic).map { Row(id: "a:" + $0.family, face: $0, value: $0.family, note: $0.cyrillic ? "" : T("только латиница")) }
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return [Part(title: "", rows: list)] }
        let known = Dictionary(FontList.all().map { ($0.family, $0) }, uniquingKeysWith: { a, _ in a })
        func face(_ f: String) -> FontList.Face { known[f] ?? FontList.Face(family: f, find: "", cyrillic: true, sign: false) }
        var r: [Part] = []
        r.append(Part(title: "Шрифты темы", rows: [Row(id: "t:1", face: face(e.book.major), value: "+major", note: T("заголовки")), Row(id: "t:2", face: face(e.book.minor), value: "+minor", note: T("текст"))]))
        let last = FontList.recent.filter { known[$0] != nil }
        if !last.isEmpty { r.append(Part(title: "Недавние", rows: last.map { Row(id: "r:" + $0, face: face($0), value: $0, note: "") })) }
        r.append(Part(title: "Все шрифты", rows: list))
        return r
    }

    private func pick(_ r: Row) {
        if !r.value.hasPrefix("+") { FontList.used(r.value) }
        dismiss()
        if let p = picked { p(r.value) } else { e.font(r.value) }
    }

    var body: some View {
        let list = parts, flat = list.flatMap { $0.rows }, mark = at >= 0 && at < flat.count ? flat[at].id : (query.isEmpty ? "" : flat.first?.id ?? "")
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                VStack(spacing: 8) {
                    FontSearch(text: Binding(get: { query }, set: { query = $0; at = -1 }), move: { d in
                        guard !flat.isEmpty else { return }
                        let from = at < 0 ? (query.isEmpty ? -1 : 0) : at
                        at = min(max(from + d, 0), flat.count - 1)
                        proxy.scrollTo(flat[at].id)
                    }, enter: { if let r = flat.first(where: { $0.id == mark }) { pick(r) } else { NSSound.beep() } }, cancel: { dismiss() }).frame(height: 26)
                    HStack {
                        Toggle(T("Только с русскими буквами"), isOn: Binding(get: { cyrillic }, set: { cyrillic = $0; at = -1 })).font(.system(size: 11.5)).toggleStyle(.checkbox)
                        Spacer()
                        Text(String(list.last?.rows.count ?? 0)).font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
                    }
                }.padding(10)
                Rectangle().fill(Theme.line).frame(height: 1)
                if flat.isEmpty {
                    VStack(spacing: 8) { Sym("textformat").font(.system(size: 24)).foregroundColor(.secondary); Text(T("Ничего не найдено")).foregroundColor(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(0..<list.count, id: \.self) { i in
                                if !list[i].title.isEmpty, !list[i].rows.isEmpty {
                                    Text(T(list[i].title)).font(.system(size: 10.5, weight: .semibold)).foregroundColor(.secondary).padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 3)
                                }
                                ForEach(list[i].rows) { r in line(r, r.id == mark) }
                            }
                        }.padding(.bottom, 8)
                    }
                }
            }
        }.frame(width: 330, height: 440)
    }

    private func line(_ r: Row, _ marked: Bool) -> some View {
        let on = r.face.family == current
        return Button { pick(r) } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundColor(Tint.blue).opacity(on ? 1 : 0).frame(width: 12)
                Text(r.face.family).font(r.face.sign ? .system(size: 14) : .custom(r.face.family, size: 15)).lineLimit(1)
                Spacer(minLength: 6)
                if !r.note.isEmpty { Text(r.note).font(.system(size: 10)).foregroundColor(.secondary) }
            }.padding(.horizontal, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: 5).fill(marked ? Tint.blue.opacity(0.20) : Color.clear).padding(.horizontal, 4))
        }.buttonStyle(RibbonButton(tint: Tint.blue)).id(r.id)
    }
}
