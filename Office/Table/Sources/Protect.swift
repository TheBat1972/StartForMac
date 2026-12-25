// Защита листа и книги: пароль проверяется и записывается так же, как в Excel.
import AppKit
import CryptoKit
import SwiftUI

enum Guard {
    static func hash(_ p: String, _ salt: Data, _ spin: Int) -> Data {
        var d = Data()
        for u in p.utf16 { d.append(UInt8(u & 255)); d.append(UInt8(u >> 8)) }
        var h = Data(SHA512.hash(data: salt + d))
        for i in 0..<spin { let k = UInt32(i); h = Data(SHA512.hash(data: h + Data([UInt8(k & 255), UInt8(k >> 8 & 255), UInt8(k >> 16 & 255), UInt8(k >> 24 & 255)]))) }
        return h
    }
    /// Короткая запись пароля из старых версий
    static func old(_ p: String) -> String {
        var h = 0
        let l = Array(p.unicodeScalars.map { Int($0.value & 255) })
        for c in l.reversed() { h = ((h >> 14) & 1) | ((h << 1) & 0x7FFF); h ^= c }
        h = ((h >> 14) & 1) | ((h << 1) & 0x7FFF)
        h ^= l.count; h ^= 0xCE4B
        return String(format: "%04X", h)
    }
    static func seal(_ n: XNode, _ p: String, book: Bool = false) {
        guard !p.isEmpty else { return }
        var s = Data(count: 16)
        for i in 0..<16 { s[i] = UInt8.random(in: 0...255) }
        let k = book ? "workbook" : ""
        func key(_ a: String) -> String { book ? k + a.prefix(1).uppercased() + a.dropFirst() : a }
        n[key("algorithmName")] = "SHA-512"; n[key("hashValue")] = hash(p, s, 100_000).base64EncodedString(); n[key("saltValue")] = s.base64EncodedString(); n[key("spinCount")] = "100000"
    }
    static func locked(_ n: XNode) -> Bool { n["hashValue"] != nil || n["password"] != nil || n["workbookHashValue"] != nil || n["workbookPassword"] != nil }
    static func opens(_ n: XNode, _ p: String) -> Bool {
        if let h = n["hashValue"] ?? n["workbookHashValue"] {
            guard (n["algorithmName"] ?? n["workbookAlgorithmName"]) == "SHA-512", let s = (n["saltValue"] ?? n["workbookSaltValue"]).flatMap({ Data(base64Encoded: $0) }) else { return false }
            return hash(p, s, n.int("spinCount") ?? n.int("workbookSpinCount") ?? 0).base64EncodedString() == h
        }
        if let w = n["password"] ?? n["workbookPassword"] { return w.uppercased() == old(p) }
        return true
    }
}

extension Editor {
    func shieldOf(_ s: Sheet) -> XNode? { s.d.shell.first("sheetProtection").flatMap { $0.flag("sheet") == true ? $0 : nil } }
    var shield: XNode? { shieldOf(sheet) }
    /// Разрешено ли действие на защищённом листе: formatCells, sort, autoFilter, insertRows…
    func allowed(_ k: String) -> Bool { shield.map { $0.flag(k) == false } ?? true }
    /// Защищённые ячейки не меняются
    func guarded(_ s: Sheet, _ l: [Area]) -> Bool {
        guard shieldOf(s) != nil else { return false }
        for a in l {
            if a.count > 200_000 { return refuse() }
            for r in a.r0...a.r1 { for c in a.c0...a.c1 where book.styles.look(s.d.style(r, c)).locked { return refuse() } }
        }
        return false
    }
    @discardableResult func refuse() -> Bool { note = T("Лист защищён. Снять защиту можно на вкладке «Рецензирование»"); NSSound.beep(); return true }

    func protect(_ pass: String, _ allow: Set<String>) {
        let s = sheet
        edit("Защитить лист") {
            let n = s.d.shell.copy(), p = XNode("sheetProtection")
            Guard.seal(p, pass)
            p["sheet"] = "1"; p["objects"] = "1"; p["scenarios"] = "1"
            for k in ProtectView.keys.map({ $0.id }) where allow.contains(k) { p[k] = "0" }
            n.remove("sheetProtection")
            n.insert(p, before: ["protectedRanges", "scenarios", "autoFilter", "sortState", "dataConsolidate", "customSheetViews", "mergeCells", "phoneticPr", "conditionalFormatting", "dataValidations", "hyperlinks", "printOptions", "pageMargins", "pageSetup", "headerFooter", "rowBreaks", "colBreaks", "customProperties", "cellWatches", "ignoredErrors", "smartTags", "drawing", "legacyDrawing", "legacyDrawingHF", "picture", "oleObjects", "controls", "webPublishItems", "tableParts", "extLst"])
            s.d.shell = n; s.d.touch()
        }
    }
    func unprotect() {
        guard let p = shield else { return }
        let s = sheet
        if Guard.locked(p), !ask(p) { return }
        edit("Снять защиту листа") { let n = s.d.shell.copy(); n.remove("sheetProtection"); s.d.shell = n; s.d.touch() }
    }
    private func ask(_ n: XNode) -> Bool {
        let a = NSAlert(), f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        a.messageText = T("Введите пароль защиты"); a.accessoryView = f
        a.addButton(withTitle: T("Снять защиту")); a.addButton(withTitle: T("Отмена"))
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        if Guard.opens(n, f.stringValue) { return true }
        note = T("Пароль не подошёл"); NSSound.beep()
        return false
    }
    /// Защита книги: листы нельзя добавлять, удалять, переименовывать и переставлять
    var frozenBook: Bool { book.wall?.flag("lockStructure") == true }
    func toggleBookGuard() {
        if let w = book.wall, frozenBook { if Guard.locked(w), !ask(w) { return }; edit("Снять защиту книги") { book.wall = nil }; tick += 1; return }
        let a = NSAlert(), f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        f.placeholderString = T("Пароль, можно оставить пустым")
        a.messageText = T("Защитить книгу?"); a.informativeText = T("Листы нельзя будет добавлять, удалять, переименовывать, скрывать и переставлять. Ячейки останутся открытыми для правки. Забытый пароль восстановить нельзя.")
        a.accessoryView = f
        a.addButton(withTitle: T("Защитить")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        edit("Защитить книгу") { let w = XNode("workbookProtection"); Guard.seal(w, f.stringValue, book: true); w["lockStructure"] = "1"; book.wall = w }
        tick += 1
    }
    func walled() -> Bool { if frozenBook { note = T("Книга защищена. Снять защиту можно на вкладке «Рецензирование»"); NSSound.beep(); return true }; return false }
}

struct ProtectView: View {
    let e: Editor, close: () -> Void
    @State private var one = ""
    @State private var two = ""
    @State private var allow: Set<String> = []
    init(e: Editor, close: @escaping () -> Void) { self.e = e; self.close = close }
    static let keys: [(id: String, title: String)] = [("formatCells", "Менять вид ячеек"), ("formatColumns", "Менять ширину столбцов"), ("formatRows", "Менять высоту строк"), ("insertRows", "Вставлять строки"), ("insertColumns", "Вставлять столбцы"), ("deleteRows", "Удалять строки"), ("deleteColumns", "Удалять столбцы"), ("sort", "Сортировать"), ("autoFilter", "Пользоваться фильтром")]
    static func open(_ e: Editor) { Modal.show(e, 380) { shut in ProtectView(e: e, close: shut) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Sym("lock.fill").foregroundColor(Tint.green); Text(T("Защитить лист")).font(.system(size: 14, weight: .bold)) }
            Text(T("Ячейки нельзя будет менять. Чтобы часть из них осталась открытой, сначала снимите с них галочку «Защищаемая ячейка» в окне «Формат ячеек» (⌘1).")).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField(T("Пароль, можно оставить пустым"), text: $one).textFieldStyle(.roundedBorder)
            if !one.isEmpty { SecureField(T("Пароль ещё раз"), text: $two).textFieldStyle(.roundedBorder); Text(T("Забытый пароль восстановить нельзя.")).font(.system(size: 11)).foregroundColor(Tint.orange) }
            Text(T("Что разрешить")).font(.system(size: 12, weight: .semibold))
            ForEach(ProtectView.keys, id: \.id) { k in Toggle(T(k.title), isOn: Binding(get: { allow.contains(k.id) }, set: { v in if v { allow.insert(k.id) } else { allow.remove(k.id) } })).font(.system(size: 12)) }
            HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Защитить")) { close(); e.protect(one, allow) }.keyboardShortcut(.defaultAction).disabled(!one.isEmpty && one != two) }
        }.padding(16).frame(width: 380)
    }
}
