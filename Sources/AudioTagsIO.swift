import Foundation
import AppKit
import ImageIO

// MARK: - Чтение и запись тегов аудио: mp3 (ID3v2.3/2.4, ID3v1), FLAC, M4A (MP4), OGG (Vorbis и Opus)
// Всё собственным кодом, без внешних программ. Меняются только те поля, которые правил пользователь:
// остальные кадры, блоки и атомы файла сохраняются как были.

typealias Bytes = [UInt8]

enum ATField: String, CaseIterable {
    case title, artist, album, albumArtist, year, track, trackTotal, disc, discTotal, genre, composer, bpm, comment, lyrics
}

struct ATTags: Equatable {
    var v: [ATField: String] = [:]
    var cover: Data?
    subscript(f: ATField) -> String {
        get { v[f] ?? "" }
        set { v[f] = newValue.isEmpty ? nil : newValue }
    }
}

enum ATFormat { case mp3, flac, m4a, ogg
    static func of(_ url: URL) -> ATFormat? {
        switch url.pathExtension.lowercased() {
        case "mp3": return .mp3
        case "flac": return .flac
        case "m4a", "m4b", "m4p": return .m4a
        case "ogg", "oga", "opus": return .ogg
        default: return nil
        }
    }
    static let extensions: Set<String> = ["mp3", "flac", "m4a", "m4b", "m4p", "ogg", "oga", "opus"]
}

struct ATError: Error { let text: String; init(_ t: String) { text = t } }

struct ATOptions { var clearV1 = true; var cleanEmpty = true; var keepDate = true }

// MARK: помощники для байтов

private func be32(_ b: Bytes, _ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
private func le32(_ b: Bytes, _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
private func be16(_ b: Bytes, _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
private func put32be(_ v: Int) -> Bytes { [UInt8((v >> 24) & 255), UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)] }
private func put32le(_ v: Int) -> Bytes { [UInt8(v & 255), UInt8((v >> 8) & 255), UInt8((v >> 16) & 255), UInt8((v >> 24) & 255)] }
private func syncsafe(_ b: Bytes, _ i: Int) -> Int { Int(b[i] & 0x7f) << 21 | Int(b[i + 1] & 0x7f) << 14 | Int(b[i + 2] & 0x7f) << 7 | Int(b[i + 3] & 0x7f) }
private func putSyncsafe(_ v: Int) -> Bytes { [UInt8((v >> 21) & 0x7f), UInt8((v >> 14) & 0x7f), UInt8((v >> 7) & 0x7f), UInt8(v & 0x7f)] }
private func ascii(_ b: ArraySlice<UInt8>) -> String { String(bytes: b, encoding: .isoLatin1) ?? "" }
private func latin(_ s: String) -> Bytes { Bytes(s.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }) }

private func readExact(_ fh: FileHandle, _ n: Int) -> Bytes? {
    guard n >= 0 else { return nil }
    if n == 0 { return [] }
    guard let d = try? fh.read(upToCount: n), d.count == n else { return nil }
    return Bytes(d)
}

private func fileSize(_ fh: FileHandle) -> UInt64 { (try? fh.seekToEnd()) ?? 0 }

/// Копирует [from, to) из одного файла в другой кусками по 4 МБ
private func copyRange(_ src: FileHandle, from: UInt64, to: UInt64?, into dst: FileHandle) throws {
    try src.seek(toOffset: from)
    var left = to.map { Int64($0) - Int64(from) }
    while true {
        let want = left.map { Int(min($0, 4 << 20)) } ?? (4 << 20)
        if want <= 0 { break }
        guard let d = try src.read(upToCount: want), !d.isEmpty else { break }
        try dst.write(contentsOf: d)
        if let l = left { left = l - Int64(d.count) }
    }
}

func atImageInfo(_ data: Data) -> (w: Int, h: Int, mime: String) {
    var mime = "image/jpeg"
    if data.count > 8, data[data.startIndex] == 0x89, data[data.startIndex + 1] == 0x50 { mime = "image/png" }
    else if data.count > 3, data[data.startIndex] == 0x47, data[data.startIndex + 1] == 0x49 { mime = "image/gif" }
    var w = 0, h = 0
    if let src = CGImageSourceCreateWithData(data as CFData, nil),
       let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
        w = (p[kCGImagePropertyPixelWidth] as? Int) ?? 0
        h = (p[kCGImagePropertyPixelHeight] as? Int) ?? 0
    }
    return (w, h, mime)
}

// MARK: - Жанры ID3v1

private let id3Genres: [String] = ["Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal", "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk", "Fusion", "Trance", "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise", "AlternRock", "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic", "Darkwave", "Techno-Industrial", "Electronic", "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta", "Top 40", "Christian Rap", "Pop/Funk", "Jungle", "Native American", "Cabaret", "New Wave", "Psychadelic", "Rave", "Showtunes", "Trailer", "Lo-Fi", "Tribal", "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock"]

private func genreName(_ s: String) -> String {
    var t = s.trimmingCharacters(in: .whitespaces)
    if t.hasPrefix("("), let close = t.firstIndex(of: ")") {
        let num = t[t.index(after: t.startIndex)..<close]
        let rest = String(t[t.index(after: close)...])
        if rest.isEmpty, let n = Int(num), n >= 0, n < id3Genres.count { return id3Genres[n] }
        if !rest.isEmpty { t = rest }
    } else if let n = Int(t), n >= 0, n < id3Genres.count { return id3Genres[n] }
    return t
}

// MARK: - Комментарии Vorbis (FLAC, OGG)

struct VComments {
    var vendor = ""
    var items: [(String, String)] = []

    static func parse(_ b: Bytes, at start: Int) -> VComments? {
        var i = start
        guard i + 4 <= b.count else { return nil }
        let vl = le32(b, i); i += 4
        guard vl >= 0, i + vl + 4 <= b.count else { return nil }
        var vc = VComments()
        vc.vendor = String(decoding: b[i..<i + vl], as: UTF8.self); i += vl
        let n = le32(b, i); i += 4
        for _ in 0..<max(0, min(n, 100_000)) {
            guard i + 4 <= b.count else { break }
            let l = le32(b, i); i += 4
            guard l >= 0, i + l <= b.count else { break }
            let s = String(decoding: b[i..<i + l], as: UTF8.self); i += l
            if let eq = s.firstIndex(of: "=") { vc.items.append((String(s[..<eq]), String(s[s.index(after: eq)...]))) }
        }
        return vc
    }

    func serialize() -> Bytes {
        var o = Bytes()
        let v = Bytes(vendor.utf8)
        o += put32le(v.count) + v + put32le(items.count)
        for (k, val) in items { let e = Bytes("\(k)=\(val)".utf8); o += put32le(e.count) + e }
        return o
    }

    func value(_ keys: [String]) -> String? {
        for k in keys { if let x = items.first(where: { $0.0.uppercased() == k }) { return x.1 } }
        return nil
    }

    private static let map: [(ATField, [String])] = [
        (.title, ["TITLE"]), (.artist, ["ARTIST"]), (.album, ["ALBUM"]), (.albumArtist, ["ALBUMARTIST"]),
        (.year, ["DATE", "YEAR"]), (.genre, ["GENRE"]), (.composer, ["COMPOSER"]), (.bpm, ["BPM"]),
        (.comment, ["COMMENT", "DESCRIPTION"]), (.lyrics, ["LYRICS", "UNSYNCEDLYRICS"])
    ]

    func toTags() -> ATTags {
        var t = ATTags()
        for (f, keys) in VComments.map { if let v = value(keys) { t[f] = f == .year ? yearOf(v) : v } }
        if let tr = value(["TRACKNUMBER"]) {
            let p = tr.split(separator: "/")
            t[.track] = p.first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            if p.count > 1 { t[.trackTotal] = String(p[1]).trimmingCharacters(in: .whitespaces) }
        }
        if let n = value(["TRACKTOTAL", "TOTALTRACKS"]) { t[.trackTotal] = n }
        if let d = value(["DISCNUMBER"]) {
            let p = d.split(separator: "/")
            t[.disc] = p.first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            if p.count > 1 { t[.discTotal] = String(p[1]).trimmingCharacters(in: .whitespaces) }
        }
        if let n = value(["DISCTOTAL", "TOTALDISCS"]) { t[.discTotal] = n }
        return t
    }

    /// Меняет только поля, отличающиеся от исходных
    mutating func apply(_ new: ATTags, _ old: ATTags) {
        func set(_ keys: [String], _ val: String) {
            items.removeAll { keys.contains($0.0.uppercased()) }
            if !val.isEmpty { items.append((keys[0], val)) }
        }
        for (f, keys) in VComments.map where new[f] != old[f] { set(keys, new[f]) }
        if new[.track] != old[.track] || new[.trackTotal] != old[.trackTotal] {
            set(["TRACKNUMBER"], new[.track]); set(["TRACKTOTAL", "TOTALTRACKS"], new[.trackTotal])
        }
        if new[.disc] != old[.disc] || new[.discTotal] != old[.discTotal] {
            set(["DISCNUMBER"], new[.disc]); set(["DISCTOTAL", "TOTALDISCS"], new[.discTotal])
        }
    }
}

private func yearOf(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespaces)
    if t.count >= 4, t.prefix(4).allSatisfy({ $0.isNumber }) { return String(t.prefix(4)) }
    return t
}

/// Блок изображения FLAC / METADATA_BLOCK_PICTURE
private func parsePicture(_ b: Bytes) -> (type: Int, data: Data)? {
    var i = 0
    guard b.count >= 32 else { return nil }
    let type = be32(b, i); i += 4
    let ml = be32(b, i); i += 4 + ml
    guard i + 4 <= b.count else { return nil }
    let dl = be32(b, i); i += 4 + dl
    guard i + 20 <= b.count else { return nil }
    i += 16
    let len = be32(b, i); i += 4
    guard len >= 0, i + len <= b.count else { return nil }
    return (type, Data(b[i..<i + len]))
}

private func buildPicture(_ data: Data) -> Bytes {
    let info = atImageInfo(data)
    var o = put32be(3)
    let m = Bytes(info.mime.utf8)
    o += put32be(m.count) + m + put32be(0)
    o += put32be(info.w) + put32be(info.h) + put32be(24) + put32be(0)
    o += put32be(data.count) + Bytes(data)
    return o
}

private func bestCover(_ pics: [(type: Int, data: Data)]) -> Data? {
    (pics.first { $0.type == 3 } ?? pics.first)?.data
}

// MARK: - ID3 (mp3)

enum ATID3 {
    struct Frame { var id: String; var data: Bytes }

    struct Tag {
        var version = 3
        var frames: [Frame] = []
        var total = 0               // сколько байт файла занимает тег (с заголовком, дополнением и подвалом)
    }

    static let v22: [String: String] = ["TT2": "TIT2", "TP1": "TPE1", "TAL": "TALB", "TP2": "TPE2", "TYE": "TYER", "TRK": "TRCK", "TPA": "TPOS",
                                        "TCO": "TCON", "TCM": "TCOM", "TBP": "TBPM", "COM": "COMM", "ULT": "USLT", "PIC": "APIC"]
    static let only24: Set<String> = ["TDEN", "TDOR", "TDRL", "TDTG", "TIPL", "TMCL", "TMOO", "TPRO", "TSOA", "TSOP", "TSOT", "TSST", "TSOC", "ASPI", "EQU2", "RVA2", "SEEK", "SIGN"]

    static func removeUnsync(_ b: Bytes) -> Bytes {
        var o = Bytes(); o.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            o.append(b[i])
            if b[i] == 0xFF, i + 1 < b.count, b[i + 1] == 0 { i += 1 }
            i += 1
        }
        return o
    }

    static func parse(_ fh: FileHandle) -> Tag? {
        try? fh.seek(toOffset: 0)
        guard let h = readExact(fh, 10), h[0] == 0x49, h[1] == 0x44, h[2] == 0x33, (2...4).contains(Int(h[3])) else { return nil }
        let ver = Int(h[3]), flags = h[5]
        let size = syncsafe(h, 6)
        guard size < 64 << 20, var body = readExact(fh, size) else { return nil }
        var tag = Tag()
        tag.version = ver
        tag.total = 10 + size + ((ver == 4 && flags & 0x10 != 0) ? 10 : 0)
        if flags & 0x80 != 0 && ver < 4 { body = removeUnsync(body) }
        var i = 0
        if flags & 0x40 != 0, body.count >= 4 {
            i = ver == 4 ? syncsafe(body, 0) : 4 + be32(body, 0)
            if i > body.count { i = 0 }
        }
        let idLen = ver == 2 ? 3 : 4, hdr = ver == 2 ? 6 : 10
        while i + hdr <= body.count {
            if body[i] == 0 { break }
            var id = ascii(body[i..<i + idLen])
            var sz: Int, fl = 0
            if ver == 2 { sz = Int(body[i + 3]) << 16 | Int(body[i + 4]) << 8 | Int(body[i + 5]) }
            else {
                sz = ver == 4 ? syncsafe(body, i + 4) : be32(body, i + 4)
                fl = be16(body, i + 8)
            }
            let s = i + hdr
            guard sz >= 0, s + sz <= body.count else { break }
            var data = Bytes(body[s..<s + sz])
            i = s + sz
            if ver == 3, fl & 0x00C0 != 0 { continue }            // сжатие или шифрование
            if ver == 4 {
                if fl & 0x000C != 0 { continue }
                if fl & 0x0001 != 0, data.count >= 4 { data.removeFirst(4) }
                if fl & 0x0002 != 0 { data = removeUnsync(data) }
            }
            if ver == 2 {
                guard let nid = v22[id] else { continue }
                if id == "PIC", data.count > 6 {
                    let fmt = ascii(data[1..<4]).uppercased()
                    let mime = fmt == "PNG" ? "image/png" : "image/jpeg"
                    var j = 5
                    let enc = Int(data[0])
                    // описание до терминатора
                    if enc == 1 || enc == 2 { while j + 1 < data.count && !(data[j] == 0 && data[j + 1] == 0) { j += 2 }; j += 2 }
                    else { while j < data.count && data[j] != 0 { j += 1 }; j += 1 }
                    guard j <= data.count else { continue }
                    var nd: Bytes = [0]
                    nd += latin(mime)
                    nd += [0, data[4], 0]
                    nd += Bytes(data[j...])
                    data = nd
                }
                id = nid
            }
            tag.frames.append(Frame(id: id, data: data))
        }
        return tag
    }

    // тексты

    static func decode(_ b: ArraySlice<UInt8>, _ enc: Int) -> String {
        var d = Data(b)
        switch enc {
        case 1, 2:
            var le = false
            var be = enc == 2
            if d.count >= 2, d[d.startIndex] == 0xFF, d[d.startIndex + 1] == 0xFE { le = true; d = d.dropFirst(2) }
            else if d.count >= 2, d[d.startIndex] == 0xFE, d[d.startIndex + 1] == 0xFF { be = true; d = d.dropFirst(2) }
            else if enc == 1 { le = true }
            return String(data: d, encoding: le ? .utf16LittleEndian : (be ? .utf16BigEndian : .utf16LittleEndian)) ?? ""
        case 3: return String(decoding: d, as: UTF8.self)
        default: return String(data: d, encoding: .isoLatin1) ?? ""
        }
    }

    /// Делит байты по нулевому терминатору в соответствии с кодировкой
    static func split(_ b: ArraySlice<UInt8>, _ enc: Int) -> [ArraySlice<UInt8>] {
        var parts: [ArraySlice<UInt8>] = []
        var s = b.startIndex, i = b.startIndex
        if enc == 1 || enc == 2 {
            while i + 1 < b.endIndex {
                if b[i] == 0 && b[i + 1] == 0 && (i - b.startIndex) % 2 == 0 { parts.append(b[s..<i]); i += 2; s = i } else { i += 1 }
            }
        } else {
            while i < b.endIndex { if b[i] == 0 { parts.append(b[s..<i]); i += 1; s = i } else { i += 1 } }
        }
        if s < b.endIndex { parts.append(b[s..<b.endIndex]) }
        return parts
    }

    static func text(_ f: Frame) -> String {
        guard f.data.count > 1 else { return "" }
        let enc = Int(f.data[0])
        return split(f.data[1...], enc).map { decode($0, enc) }.filter { !$0.isEmpty }.joined(separator: "; ")
    }

    /// COMM и USLT: кодировка, язык, описание, текст
    static func commText(_ f: Frame) -> (desc: String, text: String)? {
        guard f.data.count > 4 else { return nil }
        let enc = Int(f.data[0])
        let rest = f.data[4...]
        var i = rest.startIndex
        if enc == 1 || enc == 2 { while i + 1 < rest.endIndex && !(rest[i] == 0 && rest[i + 1] == 0) { i += 2 }; i += 2 }
        else { while i < rest.endIndex && rest[i] != 0 { i += 1 }; i += 1 }
        let descEnd = min(i, rest.endIndex)
        let desc = decode(rest[rest.startIndex..<max(rest.startIndex, descEnd - (enc == 1 || enc == 2 ? 2 : 1))], enc)
        var body = Bytes(rest[descEnd...])
        while let l = body.last, l == 0 { body.removeLast() }
        return (desc, decode(body[...], enc))
    }

    static func picture(_ f: Frame) -> (type: Int, data: Data)? {
        guard f.data.count > 4 else { return nil }
        let enc = Int(f.data[0])
        var i = 1
        while i < f.data.count && f.data[i] != 0 { i += 1 }
        i += 1
        guard i < f.data.count else { return nil }
        let type = Int(f.data[i]); i += 1
        if enc == 1 || enc == 2 { while i + 1 < f.data.count && !(f.data[i] == 0 && f.data[i + 1] == 0) { i += 2 }; i += 2 }
        else { while i < f.data.count && f.data[i] != 0 { i += 1 }; i += 1 }
        guard i <= f.data.count else { return nil }
        return (type, Data(f.data[i...]))
    }

    static func toTags(_ tag: Tag) -> ATTags {
        var t = ATTags()
        func first(_ id: String) -> Frame? { tag.frames.first { $0.id == id } }
        func set(_ f: ATField, _ id: String) { if let fr = first(id) { t[f] = text(fr) } }
        set(.title, "TIT2"); set(.artist, "TPE1"); set(.album, "TALB"); set(.albumArtist, "TPE2")
        set(.composer, "TCOM"); set(.bpm, "TBPM")
        if let y = first("TYER") ?? first("TDRC") { t[.year] = yearOf(text(y)) }
        if let g = first("TCON") { t[.genre] = genreName(text(g)) }
        for (id, a, b) in [("TRCK", ATField.track, ATField.trackTotal), ("TPOS", .disc, .discTotal)] {
            if let fr = first(id) {
                let p = text(fr).split(separator: "/")
                if let x = p.first { t[a] = String(x).trimmingCharacters(in: .whitespaces) }
                if p.count > 1 { t[b] = String(p[1]).trimmingCharacters(in: .whitespaces) }
            }
        }
        let comms = tag.frames.filter { $0.id == "COMM" }.compactMap { commText($0) }
        if let c = comms.first(where: { $0.desc.isEmpty }) ?? comms.first(where: { !$0.desc.lowercased().hasPrefix("itun") }) { t[.comment] = c.text }
        if let u = tag.frames.filter({ $0.id == "USLT" }).compactMap({ commText($0) }).first { t[.lyrics] = u.text }
        t.cover = bestCover(tag.frames.filter { $0.id == "APIC" }.compactMap { picture($0) })
        return t
    }

    static func readV1(_ fh: FileHandle) -> ATTags? {
        let size = fileSize(fh)
        guard size >= 128, (try? fh.seek(toOffset: size - 128)) != nil, let b = readExact(fh, 128),
              b[0] == 0x54, b[1] == 0x41, b[2] == 0x47 else { return nil }
        func s(_ r: Range<Int>) -> String {
            var x = Bytes(b[r])
            if let z = x.firstIndex(of: 0) { x = Bytes(x[..<z]) }
            return (String(bytes: x, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespaces)
        }
        var t = ATTags()
        t[.title] = s(3..<33); t[.artist] = s(33..<63); t[.album] = s(63..<93); t[.year] = s(93..<97)
        t[.comment] = s(97..<127)
        if b[125] == 0, b[126] != 0 { t[.track] = String(b[126]) }
        if Int(b[127]) < id3Genres.count { t[.genre] = id3Genres[Int(b[127])] }
        return t
    }

    static func read(_ url: URL) throws -> ATTags {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        if let tag = parse(fh) { return toTags(tag) }
        return readV1(fh) ?? ATTags()
    }

    // запись

    static func ascii7(_ s: String) -> Bool { s.unicodeScalars.allSatisfy { $0.value < 0x80 } }

    static func encodeText(_ s: String) -> (enc: UInt8, bytes: Bytes) {
        if ascii7(s) { return (0, latin(s)) }
        return (1, [0xFF, 0xFE] + Bytes(s.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }))
    }

    static func textFrame(_ id: String, _ s: String) -> Frame {
        let e = encodeText(s)
        return Frame(id: id, data: [e.enc] + e.bytes)
    }

    static func commFrame(_ id: String, _ s: String) -> Frame {
        let e = encodeText(s)
        let desc: Bytes = e.enc == 1 ? [0xFF, 0xFE, 0, 0] : [0]
        return Frame(id: id, data: [e.enc] + latin("XXX") + desc + e.bytes)
    }

    static func apicFrame(_ data: Data) -> Frame {
        let info = atImageInfo(data)
        return Frame(id: "APIC", data: [0] + latin(info.mime) + [0, 3, 0] + Bytes(data))
    }

    /// Текстовые кадры в UTF-8 (из ID3v2.4) переводим в UTF-16 для v2.3
    static func downgrade(_ f: Frame) -> Frame? {
        if only24.contains(f.id) { return nil }
        guard f.id.hasPrefix("T"), f.data.count > 1, f.data[0] == 3 else {
            if f.id == "COMM" || f.id == "USLT", f.data.count > 4, f.data[0] == 3, let c = commText(f) {
                func w(_ x: String) -> Bytes { [0xFF, 0xFE] + Bytes(x.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }) }
                return Frame(id: f.id, data: [1] + Bytes(f.data[1..<4]) + w(c.desc) + [0, 0] + w(c.text))
            }
            return f
        }
        let body = Bytes(f.data[1...])
        func u16(_ s: String) -> Bytes { [0xFF, 0xFE] + Bytes(s.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }) }
        if f.id == "TXXX" {
            let parts = body.split(separator: 0, maxSplits: 1, omittingEmptySubsequences: false)
            let desc = String(decoding: parts.first ?? [], as: UTF8.self)
            let val = parts.count > 1 ? String(decoding: parts[1], as: UTF8.self) : ""
            return Frame(id: f.id, data: [1] + u16(desc) + [0, 0] + u16(val))
        }
        return Frame(id: f.id, data: [1] + u16(String(decoding: body, as: UTF8.self)))
    }

    static func isEmptyText(_ f: Frame) -> Bool { f.id.hasPrefix("T") && f.id != "TXXX" && text(f).isEmpty }

    static func buildTag(_ frames: [Frame], padding: Int) -> Bytes {
        var body = Bytes()
        for f in frames {
            body += latin(f.id) + put32be(f.data.count) + [0, 0] + f.data
        }
        body += Bytes(repeating: 0, count: padding)
        return [0x49, 0x44, 0x33, 3, 0, 0] + putSyncsafe(body.count) + body
    }

    static func write(_ url: URL, new: ATTags, old: ATTags, opt: ATOptions) throws {
        let fh = try FileHandle(forUpdating: url)
        defer { try? fh.close() }
        let existing = parse(fh)
        var frames: [Frame] = (existing?.frames ?? []).compactMap { existing?.version == 4 ? downgrade($0) : $0 }
        if opt.cleanEmpty { frames.removeAll { isEmptyText($0) } }

        func replace(_ ids: [String], _ make: [Frame]) { frames.removeAll { ids.contains($0.id) }; frames += make }
        func changed(_ fs: ATField...) -> Bool { fs.contains { new[$0] != old[$0] } }
        func one(_ f: ATField, _ id: String) { if changed(f) { replace([id], new[f].isEmpty ? [] : [textFrame(id, new[f])]) } }
        one(.title, "TIT2"); one(.artist, "TPE1"); one(.album, "TALB"); one(.albumArtist, "TPE2")
        one(.composer, "TCOM"); one(.bpm, "TBPM"); one(.genre, "TCON")
        if changed(.year) { replace(["TYER", "TDRC"], new[.year].isEmpty ? [] : [textFrame("TYER", new[.year])]) }
        if changed(.track, .trackTotal) {
            let s = new[.track].isEmpty ? "" : (new[.trackTotal].isEmpty ? new[.track] : new[.track] + "/" + new[.trackTotal])
            replace(["TRCK"], s.isEmpty ? [] : [textFrame("TRCK", s)])
        }
        if changed(.disc, .discTotal) {
            let s = new[.disc].isEmpty ? "" : (new[.discTotal].isEmpty ? new[.disc] : new[.disc] + "/" + new[.discTotal])
            replace(["TPOS"], s.isEmpty ? [] : [textFrame("TPOS", s)])
        }
        if changed(.comment) {
            frames.removeAll { $0.id == "COMM" && (commText($0)?.desc.isEmpty ?? true) }
            if !new[.comment].isEmpty { frames.append(commFrame("COMM", new[.comment])) }
        }
        if changed(.lyrics) {
            frames.removeAll { $0.id == "USLT" && (commText($0)?.desc.isEmpty ?? true) }
            if !new[.lyrics].isEmpty { frames.append(commFrame("USLT", new[.lyrics])) }
        }
        if new.cover != old.cover { replace(["APIC"], new.cover.map { [apicFrame($0)] } ?? []) }

        let oldTotal = existing?.total ?? 0
        let size = fileSize(fh)
        // ID3v1 в конце файла
        var end = size
        if opt.clearV1, size >= 128, (try? fh.seek(toOffset: size - 128)) != nil, let t = readExact(fh, 3), t == [0x54, 0x41, 0x47] { end = size - 128 }

        let bare = buildTag(frames, padding: 0)
        if existing != nil, bare.count <= oldTotal, oldTotal - bare.count >= 0 {
            // помещается в старое место вместе с дополнением: переписываем только начало
            var tag = buildTag(frames, padding: oldTotal - bare.count)
            if tag.count != oldTotal { tag = bare }
            if tag.count == oldTotal {
                try fh.seek(toOffset: 0)
                try fh.write(contentsOf: Data(tag))
                if end != size { try fh.truncate(atOffset: end) }
                return
            }
        }
        // не помещается: переписываем файл с дополнением 2 КБ
        let tag = buildTag(frames, padding: 2048)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp\(UUID().uuidString.prefix(6))")
        guard FileManager.default.createFile(atPath: tmp.path, contents: nil), let out = try? FileHandle(forWritingTo: tmp) else { throw ATError("Не удалось создать временный файл") }
        do {
            try out.write(contentsOf: Data(tag))
            try copyRange(fh, from: UInt64(oldTotal), to: end, into: out)
            try out.close()
            try fh.close()
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}

// MARK: - FLAC

enum ATFlac {
    struct Block { var type: Int; var data: Bytes }

    static func readBlocks(_ fh: FileHandle) -> (blocks: [Block], audioStart: UInt64)? {
        try? fh.seek(toOffset: 0)
        guard let m = readExact(fh, 4), m == [0x66, 0x4C, 0x61, 0x43] else { return nil }
        var blocks: [Block] = []
        while true {
            guard let h = readExact(fh, 4) else { return nil }
            let last = h[0] & 0x80 != 0, type = Int(h[0] & 0x7F)
            let len = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            guard let d = readExact(fh, len) else { return nil }
            blocks.append(Block(type: type, data: d))
            if last { break }
        }
        return (blocks, (try? fh.offset()) ?? 0)
    }

    static func read(_ url: URL) throws -> ATTags {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        guard let r = readBlocks(fh) else { throw ATError("Это не файл FLAC или он повреждён") }
        var t = ATTags()
        if let vb = r.blocks.first(where: { $0.type == 4 }), let vc = VComments.parse(vb.data, at: 0) { t = vc.toTags() }
        t.cover = bestCover(r.blocks.filter { $0.type == 6 }.compactMap { parsePicture($0.data) })
        return t
    }

    static func write(_ url: URL, new: ATTags, old: ATTags) throws {
        let fh = try FileHandle(forUpdating: url)
        defer { try? fh.close() }
        guard let r = readBlocks(fh) else { throw ATError("Это не файл FLAC или он повреждён") }
        var vc = VComments(vendor: "StartForMac", items: [])
        if let vb = r.blocks.first(where: { $0.type == 4 }), let p = VComments.parse(vb.data, at: 0) { vc = p }
        vc.apply(new, old)
        var blocks = r.blocks.filter { $0.type != 4 && $0.type != 1 }
        if new.cover != old.cover {
            blocks.removeAll { $0.type == 6 }
            if let c = new.cover { blocks.append(Block(type: 6, data: buildPicture(c))) }
        }
        blocks.append(Block(type: 4, data: vc.serialize()))
        // STREAMINFO обязан идти первым
        blocks = blocks.filter { $0.type == 0 } + blocks.filter { $0.type != 0 }
        let content = blocks.reduce(0) { $0 + 4 + $1.data.count }
        let oldMeta = Int(r.audioStart) - 4
        var pad = 0
        var inPlace = false
        if content == oldMeta { inPlace = true }
        else if content + 4 <= oldMeta { pad = oldMeta - content - 4; inPlace = true }
        else { pad = 8192 }
        func serialize() -> Bytes {
            var o: Bytes = [0x66, 0x4C, 0x61, 0x43]
            var all = blocks
            let usePad = inPlace ? (content != oldMeta) : true
            if usePad { all.append(Block(type: 1, data: Bytes(repeating: 0, count: pad))) }
            for (i, b) in all.enumerated() {
                let l = b.data.count
                o += [UInt8(b.type) | (i == all.count - 1 ? 0x80 : 0), UInt8((l >> 16) & 255), UInt8((l >> 8) & 255), UInt8(l & 255)] + b.data
            }
            return o
        }
        let head = serialize()
        if inPlace {
            try fh.seek(toOffset: 0)
            try fh.write(contentsOf: Data(head))
            return
        }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp\(UUID().uuidString.prefix(6))")
        guard FileManager.default.createFile(atPath: tmp.path, contents: nil), let out = try? FileHandle(forWritingTo: tmp) else { throw ATError("Не удалось создать временный файл") }
        do {
            try out.write(contentsOf: Data(head))
            try copyRange(fh, from: r.audioStart, to: nil, into: out)
            try out.close()
            try fh.close()
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}

// MARK: - OGG (Vorbis, Opus)

enum ATOgg {
    struct Page { var raw: Bytes; var hdrType: UInt8; var granule: UInt64; var serial: UInt32; var seq: UInt32; var segs: Bytes
        var bodyStart: Int { 27 + segs.count } }

    static let crcTable: [UInt32] = (0..<256).map { i in
        var r = UInt32(i) << 24
        for _ in 0..<8 { r = (r & 0x80000000) != 0 ? (r << 1) ^ 0x04C11DB7 : (r << 1) }
        return r
    }

    static func crc(_ b: Bytes) -> UInt32 {
        var c: UInt32 = 0
        for x in b { c = (c << 8) ^ crcTable[Int((c >> 24) ^ UInt32(x))] }
        return c
    }

    static func readPage(_ fh: FileHandle) -> Page? {
        guard let h = readExact(fh, 27), h[0] == 0x4F, h[1] == 0x67, h[2] == 0x67, h[3] == 0x53 else { return nil }
        let n = Int(h[26])
        guard let segs = readExact(fh, n) else { return nil }
        let body = segs.reduce(0) { $0 + Int($1) }
        guard let b = readExact(fh, body) else { return nil }
        let g = (0..<8).reduce(UInt64(0)) { $0 | UInt64(h[6 + $1]) << UInt64(8 * $1) }
        return Page(raw: h + segs + b, hdrType: h[5], granule: g, serial: UInt32(le32(h, 14) & 0xFFFFFFFF), seq: UInt32(le32(h, 18) & 0xFFFFFFFF), segs: segs)
    }

    struct Headers { var packets: [Bytes]; var pageCount: Int; var firstPage: Bytes; var audioStart: UInt64; var opus: Bool }

    static func readHeaders(_ fh: FileHandle) -> Headers? {
        try? fh.seek(toOffset: 0)
        var packets: [Bytes] = []
        var cur = Bytes()
        var pages = 0
        var first = Bytes()
        var need = 0
        var opus = false
        while true {
            guard let p = readPage(fh) else { return nil }
            pages += 1
            if pages == 1 { first = p.raw }
            var off = p.bodyStart
            for (si, s) in p.segs.enumerated() {
                cur += p.raw[off..<off + Int(s)]
                off += Int(s)
                if s < 255 {
                    packets.append(cur); cur = []
                    if packets.count == 1 {
                        if cur.isEmpty, packets[0].starts(with: [0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73]) { need = 3 }
                        else if packets[0].starts(with: Bytes("OpusHead".utf8)) { need = 2; opus = true }
                        else { return nil }
                    }
                    if packets.count == need {
                        guard si == p.segs.count - 1 else { return nil }           // звук не должен начинаться на странице с заголовками
                        return Headers(packets: packets, pageCount: pages, firstPage: first, audioStart: (try? fh.offset()) ?? 0, opus: opus)
                    }
                }
            }
            if pages > 400 { return nil }
        }
    }

    static func read(_ url: URL) throws -> ATTags {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        guard let h = readHeaders(fh) else { throw ATError("Формат OGG не поддерживается или файл повреждён") }
        let c = h.packets[1]
        let start = h.opus ? 8 : 7
        guard c.count > start, let vc = VComments.parse(c, at: start) else { throw ATError("Не удалось прочитать теги") }
        var t = vc.toTags()
        let pics = vc.items.filter { $0.0.uppercased() == "METADATA_BLOCK_PICTURE" }.compactMap { Data(base64Encoded: $0.1) }.compactMap { parsePicture(Bytes($0)) }
        t.cover = bestCover(pics)
        return t
    }

    static func lace(_ packets: [Bytes]) -> [(segs: Bytes, body: Bytes, completes: Bool, continued: Bool)] {
        var pages: [(segs: Bytes, body: Bytes, completes: Bool, continued: Bool)] = []
        var segs = Bytes(), body = Bytes()
        var continued = false
        var completes = false
        var mid = false
        func flush(_ cont: Bool) {
            pages.append((segs: segs, body: body, completes: completes, continued: continued))
            segs = []; body = []; completes = false; continued = cont
        }
        for p in packets {
            var pos = 0
            var l = p.count
            mid = false
            while true {
                if segs.count == 255 { flush(mid) }
                let n = min(255, l)
                segs.append(UInt8(n)); body += p[pos..<pos + n]
                pos += n; l -= n
                if n < 255 { completes = true; mid = false; break }
                mid = true
                if l == 0 {
                    if segs.count == 255 { flush(true) }
                    segs.append(0); completes = true; mid = false; break
                }
            }
        }
        if !segs.isEmpty { flush(false) }
        return pages
    }

    static func makePage(segs: Bytes, body: Bytes, hdrType: UInt8, granule: UInt64, serial: UInt32, seq: UInt32) -> Bytes {
        var h: Bytes = [0x4F, 0x67, 0x67, 0x53, 0, hdrType]
        for i in 0..<8 { h.append(UInt8((granule >> UInt64(8 * i)) & 255)) }
        h += put32le(Int(serial))
        h += put32le(Int(seq))
        h += [0, 0, 0, 0]
        h.append(UInt8(segs.count))
        h += segs
        var page = h + body
        let c = crc(page)
        for i in 0..<4 { page[22 + i] = UInt8((c >> UInt32(8 * i)) & 255) }
        return page
    }

    static func write(_ url: URL, new: ATTags, old: ATTags) throws {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        guard let h = readHeaders(fh) else { throw ATError("Формат OGG не поддерживается или файл повреждён") }
        let start = h.opus ? 8 : 7
        guard let vc0 = VComments.parse(h.packets[1], at: start) else { throw ATError("Не удалось прочитать теги") }
        var vc = vc0
        vc.apply(new, old)
        if new.cover != old.cover {
            vc.items.removeAll { $0.0.uppercased() == "METADATA_BLOCK_PICTURE" }
            if let c = new.cover { vc.items.append(("METADATA_BLOCK_PICTURE", Data(buildPicture(c)).base64EncodedString())) }
        }
        var comment: Bytes = h.opus ? Bytes("OpusTags".utf8) : [0x03] + Bytes("vorbis".utf8)
        comment += vc.serialize()
        if !h.opus { comment.append(1) }
        var packets = [comment]
        if !h.opus { packets.append(h.packets[2]) }
        let serial = UInt32(le32(h.firstPage, 14) & 0xFFFFFFFF)
        var seq: UInt32 = 1
        var headerPages = Bytes()
        for p in lace(packets) {
            let type: UInt8 = p.continued ? 1 : 0
            let g: UInt64 = p.completes ? 0 : UInt64.max
            headerPages += makePage(segs: p.segs, body: p.body, hdrType: type, granule: g, serial: serial, seq: seq)
            seq += 1
        }
        let delta = Int(seq) - h.pageCount           // на сколько сдвигаются номера страниц со звуком

        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp\(UUID().uuidString.prefix(6))")
        guard FileManager.default.createFile(atPath: tmp.path, contents: nil), let out = try? FileHandle(forWritingTo: tmp) else { throw ATError("Не удалось создать временный файл") }
        do {
            try out.write(contentsOf: Data(h.firstPage + headerPages))
            try fh.seek(toOffset: h.audioStart)
            if delta == 0 {
                try copyRange(fh, from: h.audioStart, to: nil, into: out)
            } else {
                var buf = Bytes()
                while let p = readPage(fh) {
                    var raw = p.raw
                    let s = UInt32(truncatingIfNeeded: Int(p.seq) + delta)
                    let sb = put32le(Int(s))
                    for i in 0..<4 { raw[18 + i] = sb[i]; raw[22 + i] = 0 }
                    let c = crc(raw)
                    for i in 0..<4 { raw[22 + i] = UInt8((c >> UInt32(8 * i)) & 255) }
                    buf += raw
                    if buf.count > 1 << 20 { try out.write(contentsOf: Data(buf)); buf = [] }
                }
                if !buf.isEmpty { try out.write(contentsOf: Data(buf)) }
            }
            try out.close()
            try fh.close()
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}

// MARK: - M4A / MP4

enum ATMP4 {
    struct Box { var type: String; var start: Int; var end: Int; var hdr: Int }

    static func boxes(_ b: Bytes, _ from: Int, _ to: Int) -> [Box] {
        var o: [Box] = []
        var i = from
        while i + 8 <= to {
            var size = be32(b, i)
            let type = String(bytes: b[i + 4..<i + 8], encoding: .isoLatin1) ?? ""
            var hdr = 8
            if size == 1 {
                guard i + 16 <= to else { break }
                size = Int(truncatingIfNeeded: (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(b[i + 8 + $1]) })
                hdr = 16
            } else if size == 0 { size = to - i }
            guard size >= hdr, i + size <= to else { break }
            o.append(Box(type: type, start: i, end: i + size, hdr: hdr))
            i += size
        }
        return o
    }

    static func box(_ type: String, _ payload: Bytes) -> Bytes {
        put32be(payload.count + 8) + latin(type) + payload
    }

    static func dataAtom(_ flags: Int, _ payload: Bytes) -> Bytes {
        box("data", put32be(flags) + [0, 0, 0, 0] + payload)
    }

    struct Top { var type: String; var offset: UInt64; var size: UInt64 }

    static func scan(_ fh: FileHandle) -> [Top] {
        var o: [Top] = []
        let total = fileSize(fh)
        var off: UInt64 = 0
        while off + 8 <= total {
            try? fh.seek(toOffset: off)
            guard let h = readExact(fh, 16 > Int(total - off) ? Int(total - off) : 16) else { break }
            var size = UInt64(be32(h, 0))
            let type = String(bytes: h[4..<8], encoding: .isoLatin1) ?? ""
            if size == 1, h.count >= 16 { size = (8..<16).reduce(UInt64(0)) { $0 << 8 | UInt64(h[$1]) } }
            else if size == 0 { size = total - off }
            guard size >= 8 else { break }
            o.append(Top(type: type, offset: off, size: size))
            off += size
        }
        return o
    }

    /// Находит ilst внутри moov: возвращает диапазон полезных данных
    static func findIlst(_ moov: Bytes) -> Box? {
        let m = Box(type: "moov", start: 0, end: moov.count, hdr: 8)
        guard let udta = boxes(moov, m.start + m.hdr, m.end).first(where: { $0.type == "udta" }),
              let meta = boxes(moov, udta.start + udta.hdr, udta.end).first(where: { $0.type == "meta" }),
              meta.start + meta.hdr + 4 <= meta.end else { return nil }
        return boxes(moov, meta.start + meta.hdr + 4, meta.end).first { $0.type == "ilst" }
    }

    static func intValue(_ b: Bytes) -> Int { b.reduce(0) { $0 << 8 | Int($1) } }

    static func items(_ b: Bytes, _ ilst: Box) -> [(name: String, box: Box, data: [(flags: Int, payload: Bytes)])] {
        var out: [(name: String, box: Box, data: [(flags: Int, payload: Bytes)])] = []
        for it in boxes(b, ilst.start + ilst.hdr, ilst.end) {
            var ds: [(flags: Int, payload: Bytes)] = []
            for d in boxes(b, it.start + it.hdr, it.end) where d.type == "data" && d.start + d.hdr + 8 <= d.end {
                ds.append((flags: be32(b, d.start + d.hdr) & 0xFFFFFF, payload: Bytes(b[d.start + d.hdr + 8..<d.end])))
            }
            out.append((name: it.type, box: it, data: ds))
        }
        return out
    }

    static func readMoov(_ fh: FileHandle, _ tops: [Top]) -> Bytes? {
        guard let t = tops.first(where: { $0.type == "moov" }), t.size < 256 << 20 else { return nil }
        try? fh.seek(toOffset: t.offset)
        return readExact(fh, Int(t.size))
    }

    static func read(_ url: URL) throws -> ATTags {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let tops = scan(fh)
        guard let moov = readMoov(fh, tops) else { throw ATError("Это не файл M4A или он повреждён") }
        var t = ATTags()
        guard let il = findIlst(moov) else { return t }
        func str(_ d: [(flags: Int, payload: Bytes)]) -> String { d.first.map { String(decoding: $0.payload, as: UTF8.self) } ?? "" }
        for it in items(moov, il) {
            switch it.name {
            case "\u{A9}nam": t[.title] = str(it.data)
            case "\u{A9}ART": t[.artist] = str(it.data)
            case "\u{A9}alb": t[.album] = str(it.data)
            case "aART": t[.albumArtist] = str(it.data)
            case "\u{A9}day": t[.year] = yearOf(str(it.data))
            case "\u{A9}gen": t[.genre] = str(it.data)
            case "\u{A9}wrt": t[.composer] = str(it.data)
            case "\u{A9}cmt": t[.comment] = str(it.data)
            case "\u{A9}lyr": t[.lyrics] = str(it.data)
            case "tmpo": if let d = it.data.first, !d.payload.isEmpty { t[.bpm] = String(intValue(d.payload)) }
            case "gnre": if t[.genre].isEmpty, let d = it.data.first, d.payload.count >= 2 { let n = intValue(d.payload) - 1; if n >= 0, n < id3Genres.count { t[.genre] = id3Genres[n] } }
            case "trkn":
                if let d = it.data.first, d.payload.count >= 6 {
                    let a = be16(d.payload, 2), b2 = be16(d.payload, 4)
                    if a > 0 { t[.track] = String(a) }; if b2 > 0 { t[.trackTotal] = String(b2) }
                }
            case "disk":
                if let d = it.data.first, d.payload.count >= 6 {
                    let a = be16(d.payload, 2), b2 = be16(d.payload, 4)
                    if a > 0 { t[.disc] = String(a) }; if b2 > 0 { t[.discTotal] = String(b2) }
                }
            case "covr": if let d = it.data.first { t.cover = Data(d.payload) }
            default: break
            }
        }
        return t
    }

    static func textItem(_ name: String, _ s: String) -> Bytes { box(name, dataAtom(1, Bytes(s.utf8))) }

    /// Собирает новый moov: меняет ilst, остальное оставляет
    static func rebuild(_ moov: Bytes, newItems: Bytes, pad: Int) -> Bytes {
        let m = Box(type: "moov", start: 0, end: moov.count, hdr: 8)
        let ilstBox = box("ilst", newItems)
        let freeBox: Bytes = pad >= 8 ? box("free", Bytes(repeating: 0, count: pad - 8)) : []
        let kids = boxes(moov, m.start + m.hdr, m.end)
        var out = Bytes()
        var handled = false
        func metaPayload(_ old: Box?) -> Bytes {
            var inner = Bytes()
            var hasHdlr = false
            if let meta = old, meta.start + meta.hdr + 4 <= meta.end {
                for c in boxes(moov, meta.start + meta.hdr + 4, meta.end) {
                    if c.type == "ilst" || c.type == "free" { continue }
                    if c.type == "hdlr" { hasHdlr = true }
                    inner += moov[c.start..<c.end]
                }
            }
            if !hasHdlr {
                var hd: Bytes = Bytes(repeating: 0, count: 8)
                hd += latin("mdir")
                hd += latin("appl")
                hd += Bytes(repeating: 0, count: 9)
                inner = box("hdlr", hd) + inner
            }
            var res: Bytes = [0, 0, 0, 0]
            res += inner
            res += ilstBox
            res += freeBox
            return res
        }
        for k in kids {
            if k.type == "udta" && !handled {
                handled = true
                var u = Bytes()
                var gotMeta = false
                for c in boxes(moov, k.start + k.hdr, k.end) {
                    if c.type == "meta" && !gotMeta { gotMeta = true; u += box("meta", metaPayload(c)) }
                    else { u += moov[c.start..<c.end] }
                }
                if !gotMeta { u += box("meta", metaPayload(nil)) }
                out += box("udta", u)
            } else { out += moov[k.start..<k.end] }
        }
        if !handled { out += box("udta", box("meta", metaPayload(nil))) }
        return box("moov", out)
    }

    /// Сдвигает смещения кусков (stco/co64) в moov, когда moov стоит перед mdat и его размер изменился
    static func adjust(_ b: inout Bytes, from: Int, to: Int, delta: Int) {
        for k in boxes(b, from, to) {
            if ["moov", "trak", "mdia", "minf", "stbl"].contains(k.type) { adjust(&b, from: k.start + k.hdr, to: k.end, delta: delta) }
            else if k.type == "stco" || k.type == "co64" {
                let p = k.start + k.hdr
                guard p + 8 <= k.end else { continue }
                let n = be32(b, p + 4)
                let w = k.type == "stco" ? 4 : 8
                for i in 0..<n {
                    let o = p + 8 + i * w
                    guard o + w <= k.end else { break }
                    if w == 4 { let v = be32(b, o) + delta; b.replaceSubrange(o..<o + 4, with: put32be(v)) }
                    else {
                        var v = (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(b[o + $1]) }
                        v = UInt64(Int64(v) + Int64(delta))
                        for j in 0..<8 { b[o + j] = UInt8((v >> UInt64(8 * (7 - j))) & 255) }
                    }
                }
            }
        }
    }

    static func write(_ url: URL, new: ATTags, old: ATTags) throws {
        let fh = try FileHandle(forUpdating: url)
        defer { try? fh.close() }
        let tops = scan(fh)
        guard let mt = tops.first(where: { $0.type == "moov" }), let moov = readMoov(fh, tops) else { throw ATError("Это не файл M4A или он повреждён") }

        // существующие элементы
        // убираем изменённые
        func changed(_ f: ATField...) -> Bool { f.contains { new[$0] != old[$0] } }
        var drop = Set<String>()
        if changed(.title) { drop.insert("\u{A9}nam") }
        if changed(.artist) { drop.insert("\u{A9}ART") }
        if changed(.album) { drop.insert("\u{A9}alb") }
        if changed(.albumArtist) { drop.insert("aART") }
        if changed(.year) { drop.insert("\u{A9}day") }
        if changed(.genre) { drop.insert("\u{A9}gen"); drop.insert("gnre") }
        if changed(.composer) { drop.insert("\u{A9}wrt") }
        if changed(.comment) { drop.insert("\u{A9}cmt") }
        if changed(.lyrics) { drop.insert("\u{A9}lyr") }
        if changed(.bpm) { drop.insert("tmpo") }
        if changed(.track, .trackTotal) { drop.insert("trkn") }
        if changed(.disc, .discTotal) { drop.insert("disk") }
        if new.cover != old.cover { drop.insert("covr") }
        var items0 = Bytes()
        if let il = findIlst(moov) { for it in items(moov, il) where !drop.contains(it.name) { items0 += moov[it.box.start..<it.box.end] } }
        var added = Bytes()
        func txt(_ f: ATField, _ name: String) { if changed(f), !new[f].isEmpty { added += textItem(name, new[f]) } }
        txt(.title, "\u{A9}nam"); txt(.artist, "\u{A9}ART"); txt(.album, "\u{A9}alb"); txt(.albumArtist, "aART")
        txt(.year, "\u{A9}day"); txt(.genre, "\u{A9}gen"); txt(.composer, "\u{A9}wrt"); txt(.comment, "\u{A9}cmt"); txt(.lyrics, "\u{A9}lyr")
        if changed(.bpm), let n = Int(new[.bpm]) { added += box("tmpo", dataAtom(21, [UInt8((n >> 8) & 255), UInt8(n & 255)])) }
        if changed(.track, .trackTotal), let n = Int(new[.track]) {
            let t = Int(new[.trackTotal]) ?? 0
            added += box("trkn", dataAtom(0, [0, 0, UInt8((n >> 8) & 255), UInt8(n & 255), UInt8((t >> 8) & 255), UInt8(t & 255), 0, 0]))
        }
        if changed(.disc, .discTotal), let n = Int(new[.disc]) {
            let t = Int(new[.discTotal]) ?? 0
            added += box("disk", dataAtom(0, [0, 0, UInt8((n >> 8) & 255), UInt8(n & 255), UInt8((t >> 8) & 255), UInt8(t & 255)]))
        }
        if new.cover != old.cover, let c = new.cover {
            let png = atImageInfo(c).mime == "image/png"
            added += box("covr", dataAtom(png ? 14 : 13, Bytes(c)))
        }
        let allItems = items0 + added

        var nm = rebuild(moov, newItems: allItems, pad: 0)
        let oldSize = moov.count
        if nm.count == oldSize {
            try fh.seek(toOffset: mt.offset)
            try fh.write(contentsOf: Data(nm))
            return
        }
        if nm.count + 8 <= oldSize {
            nm = rebuild(moov, newItems: allItems, pad: oldSize - nm.count)
            if nm.count == oldSize {
                try fh.seek(toOffset: mt.offset)
                try fh.write(contentsOf: Data(nm))
                return
            }
        }
        nm = rebuild(moov, newItems: allItems, pad: 4096)
        let delta = nm.count - oldSize
        if tops.contains(where: { $0.type == "mdat" && $0.offset > mt.offset }) { adjust(&nm, from: 8, to: nm.count, delta: delta) }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp\(UUID().uuidString.prefix(6))")
        guard FileManager.default.createFile(atPath: tmp.path, contents: nil), let out = try? FileHandle(forWritingTo: tmp) else { throw ATError("Не удалось создать временный файл") }
        do {
            try copyRange(fh, from: 0, to: mt.offset, into: out)
            try out.write(contentsOf: Data(nm))
            try copyRange(fh, from: mt.offset + mt.size, to: nil, into: out)
            try out.close()
            try fh.close()
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}

// MARK: - Общий вход

enum ATIO {
    static func read(_ url: URL) throws -> (ATFormat, ATTags) {
        guard let f = ATFormat.of(url) else { throw ATError("Формат не поддерживается") }
        switch f {
        case .mp3: return (f, try ATID3.read(url))
        case .flac: return (f, try ATFlac.read(url))
        case .m4a: return (f, try ATMP4.read(url))
        case .ogg: return (f, try ATOgg.read(url))
        }
    }

    static func write(_ url: URL, _ f: ATFormat, new: ATTags, old: ATTags, opt: ATOptions) throws {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        switch f {
        case .mp3: try ATID3.write(url, new: new, old: old, opt: opt)
        case .flac: try ATFlac.write(url, new: new, old: old)
        case .m4a: try ATMP4.write(url, new: new, old: old)
        case .ogg: try ATOgg.write(url, new: new, old: old)
        }
        if opt.keepDate, let d = attrs?[.modificationDate] as? Date { try? fm.setAttributes([.modificationDate: d], ofItemAtPath: url.path) }
    }

    /// Исправление «кракозябр»: текст прочитан как Latin-1, а на деле это байты в другой кодировке
    static func recode(_ s: String, _ enc: String.Encoding) -> String? {
        var bytes = Bytes()
        for u in s.unicodeScalars { guard u.value < 256 else { return nil }; bytes.append(UInt8(u.value)) }
        guard bytes.contains(where: { $0 >= 0x80 }) else { return nil }
        guard let r = String(bytes: bytes, encoding: enc), r != s else { return nil }
        return r
    }
}
