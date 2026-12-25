// Восстановление после сбоя. Копия несохранённого документа пишется в папку программы, сам файл при этом не меняется.
import AppKit

final class Rescue {
    static let shared = Rescue()
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Document/Recovery", isDirectory: true) }
    private struct Entry { let id: ObjectIdentifier; var file: String, seen: Int, at: Date, cost: Double }
    private var list: [Entry] = [], timer: Timer?

    func start() { timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.look() } }

    private var docs: [WDoc] { NSDocumentController.shared.documents.compactMap { $0 as? WDoc } }
    private func look() {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        for d in docs {
            guard let e = d.editor else { continue }
            let i = list.firstIndex { $0.id == ObjectIdentifier(d) }
            if !d.isDocumentEdited { if i != nil { drop(d) }; continue }
            let last = i.map { list[$0] }
            if last?.seen == e.edits { continue }
            let since = last.map { -$0.at.timeIntervalSinceNow } ?? 60, calm = -e.editedAt.timeIntervalSinceNow
            // Пишется в паузе набора; если печатают без остановки — не реже раза в минуту. Большой документ — реже
            if since >= 60 || (calm >= 3 && since >= max(10, (last?.cost ?? 0) * 60)) { keep(d) }
        }
    }
    func keep(_ d: WDoc) {
        guard let e = d.editor else { return }
        let from = Date()
        guard let data = try? e.snapshot() else { return }
        let i = list.firstIndex { $0.id == ObjectIdentifier(d) }, name = i.map { list[$0].file } ?? "\(getpid())-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(at: Rescue.folder, withIntermediateDirectories: true)
        let u = Rescue.folder.appendingPathComponent(name)
        do {
            try data.write(to: u.appendingPathExtension("docx"), options: .atomic)
            let info: [String: Any] = ["name": d.displayName ?? "", "path": d.fileURL?.path ?? "", "date": Date(), "type": d.fileType ?? WDoc.docx]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: u.appendingPathExtension("plist"), options: .atomic)
        } catch { return }
        let n = Entry(id: ObjectIdentifier(d), file: name, seen: e.edits, at: Date(), cost: -from.timeIntervalSinceNow)
        if let k = i { list[k] = n } else { list.append(n) }
    }
    /// Документ сохранён или закрыт: копия больше не нужна
    func drop(_ d: WDoc) {
        guard let i = list.firstIndex(where: { $0.id == ObjectIdentifier(d) }) else { return }
        Rescue.erase(list[i].file)
        list.remove(at: i)
    }
    func finish() { timer?.invalidate(); for x in list { Rescue.erase(x.file) }; list = [] }
    private static func erase(_ n: String) { for x in ["docx", "plist"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(n).appendingPathExtension(x)) } }

    // MARK: При запуске

    private struct Lost { let file: String, name: String, path: String, type: String, date: Date, data: Data }
    private static func lost() -> [Lost] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "plist" }.compactMap { u -> Lost? in
            let n = u.deletingPathExtension().lastPathComponent
            // Копии другой запущенной «Документ» не трогаются
            if let pid = n.components(separatedBy: "-").first.flatMap({ Int32($0) }), let a = NSRunningApplication(processIdentifier: pid), a.bundleIdentifier == Bundle.main.bundleIdentifier { return nil }
            guard let raw = try? Data(contentsOf: u), let p = (try? PropertyListSerialization.propertyList(from: raw, options: [], format: nil)) as? [String: Any],
                  let d = try? Data(contentsOf: folder.appendingPathComponent(n).appendingPathExtension("docx")), let t = p["date"] as? Date else { return nil }
            return Lost(file: n, name: p["name"] as? String ?? "", path: p["path"] as? String ?? "", type: p["type"] as? String ?? WDoc.docx, date: t, data: d)
        }.sorted { $0.date < $1.date }
    }
    func offer() {
        let l = Rescue.lost()
        guard !l.isEmpty else { return }
        let a = NSAlert()
        a.messageText = T("Восстановить несохранённое?")
        let rows = l.suffix(8).map { x in "• " + x.name + " — " + DateFormatter.localizedString(from: x.date, dateStyle: .short, timeStyle: .short) }.joined(separator: "\n")
        a.informativeText = T("Прошлый раз программа закрылась, не успев сохранить изменения. Есть копии:") + "\n\n" + rows + "\n\n" + T("Сами файлы на диске не менялись. Восстановленное откроется в окне, и сохранить его решаете вы.")
        a.addButton(withTitle: T("Восстановить"))
        a.addButton(withTitle: T("Напомнить в следующий раз"))
        let del = a.addButton(withTitle: T("Удалить копии"))
        del.hasDestructiveAction = true
        switch a.runModal() {
        case .alertFirstButtonReturn: for x in l { open(x) }
        case .alertThirdButtonReturn: for x in l { Rescue.erase(x.file) }
        default: break
        }
    }
    private func open(_ x: Lost) {
        let d = WDoc()
        do { try d.read(from: x.data, ofType: x.type) } catch { NSAlert(error: error).runModal(); return }
        d.fileType = x.type
        let u = URL(fileURLWithPath: x.path), when = x.path.isEmpty ? nil : (try? FileManager.default.attributesOfItem(atPath: x.path))?[.modificationDate] as? Date
        // Файл с тех пор не менялся — документ продолжает его. Иначе открывается отдельно, чтобы ничего не затереть
        if let w = when, w <= x.date { d.fileURL = u; d.fileModificationDate = w }
        NSDocumentController.shared.addDocument(d)
        d.makeWindowControllers(); d.showWindows()
        d.updateChangeCount(.changeDone)
        keep(d)
        if list.contains(where: { $0.id == ObjectIdentifier(d) }) { Rescue.erase(x.file) }
        for p in docs where p !== d && p.pristine { p.close() }
    }
}

extension Editor {
    /// Содержимое файла прямо сейчас: ничего не закрывается и не меняется
    func snapshot() throws -> Data {
        let main = book.pack.main
        guard let root = book.pack.tree(main) else { throw FileError(T("Файл повреждён: ошибка в XML")) }
        var back: [(String, XNode)] = [(main, root)]
        defer { for (p, t) in back { book.pack.put(p, t) } }
        if let h = head, let t = h.result(), let was = book.pack.tree(h.part) { back.append((h.part, was)); book.pack.put(h.part, t) }
        book.pack.put(main, whole(root))
        return try book.pack.serialize()
    }
}
