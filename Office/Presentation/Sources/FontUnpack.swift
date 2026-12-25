// Шрифты, вложенные в презентацию (.fntdata): обёртка EOT, внутри TrueType — обычный или сжатый способом MTX.
// MTX = LZ со словарём и адаптивным кодом Хаффмана + особая запись контуров букв (как позже в WOFF2).
// Данные чужие, поэтому каждое чтение проверяет границы: битый шрифт просто не подключится.
import Foundation

enum FontUnpack {
    private struct Bad: Error {}

    static func ttf(_ d: Data) -> Data? {
        let b = [UInt8](d)
        if isFont(b) { return d }
        guard b.count > 36, b[34] == 0x4C, b[35] == 0x50 else { return nil }
        func le(_ p: Int) -> Int { Int(b[p]) | Int(b[p + 1]) << 8 | Int(b[p + 2]) << 16 | Int(b[p + 3]) << 24 }
        let total = min(le(0), b.count), size = le(4), flags = le(12)
        guard size > 0, size < total else { return nil }
        var body = Array(b[(total - size)..<total])
        if flags & 0x10000000 != 0 { for k in body.indices { body[k] ^= 0x50 } }
        if flags & 4 == 0 { return isFont(body) ? Data(body) : nil }
        guard body.count > 10, (1...3).contains(body[0]) else { return nil }
        let end = Int(body[4]) << 16 | Int(body[5]) << 8 | Int(body[6])
        guard end > 10, end <= body.count,
              let raw = try? unpack(Array(body[10..<end]), runs: body[0] != 1),
              let out = try? rebuild(raw) else { return nil }
        return Data(out)
    }

    private static func isFont(_ b: [UInt8]) -> Bool {
        let h = Array(b.prefix(4))
        return h == [0, 1, 0, 0] || h == [0x4F, 0x54, 0x54, 0x4F] || h == [0x74, 0x72, 0x75, 0x65] || h == [0x74, 0x74, 0x63, 0x66]
    }

    // MARK: Распаковка

    private final class Bits {
        private let b: [UInt8]
        private var p = 0
        init(_ b: [UInt8]) { self.b = b }
        func bit() throws -> Int {
            let i = p >> 3
            guard i < b.count else { throw Bad() }
            let v = Int(b[i] >> UInt8(7 - (p & 7))) & 1
            p += 1
            return v
        }
        func value(_ n: Int) throws -> Int { var r = 0; for _ in 0..<n { r = r << 1 | (try bit()) }; return r }
    }

    /// Адаптивный код Хаффмана: дерево перестраивается после каждого символа
    private final class Huffman {
        private let bits: Bits
        private var up: [Int], left: [Int], right: [Int], code: [Int], weight: [Int], index: [Int]

        init(_ bits: Bits, _ n: Int) {
            self.bits = bits
            up = [Int](repeating: 0, count: 2 * n); left = [Int](repeating: -1, count: 2 * n); right = left; code = left
            weight = [Int](repeating: 1, count: 2 * n); index = [Int](repeating: 0, count: n)
            for i in 2..<(2 * n) { up[i] = i / 2 }
            for i in 1..<n { left[i] = 2 * i; right[i] = 2 * i + 1 }
            for i in 0..<n { code[n + i] = i; index[i] = n + i }
            for i in stride(from: n - 1, to: 0, by: -1) { weight[i] = weight[2 * i] + weight[2 * i + 1] }
            weight[0] = -1
            if n > 256 && n < 512 {
                update(index[256]); update(index[257])
                for _ in 0..<12 { update(index[n - 3]) }
                for _ in 0..<6 { update(index[n - 2]) }
            } else { for _ in 0..<2 { for i in 0..<n { update(index[i]) } } }
        }
        private func swap(_ a: Int, _ b: Int) {
            left.swapAt(a, b); right.swapAt(a, b); code.swapAt(a, b); weight.swapAt(a, b)
            for n in [a, b] { if code[n] < 0 { up[left[n]] = n; up[right[n]] = n } else { index[code[n]] = n } }
        }
        private func update(_ start: Int) {
            var a = start
            while a != 1 {
                let w = weight[a]
                var b = a - 1
                if weight[b] == w {
                    while weight[b] == w { b -= 1 }
                    b += 1
                    if b > 1 { swap(a, b); a = b }
                }
                weight[a] = w + 1
                a = up[a]
            }
            weight[1] += 1
        }
        func read() throws -> Int {
            var a = 1
            repeat { a = try bits.bit() == 1 ? right[a] : left[a] } while code[a] < 0
            let c = code[a]
            update(a)
            return c
        }
    }

    private static func unpack(_ src: [UInt8], runs: Bool) throws -> [UInt8] {
        let bits = Bits(src)
        let useRuns = try runs ? bits.bit() == 1 : false
        let count = try bits.value(24)
        var ranges = 1
        while 1 << (3 * ranges) < count { ranges += 1 }
        let dup = 256 + 8 * ranges
        let dist = Huffman(bits, 8), len = Huffman(bits, 8), sym = Huffman(bits, dup + 3)
        // Словарь заранее заполнен частыми сочетаниями
        var w: [UInt8] = []
        w.reserveCapacity(7168 + count)
        for k in 0..<32 { for j in 0..<96 { w.append(UInt8(k)); w.append(UInt8(j)) } }
        for j in 0..<256 { for _ in 0..<4 { w.append(UInt8(j)) } }
        let base = w.count, end = base + count
        while w.count < end {
            let s = try sym.read()
            if s < 256 { w.append(UInt8(s)) }
            else if s >= dup { w.append(w[w.count - 2 * (s - dup + 1)]) }
            else {
                let r = (s - 256) / 8 + 1
                var q = (s - 256) % 8, n = 0
                while true {
                    n = n << 2 | (q & 3)
                    if q & 4 == 0 { break }
                    guard n < 1 << 24 else { throw Bad() }
                    q = try len.read()
                }
                n += 2
                var d = 0
                for _ in 0..<r { d = d << 3 | (try dist.read()) }
                d += 1
                if d >= 512 { n += 1 }
                let from = w.count - d - n + 1
                guard from >= 0, w.count + n <= end + 1024 else { throw Bad() }
                for i in 0..<n { w.append(w[from + i]) }
            }
        }
        let out = Array(w[base..<end])
        guard useRuns, let mark = out.first else { return out }
        var r: [UInt8] = [], i = 1
        while i < out.count {
            let c = out[i]; i += 1
            guard c == mark else { r.append(c); continue }
            guard i < out.count else { throw Bad() }
            let k = Int(out[i]); i += 1
            if k == 0 { r.append(mark) } else {
                guard i < out.count else { throw Bad() }
                r.append(contentsOf: repeatElement(out[i], count: k)); i += 1
            }
        }
        return r
    }

    // MARK: Сборка TrueType

    private struct Reader {
        let d: [UInt8]
        var p: Int
        mutating func u8() throws -> Int { guard p >= 0, p < d.count else { throw Bad() }; p += 1; return Int(d[p - 1]) }
        mutating func u16() throws -> Int { let h = try u8(), l = try u8(); return h << 8 | l }
        mutating func i16() throws -> Int { let v = try u16(); return v >= 0x8000 ? v - 0x10000 : v }
        mutating func u32() throws -> Int { let h = try u16(), l = try u16(); return h << 16 | l }
        mutating func packed() throws -> Int {
            let c = try u8()
            if c == 253 { return try u16() }
            if c == 255 { return try u8() + 253 }
            if c == 254 { return try u8() + 506 }
            return c
        }
        mutating func delta(_ f: Int) throws -> (Int, Int) {
            func s(_ k: Int, _ v: Int) -> Int { k & 1 == 1 ? v : -v }
            if f < 10 { return (0, s(f, ((f & 14) << 7) + (try u8()))) }
            if f < 20 { return (s(f, (((f - 10) & 14) << 7) + (try u8())), 0) }
            if f < 84 { let k = f - 20, b = try u8(); return (s(f, 1 + (k & 0x30) + (b >> 4)), s(f >> 1, 1 + ((k & 0x0C) << 2) + (b & 15))) }
            if f < 120 { let k = f - 84, x = try u8(), y = try u8(); return (s(f, 1 + ((k / 12) << 8) + x), s(f >> 1, 1 + (((k % 12) >> 2) << 8) + y)) }
            if f < 124 { let x = try u8(), y = try u8(), z = try u8(); return (s(f, (x << 4) + (y >> 4)), s(f >> 1, ((y & 15) << 8) + z)) }
            let x = try u16(), y = try u16()
            return (s(f, x), s(f >> 1, y))
        }
    }

    private static func put16(_ v: Int, _ o: inout [UInt8]) { o.append(UInt8((v >> 8) & 255)); o.append(UInt8(v & 255)) }
    private static func put32(_ v: Int, _ o: inout [UInt8]) { put16(v >> 16, &o); put16(v, &o) }

    private static func rebuild(_ d: [UInt8]) throws -> [UInt8] {
        var h = Reader(d: d, p: 4)
        let n = try h.u16()
        h.p = 12
        var dir: [String: (Int, Int)] = [:]
        for _ in 0..<n {
            var tag = ""
            for _ in 0..<4 { tag.unicodeScalars.append(Unicode.Scalar(UInt8(try h.u8()))) }
            _ = try h.u32()
            dir[tag] = (try h.u32(), try h.u32())
        }
        func part(_ t: String) throws -> [UInt8] {
            guard let e = dir[t], e.0 + e.1 <= d.count else { throw Bad() }
            return Array(d[e.0..<(e.0 + e.1)])
        }
        var out: [String: [UInt8]] = [:]
        // Подсказки растеризации (fpgm, prep, cvt) на Mac не используются и в MTX записаны отдельно — их не переносим
        for t in dir.keys where !["glyf", "loca", "cvt ", "fpgm", "prep", "hdmx", "VDMX", "DSIG"].contains(t) { out[t] = try part(t) }
        guard let g = dir["glyf"], let maxp = out["maxp"], maxp.count >= 6, var head = out["head"], head.count >= 54 else { throw Bad() }
        let glyphs = Int(maxp[4]) << 8 | Int(maxp[5])
        var r = Reader(d: d, p: g.0)
        var glyf: [UInt8] = [], loca: [UInt8] = []
        put32(0, &loca)
        for _ in 0..<glyphs {
            var nc = try r.i16()
            var box: [Int]?
            if nc == 0x7FFF { nc = try r.i16(); box = [try r.i16(), try r.i16(), try r.i16(), try r.i16()] }
            if nc < 0 {   // составная буква: ссылки на части переносятся как есть
                put16(-1, &glyf)
                for _ in 0..<4 { put16(try r.i16(), &glyf) }
                var more = true, code = false
                while more {
                    let f = try r.u16()
                    put16(f & ~0x100, &glyf)
                    let rest = 2 + (f & 1 != 0 ? 4 : 2) + (f & 8 != 0 ? 2 : (f & 0x40 != 0 ? 4 : (f & 0x80 != 0 ? 8 : 0)))
                    for _ in 0..<rest { glyf.append(UInt8(try r.u8())) }
                    if f & 0x100 != 0 { code = true }
                    more = f & 0x20 != 0
                }
                if code { _ = try r.packed(); _ = try r.packed() }
            } else if nc > 0 {
                var ends: [Int] = [], total = 0
                for c in 0..<nc { total += try r.packed() + (c == 0 ? 1 : 0); ends.append(total - 1) }
                guard total <= 65535 else { throw Bad() }
                var flags: [Int] = []
                for _ in 0..<total { flags.append(try r.u8()) }
                var dx: [Int] = [], dy: [Int] = [], x = 0, y = 0
                var x0 = Int.max, y0 = Int.max, x1 = Int.min, y1 = Int.min
                for f in flags {
                    let v = try r.delta(f & 127)
                    dx.append(v.0); dy.append(v.1)
                    x += v.0; y += v.1
                    x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                }
                _ = try r.packed(); _ = try r.packed()
                put16(nc, &glyf)
                for v in box ?? [x0, y0, x1, y1] { put16(v, &glyf) }
                for v in ends { put16(v, &glyf) }
                put16(0, &glyf)
                for f in flags { glyf.append(f & 128 != 0 ? 0 : 1) }
                for v in dx { put16(v, &glyf) }
                for v in dy { put16(v, &glyf) }
            }
            while glyf.count % 4 != 0 { glyf.append(0) }
            put32(glyf.count, &loca)
        }
        head[50] = 0; head[51] = 1   // длинные смещения в loca
        out["head"] = head; out["glyf"] = glyf; out["loca"] = loca

        let tags = out.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        var pow = 1, log = 0
        while pow * 2 <= tags.count { pow *= 2; log += 1 }
        var file: [UInt8] = [0, 1, 0, 0]
        put16(tags.count, &file); put16(pow * 16, &file); put16(log, &file); put16((tags.count - pow) * 16, &file)
        var body: [UInt8] = []
        let start = 12 + 16 * tags.count
        for t in tags {
            var b = out[t] ?? []
            let size = b.count
            while b.count % 4 != 0 { b.append(0) }
            var sum: UInt32 = 0
            for i in stride(from: 0, to: b.count, by: 4) { sum = sum &+ (UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])) }
            file.append(contentsOf: Array(t.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }))
            put32(Int(sum), &file); put32(start + body.count, &file); put32(size, &file)
            body.append(contentsOf: b)
        }
        return file + body
    }
}
