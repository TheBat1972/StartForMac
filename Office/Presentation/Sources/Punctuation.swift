// Пунктуация: своя проверка по правилам, без интернета. Два вида замечаний:
//  • оформление — лишние пробелы, повтор слова, непарные скобки: почти без ложных срабатываний, исправляется одним щелчком;
//  • запятые перед «а», «но», «который», «чтобы», «если» — только подсказка: решает человек.
import Foundation

struct Flaw: Equatable {
    enum Kind { case word, form, comma }
    let kind: Kind
    let range: NSRange
    let word: String            // само место в тексте
    let title: String
    let fix: String?            // чем заменить; nil — исправить можно только руками
    var key = ""                // по нему запоминается «больше не показывать»
}

enum Punctuation {
    static var on: Bool {
        get { !UserDefaults.standard.bool(forKey: "noPunctuation") }
        set { UserDefaults.standard.set(!newValue, forKey: "noPunctuation"); Spelling.refresh() }
    }
    private static var skipped = Set(UserDefaults.standard.stringArray(forKey: "skippedPunctuation") ?? [])
    static func skip(_ f: Flaw) {
        skipped.insert(f.key)
        UserDefaults.standard.set(Array(skipped.suffix(3000)), forKey: "skippedPunctuation")
        Spelling.refresh()
    }

    private struct Rule {
        let title: String, re: NSRegularExpression, fix: (String) -> String
        init(_ t: String, _ p: String, ignoreCase: Bool = false, _ f: @escaping (String) -> String) {
            title = t; fix = f
            re = try! NSRegularExpression(pattern: p, options: ignoreCase ? .caseInsensitive : [])
        }
    }
    private static let marks = "•·|▪◦–—"
    private static let form: [Rule] = [
        Rule("Лишние пробелы", "(?<=[^\\s\(marks)])[ \\u00A0]{2,}(?=[^\\s\(marks)])") { _ in " " },
        Rule("Лишний пробел перед знаком", "(?<=[\\p{L}0-9»”)])[ \\u00A0]+(?=[,;:!?.](?:\\s|$))") { _ in "" },
        Rule("Нет пробела после знака", "(?<=\\p{L}{2})[,;](?=\\p{L}{2})") { $0 + " " },
        Rule("Нет пробела после знака", "(?<=[а-яё]{2})[.!?:](?=[А-Яа-яЁё][а-яё])") { $0 + " " },
        Rule("Слово повторяется", "(?<![\\p{L}0-9-])(\\p{L}{2,})[ \\u00A0]+\\1(?![\\p{L}0-9-])", ignoreCase: true) { String($0.prefix(while: { $0 != " " && $0 != "\u{00A0}" })) },
        Rule("Лишний знак", ",{2,}|;{2,}") { String($0.prefix(1)) },
        Rule("Лишний знак", ",(?=\\.)") { _ in "" },
        Rule("Две точки подряд", "(?<!\\.)\\.\\.(?!\\.)") { _ in "." },
        Rule("Лишний пробел у скобок или кавычек", "(?<=[(«\\[])[ \\u00A0]+(?=\\S)|(?<=\\S)[ \\u00A0]+(?=[)»\\]])") { _ in "" },
        Rule("Дефис вместо тире", "(?<=[\\p{L}0-9»)\"”])[ \\u00A0]-[ \\u00A0](?=[\\p{L}«\"“(])|(?<=[\\p{L}»)\"”])[ \\u00A0]-[ \\u00A0](?=[0-9])") { _ in " — " }]

    private static let before = "(?<=[\\p{L}0-9»)]) "
    private static let prepositions = "(?:(?:в|во|на|с|со|из|к|ко|по|о|об|от|для|при|у|за|под|над|без|до|через) )?"
    /// Союз и слова, после которых запятая перед ним не нужна или стоит раньше
    private static let commas: [(name: String, re: NSRegularExpression, skip: Set<String>)] = [
        ("а", rule("а \\p{L}{2}"), ["и", "или", "а", "но", "не", "да"]),
        ("но", rule("но \\p{L}"), ["и", "но", "не", "да"]),
        ("который", rule(prepositions + "котор(?:ый|ая|ое|ые|ого|ой|ых|ому|ым|ую|ом|ыми)(?!\\p{L})"), ["и", "или", "а", "но", "из"]),
        ("чтобы", rule("чтобы(?!\\p{L})"), ["и", "или", "а", "но", "того", "тем", "так", "лишь", "только", "затем"]),
        ("если", rule("если(?!\\p{L})"), ["и", "или", "а", "но", "даже", "только", "лишь", "что", "особенно", "как", "то"]),
        ("потому что", rule("(?:потому что|так как|поскольку)(?!\\p{L})"), ["и", "или", "а", "но", "только", "лишь", "просто", "именно", "не"])]
    private static func rule(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: before + "(?=" + p + ")") }
    private static let stops = CharacterSet(charactersIn: ".!?;:,—–\u{2028}")

    /// Один абзац
    static func check(_ s: String) -> [Flaw] {
        let ns = s as NSString, all = NSRange(location: 0, length: ns.length)
        guard ns.length > 1 else { return [] }
        var out: [Flaw] = []
        func add(_ k: Flaw.Kind, _ r: NSRange, _ title: String, _ fix: String?) {
            guard !out.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) else { return }
            let a = max(0, r.location - 14), b = min(ns.length, NSMaxRange(r) + 14)
            let key = title + "|" + ns.substring(with: NSRange(location: a, length: b - a))
            if !skipped.contains(key) { out.append(Flaw(kind: k, range: r, word: ns.substring(with: r), title: title, fix: fix, key: key)) }
        }
        for r in form { for m in r.re.matches(in: s, range: all) { add(.form, m.range, r.title, r.fix(ns.substring(with: m.range))) } }
        for i in unpaired(ns) { add(.form, NSRange(location: i, length: 1), "Нет парной скобки или кавычки", nil) }
        for c in commas {
            for m in c.re.matches(in: s, range: all) {
                let left = ns.substring(to: m.range.location), parts = left.components(separatedBy: stops)
                let words = (parts.last ?? "").split(separator: " ")
                guard let w = words.last, !c.skip.contains(w.lowercased()) else { continue }
                // «…, часть которых», «…, в рамках которого»: запятая уже стоит чуть раньше
                if c.name == "который", parts.count > 1, words.count <= 4, left.dropLast((parts.last ?? "").count).last == "," { continue }
                add(.comma, m.range, "Возможно, нужна запятая", ", ")
            }
        }
        return out
    }

    private static func unpaired(_ s: NSString) -> [Int] {
        var open: [(c: String, i: Int)] = [], out: [Int] = []
        let pair = [")": "(", "»": "«", "]": "["]
        var nested = false          // «ООО «Ромашка»: одна закрывающая кавычка на две открывающие — принятая запись
        for i in 0..<s.length {
            let c = s.substring(with: NSRange(location: i, length: 1))
            if ["(", "«", "["].contains(c) {
                if c == "«", open.contains(where: { $0.c == "«" }) { nested = true }
                open.append((c, i))
            } else if let p = pair[c] {
                if open.last?.c == p { open.removeLast(); continue }
                // Пункты списка: «1)», «а)»
                if c == ")", s.substring(to: i).range(of: "(?:^|\\s)[\\p{L}0-9.]{1,3}$", options: .regularExpression) != nil { continue }
                out.append(i)
            }
        }
        return out + open.filter { !($0.c == "«" && nested) }.map { $0.i }
    }
}
