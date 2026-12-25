// Файл .xlsx внутри: ZIP и XML. Части, которых не касалась правка, записываются обратно теми же сжатыми байтами.
import AppKit
import Compression
import ImageIO
import CoreGraphics

struct FileError: LocalizedError {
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

    static func escape(_ s: String, attr: Bool, _ out: inout String) {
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

    /// Приставки имён, для которых нигде выше не сказано, что они значат. С такой Excel считает файл повреждённым
    func unbound() -> [String] {
        var out: [String] = []
        func visit(_ n: XNode, _ above: Set<String>) {
            var have = above
            for a in n.attrs where a.k.hasPrefix("xmlns:") { have.insert(String(a.k.dropFirst(6))) }
            for k in [n.name] + n.attrs.map({ $0.k }) {
                guard let i = k.firstIndex(of: ":") else { continue }
                let p = String(k[..<i])
                if p != "xmlns", p != "xml", !have.contains(p), !out.contains(p) { out.append(p) }
            }
            for k in n.kids where !k.name.hasPrefix("#") { visit(k, have) }
        }
        visit(self, [])
        return out
    }
    static let spaces = ["r": "http://schemas.openxmlformats.org/officeDocument/2006/relationships", "mc": "http://schemas.openxmlformats.org/markup-compatibility/2006",
                         "a": "http://schemas.openxmlformats.org/drawingml/2006/main", "c": "http://schemas.openxmlformats.org/drawingml/2006/chart",
                         "xdr": "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing", "x14": "http://schemas.microsoft.com/office/spreadsheetml/2009/9/main",
                         "xm": "http://schemas.microsoft.com/office/excel/2006/main", "x14ac": "http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac"]

    func document() -> Data {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n"
        let need = unbound().compactMap { p in XNode.spaces[p].map { (k: "xmlns:" + p, v: $0) } }
        (need.isEmpty ? self : XNode(name, attrs + need, kids, text: text)).write(&s)
        return Data(s.utf8)
    }

    /// Фрагмент из кода программы (префикс w: уже объявлен в корне части)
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
        let bad = FileError(T("Файл повреждён: ошибка в XML"))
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
        guard method == 8 else { throw FileError(T("Файл повреждён: неизвестный способ сжатия")) }
        guard size > 0 else { return Data() }
        guard let d = Zip.inflate(raw, size) else { throw FileError(T("Файл повреждён: данные не распаковываются")) }
        return d
    }

    /// Разобранный XML; эти деревья никогда не меняются, правка работает с копией
    lazy var tree: XNode? = {
        guard let d = try? bytes() else { return nil }
        var p = XParser(d)
        return try? p.parse()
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
        let bad = FileError(T("Это не файл .xlsx или он повреждён"))
        if b.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) {
            throw FileError(T("Файл защищён паролем или сохранён в старом формате .xls. Такие файлы пока не открываются."))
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

enum Res {
    static func xml(_ name: String) -> XNode? {
        guard let d = data(name, "xml") else { return nil }
        var p = XParser(d)
        return try? p.parse()
    }
    static func data(_ name: String, _ ext: String) -> Data? { Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? Data(contentsOf: $0) } }
}
