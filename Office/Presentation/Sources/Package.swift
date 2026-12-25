// Файл .pptx как пакет: ZIP + XML-части + связи.
// Главное правило совместимости: части, которых не касалась правка, записываются обратно теми же сжатыми байтами,
// что были в исходном файле. Всё, чего программа не понимает (SmartArt, анимации, макросы), при этом не теряется.
import AppKit
import Compression
import ImageIO
import CoreGraphics

struct PptxError: LocalizedError {
    let text: String
    init(_ t: String) { text = t }
    var errorDescription: String? { text }
}

// MARK: - XML

final class XNode {
    var name: String { didSet { local = XNode.localName(name) } }
    private(set) var local: String
    var attrs: [(k: String, v: String)]
    var kids: [XNode]
    var text: String

    private static func localName(_ s: String) -> String {
        if let i = s.firstIndex(of: ":") { return String(s[s.index(after: i)...]) }
        return s
    }

    init(_ name: String, _ attrs: [(k: String, v: String)] = [], _ kids: [XNode] = [], text: String = "") {
        self.name = name; self.local = XNode.localName(name); self.attrs = attrs; self.kids = kids; self.text = text
    }

    static func textNode(_ s: String) -> XNode { XNode("#text", text: s) }

    func copy() -> XNode { XNode(name, attrs, kids.map { $0.copy() }, text: text) }

    subscript(_ key: String) -> String? {
        get { attrs.first(where: { $0.k == key })?.v }
        set {
            if let i = attrs.firstIndex(where: { $0.k == key }) {
                if let v = newValue { attrs[i].v = v } else { attrs.remove(at: i) }
            } else if let v = newValue { attrs.append((k: key, v: v)) }
        }
    }

    /// Атрибут по имени без префикса (r:id, r:embed — префикс бывает другим)
    func rAttr(_ local: String) -> String? { attrs.first(where: { $0.k.hasSuffix(":" + local) })?.v }
    func int(_ key: String) -> Int? { self[key].flatMap { Int($0) ?? Double($0).map { Int($0) } } }
    func dbl(_ key: String) -> Double? { self[key].flatMap { Double($0) } }
    func flag(_ key: String) -> Bool? { self[key].map { $0 == "1" || $0 == "true" || $0 == "on" } }

    func first(_ local: String) -> XNode? { kids.first(where: { $0.local == local }) }
    func all(_ local: String) -> [XNode] { kids.filter { $0.local == local } }
    func at(_ path: String) -> XNode? {
        var n: XNode? = self
        for p in path.split(separator: "/") { n = n?.first(String(p)) }
        return n
    }
    func descend(_ local: String) -> XNode? {
        for k in kids { if k.local == local { return k }; if let r = k.descend(local) { return r } }
        return nil
    }
    func walk(_ f: (XNode) -> Void) { f(self); for k in kids { k.walk(f) } }
    func remove(_ local: String) { kids.removeAll { $0.local == local } }
    var elements: [XNode] { kids.filter { !$0.name.hasPrefix("#") } }
    var innerText: String { name == "#text" ? text : kids.map { $0.innerText }.joined() }

    /// Находит дочерний элемент или создаёт его на месте, положенном схемой: перед первым из `before`
    @discardableResult
    func ensure(_ qname: String, before: [String] = []) -> XNode {
        let l = XNode.localName(qname)
        if let n = first(l) { return n }
        let n = XNode(qname)
        insert(n, before: before)
        return n
    }
    func insert(_ n: XNode, before: [String]) {
        if let i = kids.firstIndex(where: { before.contains($0.local) }) { kids.insert(n, at: i) } else { kids.append(n) }
    }

    // Запись
    func write(_ out: inout String) {
        if name == "#text" { XNode.escape(text, attr: false, &out); return }
        if name == "#raw" { out += text; return }
        out += "<"; out += name
        for a in attrs { out += " "; out += a.k; out += "=\""; XNode.escape(a.v, attr: true, &out); out += "\"" }
        if kids.isEmpty { out += "/>"; return }
        out += ">"
        for k in kids { k.write(&out) }
        out += "</"; out += name; out += ">"
    }

    private static func escape(_ s: String, attr: Bool, _ out: inout String) {
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"" where attr: out += "&quot;"
            case "\n" where attr: out += "&#10;"
            case "\t" where attr: out += "&#9;"
            case "\r": out += "&#13;"
            default:
                if u.value < 0x20 && u != "\n" && u != "\t" { continue }   // недопустимо в XML
                if u.value == 0xFFFE || u.value == 0xFFFF { continue }
                out.unicodeScalars.append(u)
            }
        }
    }

    func document() -> Data {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n"
        write(&s)
        return Data(s.utf8)
    }

    /// Фрагмент из кода программы (префиксы a:, p:, r: уже объявлены в корне части)
    static func make(_ xml: String) -> XNode {
        var p = XParser(Data(xml.utf8))
        guard let n = try? p.parse() else { fatalError("XML: \(xml.prefix(120))") }
        return n
    }
}

/// Небольшой разборщик XML: сохраняет префиксы, порядок атрибутов и пробелы в тексте
struct XParser {
    private var b: [UInt8]
    private var i = 0

    init(_ data: Data) {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            b = Array((String(data: data, encoding: .utf16) ?? "").utf8)
        } else { b = [UInt8](data) }
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { i = 3 }
    }

    private func str(_ from: Int, _ to: Int) -> String { String(decoding: b[from..<to], as: UTF8.self) }

    private func find(_ pat: String, from: Int) -> Int? {
        let p = Array(pat.utf8)
        var j = from
        while j + p.count <= b.count {
            if b[j] == p[0] {
                var ok = true
                for k in 1..<max(p.count, 1) where p.count > 1 && b[j + k] != p[k] { ok = false; break }
                if ok { return j }
            }
            j += 1
        }
        return nil
    }

    private func has(_ s: String) -> Bool {
        let p = Array(s.utf8)
        return i + p.count <= b.count && b[i..<(i + p.count)].elementsEqual(p)
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

    private func unescape(_ from: Int, _ to: Int) -> String {
        guard b[from..<to].contains(38) else { return str(from, to) }
        var out = ""
        var j = from, start = from
        while j < to {
            if b[j] == 38, let e = b[j..<min(to, j + 14)].firstIndex(of: 59) {
                out += str(start, j)
                let name = str(j + 1, e)
                switch name {
                case "amp": out += "&"
                case "lt": out += "<"
                case "gt": out += ">"
                case "quot": out += "\""
                case "apos": out += "'"
                default:
                    var code: UInt32?
                    if name.hasPrefix("#x") || name.hasPrefix("#X") { code = UInt32(name.dropFirst(2), radix: 16) }
                    else if name.hasPrefix("#") { code = UInt32(name.dropFirst()) }
                    if let c = code, let u = Unicode.Scalar(c) { out.unicodeScalars.append(u) }
                }
                j = e + 1; start = j
            } else { j += 1 }
        }
        out += str(start, to)
        return out
    }

    mutating func parse() throws -> XNode {
        let bad = PptxError(T("Файл повреждён: ошибка в XML"))
        var stack: [XNode] = []
        var root: XNode?
        let n = b.count
        while i < n {
            if b[i] != 60 {   // текст до следующего «<»
                let s = i
                while i < n && b[i] != 60 { i += 1 }
                if let top = stack.last { top.kids.append(.textNode(unescape(s, i))) }
                continue
            }
            if has("<?") {
                guard let e = find("?>", from: i) else { throw bad }
                if let top = stack.last { top.kids.append(XNode("#raw", text: str(i, e + 2))) }
                i = e + 2; continue
            }
            if has("<!--") {
                guard let e = find("-->", from: i) else { throw bad }
                if let top = stack.last { top.kids.append(XNode("#raw", text: str(i, e + 3))) }
                i = e + 3; continue
            }
            if has("<![CDATA[") {
                guard let e = find("]]>", from: i) else { throw bad }
                stack.last?.kids.append(.textNode(str(i + 9, e)))
                i = e + 3; continue
            }
            if has("<!") {   // DOCTYPE в OOXML запрещён
                throw bad
            }
            if has("</") {
                guard let e = find(">", from: i), let top = stack.popLast() else { throw bad }
                var t = e
                while t > i + 2 && XParser.isSpace(b[t - 1]) { t -= 1 }
                guard top.name == str(i + 2, t) else { throw bad }
                i = e + 1
                if stack.isEmpty { root = top; break }
                continue
            }
            // открывающий тег
            i += 1
            let s = i
            while i < n && !XParser.isSpace(b[i]) && b[i] != 62 && b[i] != 47 { i += 1 }
            guard i > s else { throw bad }
            let node = XNode(str(s, i))
            var selfClosed = false
            while true {
                while i < n && XParser.isSpace(b[i]) { i += 1 }
                guard i < n else { throw bad }
                if b[i] == 62 { i += 1; break }
                if b[i] == 47 {
                    guard i + 1 < n, b[i + 1] == 62 else { throw bad }
                    selfClosed = true; i += 2; break
                }
                let ks = i
                while i < n && b[i] != 61 && !XParser.isSpace(b[i]) { i += 1 }
                let key = str(ks, i)
                while i < n && b[i] != 34 && b[i] != 39 { i += 1 }
                guard i < n else { throw bad }
                let q = b[i]; i += 1
                let vs = i
                while i < n && b[i] != q { i += 1 }
                guard i < n else { throw bad }
                node.attrs.append((k: key, v: unescape(vs, i)))
                i += 1
            }
            stack.last?.kids.append(node)
            if selfClosed { if stack.isEmpty { root = node; break } } else { stack.append(node) }
        }
        guard let r = root else { throw bad }
        return r
    }
}

// MARK: - ZIP

/// Содержимое одной части. Неизменяемое: правка создаёт новый Blob
final class Blob {
    let raw: Data
    let method: UInt16
    let crc: UInt32
    let size: Int

    init(raw: Data, method: UInt16, crc: UInt32, size: Int) {
        self.raw = raw; self.method = method; self.crc = crc; self.size = size
    }

    init(_ d: Data) {
        crc = Zip.crc32(d); size = d.count
        if let c = Zip.deflate(d), c.count < d.count { raw = c; method = 8 } else { raw = d; method = 0 }
    }

    func bytes() throws -> Data {
        if method == 0 { return raw }
        guard method == 8 else { throw PptxError(T("Файл повреждён: неизвестный способ сжатия")) }
        guard size > 0 else { return Data() }
        guard let d = Zip.inflate(raw, size) else { throw PptxError(T("Файл повреждён: данные не распаковываются")) }
        return d
    }

    /// Разобранный XML; эти деревья никогда не меняются, правка работает с копией
    lazy var tree: XNode? = {
        guard let d = try? bytes() else { return nil }
        var p = XParser(d)
        guard let t = try? p.parse() else { return nil }
        return d.range(of: Data("officeDocument/2006/math".utf8)) != nil ? Equation.unwrap(t) : t
    }()

    lazy var image: CGImage? = {
        guard let d = try? bytes(), let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }()

    /// Векторная картинка (SVG, PDF, EMF): рисуется чётко при любом масштабе
    lazy var vector: NSImage? = {
        if let d = try? bytes(), Metafile.fits(d) { return Metafile.image(d) }
        guard let d = try? bytes(), let i = NSImage(data: d), i.isValid, i.size.width > 0, i.size.height > 0 else { return nil }
        return i
    }()
}

enum Zip {
    private static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            for x in p { c = table[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFFFFFF
    }

    static func inflate(_ d: Data, _ size: Int) -> Data? {
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) -> Int in
            d.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                guard let op = o.bindMemory(to: UInt8.self).baseAddress, let sp = s.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(op, size, sp, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? out : nil
    }

    static func deflate(_ d: Data) -> Data? {
        guard d.count > 16 else { return nil }
        let cap = d.count + 1024
        var out = Data(count: cap)
        let n = out.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) -> Int in
            d.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                guard let op = o.bindMemory(to: UInt8.self).baseAddress, let sp = s.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(op, cap, sp, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { return nil }
        return Data(out.prefix(n))
    }

    static func read(_ data: Data) throws -> (order: [String], blobs: [String: Blob]) {
        let b = [UInt8](data)
        let bad = PptxError(T("Это не файл .pptx или он повреждён"))
        if b.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) {
            throw PptxError(T("Файл защищён паролем или сохранён в старом формате .ppt. Такие файлы не поддерживаются."))
        }
        func u16(_ p: Int) -> Int { Int(b[p]) | Int(b[p + 1]) << 8 }
        func u32(_ p: Int) -> Int { u16(p) | u16(p + 2) << 16 }
        func u64(_ p: Int) -> Int { u32(p) | u32(p + 4) << 32 }
        guard b.count > 22 else { throw bad }
        var e = b.count - 22
        let low = max(0, b.count - 22 - 65535)
        while e >= low && !(b[e] == 0x50 && b[e + 1] == 0x4B && b[e + 2] == 5 && b[e + 3] == 6) { e -= 1 }
        guard e >= low else { throw bad }
        var count = u16(e + 10), pos = u32(e + 16)
        if count == 0xFFFF || pos == 0xFFFFFFFF {   // ZIP64
            guard e >= 20, u32(e - 20) == 0x07064B50 else { throw bad }
            let z = u64(e - 12)
            guard z >= 0, z + 56 <= b.count, u32(z) == 0x06064B50 else { throw bad }
            count = u64(z + 32); pos = u64(z + 48)
        }
        var order: [String] = [], blobs: [String: Blob] = [:]
        for _ in 0..<count {
            guard pos >= 0, pos + 46 <= b.count, u32(pos) == 0x02014B50 else { throw bad }
            let flags = u16(pos + 8), method = u16(pos + 10), crc = UInt32(truncatingIfNeeded: u32(pos + 16))
            var cs = u32(pos + 20), us = u32(pos + 24), off = u32(pos + 42)
            let nl = u16(pos + 28), xl = u16(pos + 30), cl = u16(pos + 32)
            guard pos + 46 + nl + xl <= b.count, flags & 1 == 0 else { throw bad }
            let name = String(decoding: b[(pos + 46)..<(pos + 46 + nl)], as: UTF8.self).replacingOccurrences(of: "\\", with: "/")
            var x = pos + 46 + nl
            let xe = x + xl
            while x + 4 <= xe {
                let id = u16(x), sz = u16(x + 2)
                if id == 1 {
                    var q = x + 4
                    if us == 0xFFFFFFFF, q + 8 <= xe { us = u64(q); q += 8 }
                    if cs == 0xFFFFFFFF, q + 8 <= xe { cs = u64(q); q += 8 }
                    if off == 0xFFFFFFFF, q + 8 <= xe { off = u64(q) }
                }
                x += 4 + sz
            }
            pos += 46 + nl + xl + cl
            if name.hasSuffix("/") { continue }
            guard off >= 0, off + 30 <= b.count, u32(off) == 0x04034B50 else { throw bad }
            let start = off + 30 + u16(off + 26) + u16(off + 28)
            guard cs >= 0, us >= 0, us < 2_000_000_000, start + cs <= b.count else { throw bad }
            if blobs[name] == nil { order.append(name) }
            blobs[name] = Blob(raw: Data(b[start..<(start + cs)]), method: UInt16(method), crc: crc, size: us)
        }
        return (order, blobs)
    }

    static func write(_ parts: [(String, Blob)]) -> Data {
        var out = Data(), dir = Data()
        func p16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 255)); d.append(UInt8((v >> 8) & 255)) }
        func p32(_ v: Int, _ d: inout Data) { p16(v & 0xFFFF, &d); p16((v >> 16) & 0xFFFF, &d) }
        for (name, blob) in parts {
            let n = Data(name.utf8), off = out.count
            let flags = name.utf8.contains(where: { $0 > 127 }) ? 0x800 : 0
            func common(_ d: inout Data) {
                p16(20, &d); p16(flags, &d); p16(Int(blob.method), &d); p16(0, &d); p16(0x21, &d)   // 1 января 1980
                p32(Int(blob.crc), &d); p32(blob.raw.count, &d); p32(blob.size, &d); p16(n.count, &d); p16(0, &d)
            }
            p32(0x04034B50, &out); common(&out); out.append(n); out.append(blob.raw)
            p32(0x02014B50, &dir); p16(20, &dir); common(&dir)
            p16(0, &dir); p16(0, &dir); p16(0, &dir); p32(0, &dir); p32(off, &dir); dir.append(n)
        }
        let start = out.count
        out.append(dir)
        p32(0x06054B50, &out); p16(0, &out); p16(0, &out); p16(parts.count, &out); p16(parts.count, &out)
        p32(dir.count, &out); p32(start, &out); p16(0, &out)
        return out
    }
}

// MARK: - Презентация

struct Rel { let id: String; let type: String; let target: String; let external: Bool
    /// Последнее слово типа: slide, image, slideLayout…
    var kind: String { type.split(separator: "/").last.map(String.init) ?? "" }
}

final class Deck {
    /// Состояние целиком. Копируется дёшево (словари ссылок), поэтому отмена — это просто возврат прежнего состояния
    struct State {
        var order: [String] = []
        var blobs: [String: Blob] = [:]
        var xml: [String: XNode] = [:]     // изменённые части
    }
    private(set) var state = State()
    private var touched = Set<String>()
    /// Слайды до идеи дизайна: их картинки нужны, чтобы вернуть слайд или примерить другую идею. В сохранённый файл лишнее не попадает
    var spare: [String: XNode] = [:]
    private(set) var presPart = "ppt/presentation.xml"
    static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    static let ctPre = "application/vnd.openxmlformats-officedocument.presentationml."

    init(data: Data) throws {
        let z = try Zip.read(data)
        state.order = z.order; state.blobs = z.blobs
        guard let main = rels("").first(where: { $0.kind == "officeDocument" }), let pres = tree(main.target), pres.local == "presentation" else {
            throw PptxError(T("Это не презентация PowerPoint"))
        }
        presPart = main.target
        guard !masters.isEmpty else { throw PptxError(T("В файле нет образца слайдов — он повреждён")) }
        for s in slides where tree(s) == nil { throw PptxError(Tf("Файл повреждён: не читается %@", s)) }
    }

    func serialize() throws -> Data {
        if !spare.isEmpty {
            let d = Deck(copy: self)
            for p in spare.keys where exists(p) { d.pruneImages(p) }
            return try d.serialize()
        }
        var parts: [(String, Blob)] = []
        var order = state.order
        if let i = order.firstIndex(of: "[Content_Types].xml"), i > 0 { order.remove(at: i); order.insert("[Content_Types].xml", at: 0) }
        for n in order {
            if let x = state.xml[n] { parts.append((n, Blob(Equation.wrap(x).document()))) }
            else if let b = state.blobs[n] { parts.append((n, b)) }
        }
        let d = Zip.write(parts)
        guard d.count < 0xFFFF_0000 else { throw PptxError(T("Файл больше 4 ГБ")) }
        // Проверка до записи на диск: то, что получилось, должно снова читаться
        let check = try Deck(data: d)
        guard check.slides.count == slides.count else { throw PptxError(T("Внутренняя ошибка: проверка перед сохранением не прошла, файл на диске не тронут")) }
        for (n, _) in state.xml where state.order.contains(n) && check.tree(n) == nil {
            throw PptxError(T("Внутренняя ошибка: проверка перед сохранением не прошла, файл на диске не тронут"))
        }
        return d
    }

    // Чтение
    func tree(_ part: String) -> XNode? { state.xml[part] ?? state.blobs[part]?.tree }
    func blob(_ part: String) -> Blob? { state.blobs[part] }
    func exists(_ part: String) -> Bool { state.xml[part] != nil || state.blobs[part] != nil }

    static func dir(_ part: String) -> String {
        guard let i = part.lastIndex(of: "/") else { return "" }
        return String(part[...i])
    }
    static func relsPart(_ part: String) -> String { dir(part) + "_rels/" + part.dropFirst(dir(part).count) + ".rels" }

    static func resolve(_ base: String, _ target: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var c = dir(base).split(separator: "/").map(String.init)
        for p in target.split(separator: "/") { if p == ".." { if !c.isEmpty { c.removeLast() } } else if p != "." { c.append(String(p)) } }
        return c.joined(separator: "/")
    }

    func rels(_ part: String) -> [Rel] {
        guard let t = tree(Deck.relsPart(part)) else { return [] }
        return t.all("Relationship").compactMap { r in
            guard let id = r["Id"], let type = r["Type"], let target = r["Target"] else { return nil }
            if r["TargetMode"] == "External" { return Rel(id: id, type: type, target: target, external: true) }
            var p = Deck.resolve(part, target)
            if !exists(p), let d = p.removingPercentEncoding, exists(d) { p = d }
            return Rel(id: id, type: type, target: p, external: false)
        }
    }
    func rel(_ part: String, id: String?) -> Rel? { id.flatMap { i in rels(part).first(where: { $0.id == i }) } }
    func related(_ part: String, _ kind: String) -> String? { rels(part).first(where: { $0.kind == kind && !$0.external })?.target }

    var pres: XNode { tree(presPart) ?? XNode("p:presentation") }
    var slides: [String] {
        let r = Dictionary(rels(presPart).map { ($0.id, $0.target) }, uniquingKeysWith: { a, _ in a })
        return (pres.first("sldIdLst")?.all("sldId") ?? []).compactMap { $0.rAttr("id").flatMap { r[$0] } }
    }
    var masters: [String] { rels(presPart).filter { $0.kind == "slideMaster" && exists($0.target) }.map { $0.target } }
    func layouts(_ master: String) -> [String] {
        let r = Dictionary(rels(master).map { ($0.id, $0.target) }, uniquingKeysWith: { a, _ in a })
        return (tree(master)?.first("sldLayoutIdLst")?.all("sldLayoutId") ?? []).compactMap { $0.rAttr("id").flatMap { r[$0] } }
    }
    func layoutName(_ part: String) -> String { tree(part)?.first("cSld")?["name"] ?? "" }
    var size: CGSize {
        let s = pres.first("sldSz")
        return CGSize(width: max(72, (s?.dbl("cx") ?? 9144000) / 12700), height: max(72, (s?.dbl("cy") ?? 6858000) / 12700))
    }
    func isHidden(_ slide: String) -> Bool { tree(slide)?.flag("show") == false }

    // MARK: Правка

    func begin() -> State { touched = []; return state }
    func restore(_ s: State) { state = s }

    /// Дерево части, которое можно менять: при первом обращении в правке делается копия, прежнее дерево остаётся для отмены
    func edit(_ part: String) -> XNode {
        if touched.contains(part), let t = state.xml[part] { return t }
        let t = (tree(part) ?? XNode("missing")).copy()
        state.xml[part] = t
        touched.insert(part)
        return t
    }

    func put(_ part: String, _ blob: Blob, contentType: String? = nil) {
        if !exists(part) { state.order.append(part) }
        state.xml[part] = nil
        state.blobs[part] = blob
        if let c = contentType { setContentType(part, c) }
    }

    func putXML(_ part: String, _ t: XNode, contentType: String? = nil) {
        if !exists(part) { state.order.append(part) }
        state.xml[part] = t
        touched.insert(part)
        if let c = contentType { setContentType(part, c) }
    }

    /// Копия, на которой можно пробовать: сами части общие, меняются только свои
    init(copy d: Deck) { state = d.state; presPart = d.presPart }

    /// Сведения о новом файле: автор — хозяин этого Mac, время настоящее, программа названа своим именем
    func sign() {
        let who = Snip.esc(DocInfo.owner), now = ISO8601DateFormatter().string(from: Date())
        let head = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\""
            + " xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:dcmitype=\"http://purl.org/dc/dcmitype/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">"
        let body = "<dc:creator>\(who)</dc:creator><cp:lastModifiedBy>\(who)</cp:lastModifiedBy><cp:revision>1</cp:revision>"
        let time = "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(now)</dcterms:created><dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(now)</dcterms:modified>"
        if exists("docProps/core.xml") { putXML("docProps/core.xml", XNode.make(head + body + time + "</cp:coreProperties>")) }
        if exists("docProps/app.xml") {
            putXML("docProps/app.xml", XNode.make("<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>Presentation</Application></Properties>"))
        }
        var i = info
        i.company = Habit.text("doc.company") ?? ""; i.manager = Habit.text("doc.manager") ?? ""
        if !(i.company + i.manager).isEmpty { setInfo(i) }
    }

    func removePart(_ part: String) {
        for p in [part, Deck.relsPart(part)] where exists(p) {
            state.order.removeAll { $0 == p }
            state.blobs[p] = nil; state.xml[p] = nil
        }
        let ct = edit("[Content_Types].xml")
        ct.kids.removeAll { $0.local == "Override" && $0["PartName"] == "/" + part }
    }

    func contentType(_ part: String) -> String? {
        let ct = tree("[Content_Types].xml")
        if let o = ct?.all("Override").first(where: { $0["PartName"]?.lowercased() == "/" + part.lowercased() }) { return o["ContentType"] }
        return nil
    }

    private func setContentType(_ part: String, _ type: String) {
        let ct = edit("[Content_Types].xml")
        if let o = ct.all("Override").first(where: { $0["PartName"] == "/" + part }) { o["ContentType"] = type; return }
        ct.kids.append(XNode("Override", [(k: "PartName", v: "/" + part), (k: "ContentType", v: type)]))
    }

    func ensureDefault(ext: String, type: String) {
        let ct = tree("[Content_Types].xml")
        if ct?.all("Default").contains(where: { $0["Extension"]?.lowercased() == ext }) == true { return }
        let n = XNode("Default", [(k: "Extension", v: ext), (k: "ContentType", v: type)])
        edit("[Content_Types].xml").insert(n, before: ["Override"])
    }

    static func relative(_ from: String, _ to: String) -> String {
        var a = dir(from).split(separator: "/").map(String.init), b = to.split(separator: "/").map(String.init)
        while let x = a.first, let y = b.first, x == y, b.count > 1 { a.removeFirst(); b.removeFirst() }
        return String(repeating: "../", count: a.count) + b.joined(separator: "/")
    }

    @discardableResult
    func addRel(_ from: String, kind: String, target: String, external: Bool = false, fullType: String? = nil) -> String {
        if let r = rels(from).first(where: { $0.kind == kind && $0.target == target && $0.external == external }) { return r.id }
        let rp = Deck.relsPart(from)
        if !exists(rp) {
            putXML(rp, XNode("Relationships", [(k: "xmlns", v: "http://schemas.openxmlformats.org/package/2006/relationships")]))
        }
        let t = edit(rp)
        let ids = Set(t.all("Relationship").compactMap { $0["Id"] })
        var n = ids.count + 1
        while ids.contains("rId\(n)") { n += 1 }
        let r = XNode("Relationship", [(k: "Id", v: "rId\(n)"), (k: "Type", v: fullType ?? Deck.relNS + kind),
                                       (k: "Target", v: external ? target : Deck.relative(from, target))])
        if external { r["TargetMode"] = "External" }
        t.kids.append(r)
        return "rId\(n)"
    }

    func removeRel(_ from: String, id: String) {
        edit(Deck.relsPart(from)).kids.removeAll { $0["Id"] == id }
    }

    /// Свободное имя: ppt/slides/slide7.xml
    func freeName(like part: String) -> String {
        let d = Deck.dir(part), file = String(part.dropFirst(d.count))
        let dot = file.lastIndex(of: ".") ?? file.endIndex
        var stem = String(file[..<dot])
        let ext = String(file[dot...])
        while let c = stem.last, c.isNumber { stem.removeLast() }
        let taken = Set(state.order.map { $0.lowercased() })
        var n = 1
        while taken.contains("\(d)\(stem)\(n)\(ext)".lowercased()) { n += 1 }
        return "\(d)\(stem)\(n)\(ext)"
    }

    private static let shared: Set<String> = ["slideLayout", "slideMaster", "notesMaster", "theme", "image", "media", "audio", "video", "slide", "hyperlink", "font"]
    private static let dropped: Set<String> = ["comments", "comment"]

    /// Копия части вместе со всем, что принадлежит только ей (диаграммы, SmartArt, заметки). Картинки и макеты остаются общими
    func deepCopy(_ part: String, _ memo: inout [String: String]) -> String {
        if let m = memo[part] { return m }
        let new = freeName(like: part)
        memo[part] = new
        let type = contentType(part)
        if let x = state.xml[part] { putXML(new, x.copy(), contentType: type) }
        else if let b = state.blobs[part] { put(new, b, contentType: type) }
        let list = rels(part)
        guard !list.isEmpty, let old = tree(Deck.relsPart(part)) else { return new }
        let t = old.copy()
        t.kids.removeAll { k in list.contains { $0.id == k["Id"] && Deck.dropped.contains($0.kind) } }
        putXML(Deck.relsPart(new), t)
        for r in list where !r.external && !Deck.dropped.contains(r.kind) {
            var target = r.target
            if let m = memo[target] { target = m }
            else if !Deck.shared.contains(r.kind), exists(target) { target = deepCopy(target, &memo) }
            t.kids.first(where: { $0["Id"] == r.id })?["Target"] = Deck.relative(new, target)
        }
        return new
    }

    // MARK: Слайды

    func registerSlidePublic(_ part: String, at i: Int) { registerSlide(part, at: i) }
    private func registerSlide(_ part: String, at index: Int) {
        let rid = addRel(presPart, kind: "slide", target: part)
        let p = edit(presPart)
        let lst = p.ensure("p:sldIdLst", before: ["sldSz", "notesSz"])
        let maxID = lst.all("sldId").compactMap { $0.int("id") }.max() ?? 255
        let n = XNode("p:sldId", [(k: "id", v: String(max(256, maxID + 1))), (k: "r:id", v: rid)])
        let ids = lst.kids.indices.filter { lst.kids[$0].local == "sldId" }
        if index < ids.count { lst.kids.insert(n, at: ids[max(0, index)]) }
        else if let l = ids.last { lst.kids.insert(n, at: l + 1) } else { lst.kids.insert(n, at: 0) }
        // Разделы PowerPoint перечисляют все слайды: новый кладём в тот же раздел, где предыдущий
        let order = lst.all("sldId").compactMap { $0["id"] }
        let prev = index > 0 && index - 1 < order.count ? order[index - 1] : nil
        var secs: [XNode] = []
        p.first("extLst")?.walk { if $0.local == "section" { secs.append($0) } }
        guard !secs.isEmpty, let id = n["id"] else { return }
        for s in secs {
            guard let l = s.first("sldIdLst") else { continue }
            if let pr = prev, let i = l.kids.firstIndex(where: { $0["id"] == pr }) {
                l.kids.insert(XNode(l.kids[i].name, [(k: "id", v: id)]), at: i + 1); return
            }
        }
        let l = secs[0].ensure("p14:sldIdLst", before: ["extLst"])
        l.kids.insert(XNode(l.name.replacingOccurrences(of: "sldIdLst", with: "sldId"), [(k: "id", v: id)]), at: 0)
    }

    func addSlide(layout: String, at index: Int) {
        let part = freeName(like: slides.first ?? Deck.dir(presPart) + "slides/slide1.xml")
        let t = XNode.make(Snip.slide)
        let tr = t.at("cSld/spTree")!
        fillPlaceholders(tr, layout: layout)
        putXML(part, t, contentType: Deck.ctPre + "slide+xml")
        addRel(part, kind: "slideLayout", target: layout)
        registerSlide(part, at: index)
    }

    /// Пустые заполнители по макету (кроме даты, колонтитула и номера, как делает PowerPoint)
    func fillPlaceholders(_ tr: XNode, layout: String) {
        var id = 1
        tr.walk { if $0.local == "cNvPr", let i = $0.int("id") { id = max(id, i) } }
        for sp in tree(layout)?.at("cSld/spTree")?.elements ?? [] {
            guard let ph = Ctx.ph(sp), !["dt", "ftr", "sldNum", "hdr"].contains(ph["type"] ?? "") else { continue }
            let have = tr.elements.contains { e in
                guard let o = Ctx.ph(e) else { return false }
                return Ctx.samePh(o, ph)
            }
            if have { continue }
            id += 1
            let name = sp.elements.first?.first("cNvPr")?["name"] ?? "Placeholder"
            tr.insert(Snip.placeholder(id: id, name: name, ph: ph.copy()), before: ["extLst"])
        }
    }

    func duplicateSlide(_ i: Int) {
        var memo: [String: String] = [:]
        let new = deepCopy(slides[i], &memo)
        registerSlide(new, at: i + 1)
    }

    func removeSlide(_ i: Int) {
        let p = edit(presPart)
        guard let lst = p.first("sldIdLst") else { return }
        let nodes = lst.all("sldId")
        guard i < nodes.count, let rid = nodes[i].rAttr("id"), let id = nodes[i]["id"], let part = rel(presPart, id: rid)?.target else { return }
        lst.kids.removeAll { $0 === nodes[i] }
        // Упоминания слайда в разделах и произвольных показах: без этого PowerPoint просит восстановить файл
        p.first("extLst")?.walk { n in
            if n.local == "sldIdLst" { n.kids.removeAll { $0.local == "sldId" && $0["id"] == id } }
        }
        p.first("custShowLst")?.walk { n in
            if n.local == "sldLst" { n.kids.removeAll { $0.local == "sld" && $0.rAttr("id") == rid } }
        }
        removeRel(presPart, id: rid)
        let notes = related(part, "notesSlide")
        // На слайд может вести ссылка с другого слайда — тогда сама часть остаётся в файле
        let used = slides.contains { s in rels(s).contains { $0.target == part } }
        if !used {
            for r in rels(part) where r.kind == "comments" { removePart(r.target) }      // примечания живут только вместе со слайдом
            removePart(part)
            if let n = notes { removePart(n) }
        }
    }

    func moveSlide(from: Int, to: Int) {
        let lst = edit(presPart).ensure("p:sldIdLst")
        let nodes = lst.all("sldId")
        guard from < nodes.count, to <= nodes.count, from != to, from + 1 != to else { return }
        let n = nodes[from]
        let before = to < nodes.count ? nodes[to] : nil
        lst.kids.removeAll { $0 === n }
        if let b = before, let i = lst.kids.firstIndex(where: { $0 === b }) { lst.kids.insert(n, at: i) }
        else if let i = lst.kids.lastIndex(where: { $0.local == "sldId" }) { lst.kids.insert(n, at: i + 1) }
        else { lst.kids.append(n) }
        if let id = n["id"] { settle(id) }
    }

    func setLayout(_ slide: String, _ layout: String) {
        guard let r = rels(slide).first(where: { $0.kind == "slideLayout" }) else { return }
        edit(Deck.relsPart(slide)).kids.first(where: { $0["Id"] == r.id })?["Target"] = Deck.relative(slide, layout)
        guard let tr = edit(slide).at("cSld/spTree") else { return }
        // Пустые заполнители прежнего макета убираем, заполненные остаются
        tr.kids.removeAll { sp in
            Ctx.ph(sp) != nil && sp.local == "sp" && (sp.first("txBody")?.all("p").allSatisfy { $0.first("r") == nil && $0.first("fld") == nil && $0.first("m") == nil } ?? true)
        }
        // Заголовок титульного и обычного слайда — один и тот же заголовок; тело подхватывает номер из нового макета
        let phs = (tree(layout)?.at("cSld/spTree")?.elements ?? []).compactMap { Ctx.ph($0) }
        for sp in tr.elements {
            guard let ph = Ctx.ph(sp) else { continue }
            if phs.contains(where: { Ctx.samePh($0, ph) }) { continue }
            let isTitle = ["title", "ctrTitle"].contains(ph["type"] ?? "")
            let match = phs.first { l in
                let t = l["type"] ?? ""
                if ["dt", "ftr", "sldNum"].contains(t) { return false }
                if isTitle { return ["title", "ctrTitle"].contains(t) }
                return !["title", "ctrTitle"].contains(t) && !tr.elements.contains { o in Ctx.ph(o).map { Ctx.samePh($0, l) } ?? false }
            }
            if let m = match { ph["type"] = m["type"]; ph["idx"] = m["idx"]; ph["sz"] = m["sz"]; ph["orient"] = m["orient"] }
        }
        fillPlaceholders(tr, layout: layout)
    }

    // MARK: Картинки

    func addImage(_ data: Data, ext: String) -> String {
        let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "bmp": "image/bmp", "tiff": "image/tiff", "tif": "image/tiff", "svg": "image/svg+xml", "emf": "image/x-emf", "wmf": "image/x-wmf"]
        let b = Blob(data)
        if let same = state.order.first(where: { p in p.contains("/media/") && p.hasSuffix("." + ext) && state.blobs[p].map { $0.crc == b.crc && $0.size == b.size } == true }) { return same }
        let part = freeName(like: Deck.dir(presPart) + "media/image1." + ext)
        ensureDefault(ext: ext, type: types[ext] ?? "image/" + ext)
        put(part, b)
        return part
    }

    /// Картинки и видео, на которые больше ничто не ссылается, уходят из файла: он не растёт, и заменённое не остаётся внутри
    func pruneImages(_ part: String) {
        guard let t = tree(part) else { return }
        var used = Set<String>()
        for x in [t, spare[part]].compactMap({ $0 }) { x.walk { n in for a in n.attrs { used.insert(a.v) } } }
        let gone = rels(part).filter { (["image", "video", "media", "audio", "hdphoto"].contains($0.kind) || ($0.kind == "customXml" && contentType($0.target) == Ink.type)) && !used.contains($0.id) }
        guard !gone.isEmpty else { return }
        for r in gone { removeRel(part, id: r.id) }
        var alive = Set<String>()
        for name in state.order where name.hasSuffix(".rels") {
            let base = name.replacingOccurrences(of: "_rels/", with: "").dropLast(5)
            for r in rels(String(base)) where !r.external { alive.insert(r.target) }
        }
        for r in gone where !r.external && !alive.contains(r.target) && exists(r.target) { removePart(r.target) }
    }

    // MARK: Заметки

    func notesText(_ slide: String) -> String {
        guard let n = related(slide, "notesSlide"), let body = notesBody(tree(n)) else { return "" }
        return body.all("p").map { p in
            p.kids.map { k in k.local == "br" ? "\u{2028}" : (["r", "fld"].contains(k.local) ? k.first("t")?.innerText ?? "" : "") }.joined()
        }.joined(separator: "\n")
    }

    private func notesBody(_ t: XNode?) -> XNode? {
        t?.at("cSld/spTree")?.elements.first(where: { Ctx.ph($0)?["type"] == "body" })?.first("txBody")
    }

    func setNotes(_ slide: String, _ text: String) {
        var part = related(slide, "notesSlide")
        if part == nil {
            guard let master = ensureNotesMaster() else { return }
            let p = freeName(like: Deck.dir(presPart) + "notesSlides/notesSlide1.xml")
            putXML(p, XNode.make(Snip.notes), contentType: Deck.ctPre + "notesSlide+xml")
            addRel(p, kind: "notesMaster", target: master)
            addRel(p, kind: "slide", target: slide)
            addRel(slide, kind: "notesSlide", target: p)
            part = p
        }
        guard let p = part, let body = notesBody(edit(p)) else { return }
        body.kids.removeAll { $0.local == "p" }
        for line in text.components(separatedBy: "\n") {
            let para = XNode("a:p")
            for (i, s) in line.components(separatedBy: "\u{2028}").enumerated() {
                if i > 0 { para.kids.append(XNode("a:br")) }
                if !s.isEmpty { para.kids.append(XNode("a:r", [], [XNode("a:rPr", [(k: "lang", v: "ru-RU")]), XNode("a:t", [], [.textNode(s)])])) }
            }
            body.kids.append(para)
        }
    }

    private func ensureNotesMaster() -> String? {
        if let m = related(presPart, "notesMaster") { return m }
        guard let m = Res.xml("notesMaster"), let th = Res.xml("notesTheme") else { return nil }
        let base = Deck.dir(presPart)
        let mp = freeName(like: base + "notesMasters/notesMaster1.xml"), tp = freeName(like: base + "theme/theme1.xml")
        putXML(tp, th, contentType: "application/vnd.openxmlformats-officedocument.theme+xml")
        putXML(mp, m, contentType: Deck.ctPre + "notesMaster+xml")
        addRel(mp, kind: "theme", target: tp)
        let rid = addRel(presPart, kind: "notesMaster", target: mp)
        let l = XNode("p:notesMasterIdLst", [], [XNode("p:notesMasterId", [(k: "r:id", v: rid)])])
        edit(presPart).insert(l, before: ["handoutMasterIdLst", "sldIdLst", "sldSz", "notesSz"])
        return mp
    }
}

enum Res {
    static func data(_ name: String, _ ext: String) -> Data? {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? Data(contentsOf: $0) }
    }
    static func xml(_ name: String) -> XNode? {
        guard let d = data(name, "xml") else { return nil }
        var p = XParser(d)
        return try? p.parse()
    }
}
