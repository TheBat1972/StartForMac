// Книга как набор частей со связями между ними.
import AppKit

struct Rel { let id: String, type: String, target: String, external: Bool
    /// Последнее слово типа: image, header, hyperlink…
    var kind: String { type.split(separator: "/").last.map(String.init) ?? "" }
}

final class Pack {
    private(set) var order: [String] = []
    private var blobs: [String: Blob] = [:]
    private var xml: [String: XNode] = [:]            // изменённые части
    private(set) var main = "xl/workbook.xml"
    private var loose = Set<String>()                // рисунки, которые могли остаться без дела
    static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    static let ct = "application/vnd.openxmlformats-officedocument.spreadsheetml."

    init(data: Data) throws {
        let z = try Zip.read(data)
        order = z.order; blobs = z.blobs
        guard let m = rels("").first(where: { $0.kind == "officeDocument" }), let t = tree(m.target), t.local == "workbook" else { throw FileError(T("Это не книга Excel")) }
        main = m.target
        // Книга, которую испортила прежняя версия программы, чинится при первом же сохранении
        if !t.unbound().isEmpty { xml[main] = t }
    }

    func serialize() throws -> Data {
        var parts: [(String, Blob)] = [], names = order
        if let i = names.firstIndex(of: "[Content_Types].xml"), i > 0 { names.remove(at: i); names.insert("[Content_Types].xml", at: 0) }
        let idle = unused()
        var types: XNode?
        if !idle.parts.isEmpty, let t = tree("[Content_Types].xml")?.copy() { t.kids.removeAll { k in k["PartName"].map { idle.parts.contains(String($0.dropFirst())) } ?? false }; types = t }
        for n in names where !idle.parts.contains(n) { if let x = (n == "[Content_Types].xml" ? types : nil) ?? idle.rels[n] ?? xml[n] { parts.append((n, Blob(x.document()))) } else if let b = blobs[n] { parts.append((n, b)) } }
        let d = Zip.write(parts)
        // Проверка до записи на диск: то, что получилось, должно снова читаться
        let check = try Pack(data: d)
        for n in xml.keys where !idle.parts.contains(n) && check.tree(n) == nil { throw FileError(T("Внутренняя ошибка: проверка перед сохранением не прошла, файл на диске не тронут")) }
        return d
    }

    // MARK: Части

    func exists(_ p: String) -> Bool { xml[p] != nil || blobs[p] != nil }
    func blob(_ p: String) -> Blob? { blobs[p] }
    /// Дерево только для чтения. Правка — через put с новой копией, поэтому отмена просто возвращает прежнее дерево
    func tree(_ p: String) -> XNode? { xml[p] ?? blobs[p]?.tree }
    func bytes(_ p: String) -> Data? { xml[p]?.document() ?? (try? blobs[p]?.bytes()) }
    /// Готовые байты вместо прежних
    func put(_ p: String, bytes d: Data, type: String? = nil) {
        if !exists(p) { order.append(p) }
        xml[p] = nil; blobs[p] = Blob(d)
        if let c = type { declare(p, c) }
    }
    func drop(_ p: String) { xml[p] = nil; blobs[p] = nil; order.removeAll { $0 == p } }
    func put(_ p: String, _ t: XNode, type: String? = nil) {
        if !exists(p) { order.append(p) }
        xml[p] = t
        if let c = type { declare(p, c) }
    }
    func edit(_ p: String, _ f: (XNode) -> Void) {
        guard let t = tree(p)?.copy() else { return }
        f(t)
        put(p, t)
    }
    private func declare(_ p: String, _ c: String) {
        edit("[Content_Types].xml") { t in
            if t.kids.contains(where: { $0["PartName"] == "/" + p }) { return }
            t.kids.append(XNode("Override", [(k: "PartName", v: "/" + p), (k: "ContentType", v: c)]))
        }
    }
    func free(_ start: String, _ ext: String) -> String {
        var n = 1
        while exists("\(start)\(n).\(ext)") { n += 1 }
        return "\(start)\(n).\(ext)"
    }
    /// Рисунок заменён: если на него больше никто не ссылается, в сохранённый файл он не попадёт. Для отмены остаётся в памяти
    func loosen(_ p: String) { loose.insert(p) }
    /// Нужна часть или нет, программа знает сама: на сводную, например, лист ссылается без номера
    func keep(_ p: String, _ on: Bool) { if on { loose.remove(p) } else { loose.insert(p) } }
    private func unused() -> (parts: Set<String>, rels: [String: XNode]) {
        guard !loose.isEmpty else { return (parts: [], rels: [:]) }
        // Ненужная диаграмма уводит за собой свою книгу, поэтому проход повторяется, пока есть что убирать
        var r = unused(without: [])
        while true { let next = unused(without: r.parts); if next.parts == r.parts { break }; r = next }
        for p in r.parts where exists(Pack.relsPart(p)) { r.parts.insert(Pack.relsPart(p)) }
        return r
    }
    private func unused(without gone0: Set<String>) -> (parts: Set<String>, rels: [String: XNode]) {
        var parts = loose, cut: [String: XNode] = [:]
        for rp in order where rp.hasSuffix(".rels") {
            let owner = String(rp.dropLast(5)).replacingOccurrences(of: "_rels/", with: "")
            if gone0.contains(owner) { continue }
            let mine = rels(owner).filter { !$0.external && loose.contains($0.target) }
            if mine.isEmpty { continue }
            guard let t = tree(owner), let r = tree(rp) else { for m in mine { parts.remove(m.target) }; continue }
            var ids = Set<String>()
            t.walk { n in for a in n.attrs where a.k.contains(":") { ids.insert(a.v) } }
            var gone = Set<String>()
            for m in mine { if ids.contains(m.id) { parts.remove(m.target) } else { gone.insert(m.id) } }
            if gone.isEmpty { continue }
            let c = r.copy()
            c.kids.removeAll { gone.contains($0["Id"] ?? "") }
            cut[rp] = c
        }
        return (parts: parts, rels: cut)
    }
    /// Новая часть с готовыми байтами. Если на неё потом никто не ссылается, в файл она не попадёт
    func addPart(_ d: Data, _ start: String, _ ext: String, _ type: String) -> String {
        let p = free(start, ext)
        order.append(p); blobs[p] = Blob(d); loose.insert(p)
        declare(p, type)
        return p
    }
    func addImage(_ d: Data, _ ext: String) -> String {
        let b = Blob(d)
        for (n, x) in blobs where n.hasPrefix("xl/media/") && x.crc == b.crc && x.size == b.size { return n }
        let p = free("xl/media/image", ext)
        order.append(p); blobs[p] = b; loose.insert(p)
        let types = ["svg": "image/svg+xml", "emf": "image/x-emf", "wmf": "image/x-wmf", "bmp": "image/bmp", "tif": "image/tiff", "png": "image/png", "jpeg": "image/jpeg", "jpg": "image/jpeg", "gif": "image/gif", "tiff": "image/tiff"]
        edit("[Content_Types].xml") { t in
            if !t.kids.contains(where: { $0.local == "Default" && $0["Extension"]?.lowercased() == ext }) { t.kids.insert(XNode("Default", [(k: "Extension", v: ext), (k: "ContentType", v: types[ext] ?? "image/png")]), at: 0) }
        }
        return p
    }

    // MARK: Связи

    static func dir(_ p: String) -> String { p.lastIndex(of: "/").map { String(p[...$0]) } ?? "" }
    static func relsPart(_ p: String) -> String { let d = dir(p); return d + "_rels/" + p.dropFirst(d.count) + ".rels" }
    static func resolve(_ base: String, _ t: String) -> String {
        if t.hasPrefix("/") { return String(t.dropFirst()) }
        var l = dir(base).split(separator: "/").map(String.init)
        for s in t.split(separator: "/") { if s == ".." { if !l.isEmpty { l.removeLast() } } else if s != "." { l.append(String(s)) } }
        return l.joined(separator: "/")
    }
    func rels(_ p: String) -> [Rel] {
        (tree(Pack.relsPart(p))?.elements ?? []).compactMap { n in
            guard let i = n["Id"], let t = n["Type"], let g = n["Target"] else { return nil }
            let ext = n["TargetMode"] == "External"
            return Rel(id: i, type: t, target: ext ? g : Pack.resolve(p, g), external: ext)
        }
    }
    func rel(_ p: String, _ id: String?) -> Rel? { id.flatMap { i in rels(p).first { $0.id == i } } }
    func related(_ p: String, _ kind: String) -> String? { rels(p).first { $0.kind == kind && !$0.external }?.target }

    @discardableResult
    func addRel(_ p: String, kind: String, target: String, external: Bool = false, type: String? = nil) -> String {
        if let r = rels(p).first(where: { $0.kind == kind && $0.target == target && $0.external == external }) { return r.id }
        let rp = Pack.relsPart(p)
        let t = tree(rp)?.copy() ?? XNode("Relationships", [(k: "xmlns", v: "http://schemas.openxmlformats.org/package/2006/relationships")])
        var n = 1
        while t.kids.contains(where: { $0["Id"] == "rId\(n)" }) { n += 1 }
        let d = Pack.dir(p), g = external ? target : (target.hasPrefix(d) ? String(target.dropFirst(d.count)) : "/" + target)
        let r = XNode("Relationship", [(k: "Id", v: "rId\(n)"), (k: "Type", v: type ?? Pack.relNS + kind), (k: "Target", v: g)])
        if external { r["TargetMode"] = "External" }
        t.kids.append(r)
        put(rp, t)
        return "rId\(n)"
    }
}

