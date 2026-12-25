// Проигрывание анимации. Разметка времени исполняется как она записана в файле, поэтому играют и эффекты, которых нет в нашем списке.
import AppKit

// MARK: - Формулы вида «#ppt_x-sin(pi*$)/3»

struct AnimFormula {
    private let b: [UInt8], vars: (String) -> Double
    private var i = 0
    private init(_ s: String, _ v: @escaping (String) -> Double) { b = Array(s.utf8.filter { $0 != 32 }); vars = v }
    static func value(_ s: String, _ v: @escaping (String) -> Double) -> Double { if let d = Double(s) { return d }; var f = AnimFormula(s, v); return f.sum() }

    private var next: UInt8 { i < b.count ? b[i] : 0 }
    private mutating func sum() -> Double {
        var r = product()
        while next == 43 || next == 45 { let plus = next == 43; i += 1; let q = product(); r += plus ? q : -q }
        return r
    }
    private mutating func product() -> Double {
        var r = power()
        while next == 42 || next == 47 || next == 37 { let o = next; i += 1; let q = power(); r = o == 42 ? r * q : (q == 0 ? 0 : (o == 47 ? r / q : r.truncatingRemainder(dividingBy: q))) }
        return r
    }
    private mutating func power() -> Double { let r = unit(); if next == 94 { i += 1; return pow(r, power()) }; return r }
    private mutating func unit() -> Double {
        switch next {
        case 45: i += 1; return -unit()
        case 43: i += 1; return unit()
        case 40: i += 1; let r = sum(); if next == 41 { i += 1 }; return r
        case 36: i += 1; return vars("$")
        case 46, 48...57:
            let s = i
            while next == 46 || (next >= 48 && next <= 57) { i += 1 }
            return Double(String(decoding: b[s..<i], as: UTF8.self)) ?? 0
        default:
            let s = i
            while next == 35 || next == 95 || next == 46 || (next >= 48 && next <= 57) || (next >= 65 && next <= 90) || (next >= 97 && next <= 122) { i += 1 }
            guard i > s else { i += 1; return 0 }
            let name = String(decoding: b[s..<i], as: UTF8.self)
            guard next == 40 else { return name == "pi" ? .pi : (name == "e" ? M_E : vars(name)) }
            i += 1
            var a = [sum()]
            while next == 44 { i += 1; a.append(sum()) }
            if next == 41 { i += 1 }
            switch name {
            case "sin": return sin(a[0])
            case "cos": return cos(a[0])
            case "tan": return tan(a[0])
            case "abs": return abs(a[0])
            case "sqrt": return sqrt(max(0, a[0]))
            case "exp": return exp(a[0])
            case "ln": return log(max(1e-9, a[0]))
            case "min": return a.min() ?? 0
            case "max": return a.max() ?? 0
            case "floor": return floor(a[0])
            case "ceil": return ceil(a[0])
            default: return a[0]
            }
        }
    }
}

// MARK: - Вид объекта в один момент

/// Место и размер — в долях слайда, как их понимает PowerPoint: x и y указывают на середину
struct AnimLook {
    var visible = true, opacity = 1.0
    var x = 0.0, y = 0.0, w = 0.0, h = 0.0, turn = 0.0
    var dx = 0.0, dy = 0.0, sx = 1.0, sy = 1.0
    var masks: [(filter: String, p: Double, out: Bool)] = []
}

/// Одно поведение эффекта, разобранное из файла
private struct AnimAct {
    enum What { case set(String, String), filter(String, Bool), values(String, [(t: Double, s: String, fmla: String?)], Bool), scale(x: (Double, Double), y: (Double, Double), by: Bool), rotate(Double, Double), move([CGPoint], [Double]), call(String) }
    var what: What
    var delay = 0.0, dur = 0.0, accel = 0.0, decel = 0.0, back = false, hold = false, times = 1.0
    var bend: [(Double, Double)] = []

    init?(_ n: XNode) {
        guard let c = Anim.clock(n) else { return nil }
        let attr = n.at("cBhvr/attrNameLst")?.all("attrName").map { $0.innerText } ?? []
        switch n.local {
        case "set": what = .set(attr.first ?? "", n.at("to")?.elements.first?["val"] ?? "")
        case "animEffect":
            guard let f = n["filter"], f != "image" else { return nil }
            what = .filter(f, n["transition"] == "out")
        case "anim":
            var v = (n.first("tavLst")?.all("tav") ?? []).map { t in (t: (t.dbl("tm") ?? 0) / 100000, s: t.first("val")?.elements.first?["val"] ?? "0", fmla: t["fmla"]) }
            if v.isEmpty { v = [(t: 0, s: n["from"] ?? (attr.first ?? "0"), fmla: nil), (t: 1, s: n["to"] ?? "0", fmla: nil)] }
            what = .values(attr.first ?? "", v, n["calcmode"] == "discrete")
        case "animScale":
            func xy(_ k: String) -> (Double, Double)? { n.first(k).map { (($0.dbl("x") ?? 100000) / 100000, ($0.dbl("y") ?? 100000) / 100000) } }
            if let b = xy("by") { what = .scale(x: (1, b.0), y: (1, b.1), by: true) } else { let f = xy("from"), t = xy("to") ?? (1, 1); what = .scale(x: (f?.0 ?? -1, t.0), y: (f?.1 ?? -1, t.1), by: false) }
        case "animRot":
            if let b = n.dbl("by") { what = .rotate(0, b / 60000) } else { what = .rotate((n.dbl("from") ?? 0) / 60000, (n.dbl("to") ?? 0) / 60000) }
        case "animMotion":
            let p = AnimAct.path(n["path"] ?? "")
            guard p.count > 1 else { return nil }
            var l = [0.0]
            for i in 1..<p.count { l.append((l.last ?? 0) + hypot(Double(p[i].x - p[i - 1].x), Double(p[i].y - p[i - 1].y))) }
            what = .move(p, l)
        case "cmd": what = .call(n["cmd"] ?? "")
        default: return nil
        }
        delay = max(0, (c.at("stCondLst/cond")?.dbl("delay") ?? 0) / 1000)
        dur = c["dur"] == "indefinite" ? .infinity : (c.dbl("dur") ?? 0) / 1000
        accel = (c.dbl("accel") ?? 0) / 100000; decel = (c.dbl("decel") ?? 0) / 100000
        back = c.flag("autoRev") ?? false
        hold = c["fill"] == "hold" || c["fill"] == "freeze"
        times = c["repeatCount"] == "indefinite" ? .infinity : (c.dbl("repeatCount") ?? 1000) / 1000
        if let f = c["tmFilter"] {
            bend = f.split(separator: ";").compactMap { q in
                let v = q.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                return v.count == 2 ? (v[0], v[1]) : nil
            }
        }
    }

    /// Путь перемещения ломаной: кривые делятся на отрезки
    static func path(_ s: String) -> [CGPoint] {
        var out: [CGPoint] = [], first = CGPoint.zero, cmd: Character = "M", nums: [Double] = []
        func at(_ rel: Bool, _ i: Int) -> CGPoint { let o = rel ? (out.last ?? .zero) : .zero; return P(Double(o.x) + nums[i], Double(o.y) + nums[i + 1]) }
        func flush() {
            let rel = cmd.isLowercase
            switch cmd.uppercased() {
            case "M": if nums.count >= 2 { let q = at(rel, 0); first = q; out.append(q) }
            case "L": var i = 0; while i + 1 < nums.count { out.append(at(rel, i)); i += 2 }
            case "C":
                var i = 0
                while i + 5 < nums.count {
                    let a = out.last ?? .zero, b = at(rel, i), c = at(rel, i + 2), d = at(rel, i + 4)
                    for k in 1...16 {
                        let t = CGFloat(k) / 16, u = 1 - t, c0 = u * u * u, c1 = 3 * u * u * t, c2 = 3 * u * t * t, c3 = t * t * t
                        let x: CGFloat = c0 * a.x + c1 * b.x + c2 * c.x + c3 * d.x
                        let y: CGFloat = c0 * a.y + c1 * b.y + c2 * c.y + c3 * d.y
                        out.append(CGPoint(x: x, y: y))
                    }
                    i += 6
                }
            case "Z": out.append(first)
            default: break
            }
            nums = []
        }
        var word = ""
        func number() { if let d = Double(word) { nums.append(d) }; word = "" }
        for ch in s {
            if ch.isLetter, !(ch == "e" || ch == "E") || word.isEmpty { number(); flush(); cmd = ch }
            else if ch == " " || ch == "," || ch == "\n" { number() }
            else if ch == "-", !word.isEmpty, !word.lowercased().hasSuffix("e") { number(); word = "-" }
            else { word.append(ch) }
        }
        number(); flush()
        return out
    }

    /// Ход поведения в момент u от начала эффекта; nil — ещё не началось или уже кончилось без следа
    func phase(_ u: Double) -> Double? {
        let v = u - delay
        guard v >= 0 else { return nil }
        if dur <= 0 || dur == .infinity { return 1 }
        let one = dur * (back ? 2 : 1)
        var p: Double
        if v >= one * times {
            if case .set = what {} else if !hold { return nil }
            p = back ? 0 : 1
        } else { let c = v.truncatingRemainder(dividingBy: one) / dur; p = c > 1 ? 2 - c : c }
        p = AnimAct.ease(p, accel, decel)
        if bend.count > 1 {
            for i in 1..<bend.count where p <= bend[i].0 || i == bend.count - 1 {
                let a = bend[i - 1], b = bend[i]
                return a.1 + (b.1 - a.1) * min(1, max(0, (p - a.0) / max(1e-6, b.0 - a.0)))
            }
        }
        return p
    }
    static func ease(_ t: Double, _ a: Double, _ d: Double) -> Double {
        guard a > 0 || d > 0, a + d <= 1.0001 else { return t }
        let v = 1 / (1 - a / 2 - d / 2)
        if t < a { return v * t * t / (2 * a) }
        if t <= 1 - d { return v * (t - a / 2) }
        return 1 - v * (1 - t) * (1 - t) / (2 * d)
    }

    func apply(_ u: Double, _ k: inout AnimLook, _ base: AnimLook) {
        guard let p = phase(u) else { return }
        func vars(_ now: AnimLook, _ d: Double) -> (String) -> Double {
            { n in
                switch n {
                case "$": return d
                case "#ppt_x": return base.x
                case "#ppt_y": return base.y
                case "#ppt_w": return base.w
                case "#ppt_h": return base.h
                case "ppt_x": return now.x
                case "ppt_y": return now.y
                case "ppt_w": return now.w
                case "ppt_h": return now.h
                case "ppt_r", "r", "style.rotation": return now.turn
                default: return 0
                }
            }
        }
        switch what {
        case .set(let a, let v):
            if a == "style.visibility" { k.visible = v != "hidden" } else if a == "style.opacity", let d = Double(v) { k.opacity *= d }
        case .filter(let f, let out):
            if f == "fade" { k.opacity *= out ? 1 - p : p } else { k.masks.append((filter: f, p: p, out: out)) }
        case .values(let a, let list, let jump):
            if a == "style.visibility" { k.visible = (list.last(where: { $0.t <= p + 1e-9 })?.s ?? "visible") != "hidden"; return }
            var j = 0
            while j + 1 < list.count, list[j + 1].t <= p { j += 1 }
            let one = list[j], two = list[min(j + 1, list.count - 1)], now = k
            let x0 = AnimFormula.value(one.s, vars(now, 0)), x1 = AnimFormula.value(two.s, vars(now, 0))
            var v = jump || two.t <= one.t ? x0 : x0 + (x1 - x0) * (p - one.t) / (two.t - one.t)
            if let f = one.fmla, !f.isEmpty { v = AnimFormula.value(f, vars(now, v)) }
            switch a {
            case "ppt_x": k.x = v
            case "ppt_y": k.y = v
            case "ppt_w": k.w = v
            case "ppt_h": k.h = v
            case "ppt_r", "r", "style.rotation": k.turn = v
            case "style.opacity": k.opacity *= v
            default: break
            }
        case .scale(let x, let y, let by):
            if by { k.sx *= x.0 + (x.1 - x.0) * p; k.sy *= y.0 + (y.1 - y.0) * p }
            else { let fx = x.0 < 0 ? k.sx : x.0, fy = y.0 < 0 ? k.sy : y.0; k.sx = fx + (x.1 - fx) * p; k.sy = fy + (y.1 - fy) * p }
        case .rotate(let a, let b): k.turn += a + (b - a) * p
        case .move(let pts, let len):
            let want = p * (len.last ?? 0)
            var j = 1
            while j < pts.count - 1, len[j] < want { j += 1 }
            let q = len[j] > len[j - 1] ? CGFloat((want - len[j - 1]) / (len[j] - len[j - 1])) : 1
            k.dx += Double(pts[j - 1].x + (pts[j].x - pts[j - 1].x) * q); k.dy += Double(pts[j - 1].y + (pts[j].y - pts[j - 1].y) * q)
        case .call: break
        }
    }
}

enum AnimPath {
    /// Точки пути в долях слайда от середины объекта
    static func points(_ s: String) -> [CGPoint] { AnimAct.path(s) }
    static func text(_ p: [CGPoint]) -> String {
        "M 0 0" + p.dropFirst().map { String(format: " L %.5f %.5f", Double($0.x), Double($0.y)) }.joined() + " E"
    }
}

/// Эффект целиком
final class AnimFx {
    fileprivate let acts: [AnimAct]
    let spid: String, para: Int?, bodyOnly: Bool, cls: AnimClass
    let one: Double, times: Double, back: Bool
    let at: Double                      // от начала шага
    private let accel: Double, decel: Double, stay: Bool

    let spelled: (words: Bool, step: Double, back: Bool)?, leads: Bool, tail: Double     // текст по буквам или словам

    init(_ a: Anim, at: Double, _ slide: XNode?) {
        spelled = a.isBack ? nil : a.spelled
        tail = Anims.tail(a, slide)
        leads = tail > 0 && slide?.at("cSld/spTree")?.kids.first(where: { Editor.animID($0) == a.spid }).map { Anims.leads(a, $0) } == true
        acts = a.behaviors.compactMap { AnimAct($0) }
        spid = a.spid; para = a.para; bodyOnly = a.isBack; cls = a.cls
        let c = a.node.first("cTn")
        one = a.dur; times = a.times ?? .infinity; back = c?.flag("autoRev") ?? false; self.at = at
        accel = (c?.dbl("accel") ?? 0) / 100000; decel = (c?.dbl("decel") ?? 0) / 100000
        stay = c?["fill"] != "remove"
    }
    var length: Double { one <= 0 ? 0 : one * times * (back ? 2 : 1) }
    var span: Double { length + tail }
    var command: String? { for a in acts { if case .call(let c) = a.what { return c } }; return nil }

    /// u — сколько прошло от начала эффекта; over — досрочно закончен
    func apply(_ u: Double, over: Bool, _ k: inout AnimLook, _ base: AnimLook) {
        guard u >= 0 || over else { return }
        var t = u
        let whole = one * (back ? 2 : 1)
        if over || one <= 0 || u >= length {
            guard stay else { return }
            t = back ? 0 : (one <= 0 ? max(u, 1) : one)
            // Чуть дальше конца: временные поведения уже сняты, остаются только закреплённые
            if one > 0 { t += 0.0005; if back { t = 0 } }
        } else {
            t = u.truncatingRemainder(dividingBy: whole)
            if t > one { t = 2 * one - t }
            t = AnimAct.ease(t / one, accel, decel) * one
        }
        for a in acts { a.apply(t, &k, base) }
    }
}

// MARK: - Маски

enum AnimMask {
    /// Видимая часть для хода p. Чётно-нечётная заливка: чтобы получить обратную область, достаточно добавить весь прямоугольник
    static func path(_ filter: String, _ p: Double, out: Bool, _ r: CGRect) -> CGPath {
        let m = CGMutablePath(), i = filter.firstIndex(of: "(") ?? filter.endIndex, name = String(filter[..<i]).trimmingCharacters(in: .whitespaces)
        let arg = i < filter.endIndex ? String(filter[filter.index(after: i)...]).replacingOccurrences(of: ")", with: "").trimmingCharacters(in: .whitespaces) : ""
        let q = CGFloat(min(max(p, 0), 1)), w = r.width, h = r.height, c = CGPoint(x: r.midX, y: r.midY)
        func box(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat) { if a > 0.01, b > 0.01 { m.addRect(CGRect(x: r.minX + x, y: r.minY + y, width: a, height: b)) } }
        func dice(_ n: Int) -> CGFloat { let v = sin(Double(n) * 127.1 + 311.7) * 43758.5453; return CGFloat(v - v.rounded(.down)) }
        /// Фигура растёт из середины или закрывает её от краёв
        func grow(_ f: (CGFloat) -> Void) { if arg == "in" { m.addRect(r); if q < 1 { f(1 - q) } } else if q > 0 { f(q) } }
        switch name {
        case "wipe", "slide":
            switch arg.replacingOccurrences(of: "from", with: "").lowercased() {
            case "left": box(0, 0, w * q, h)
            case "right": box(w * (1 - q), 0, w * q, h)
            case "up", "top": box(0, 0, w, h * q)
            default: box(0, h * (1 - q), w, h * q)
            }
        case "barn":
            let tall = arg.hasSuffix("Vertical")
            if arg.hasPrefix("in") { if tall { box(0, 0, w * q / 2, h); box(w * (1 - q / 2), 0, w * q / 2, h) } else { box(0, 0, w, h * q / 2); box(0, h * (1 - q / 2), w, h * q / 2) } }
            else if tall { box(w * (1 - q) / 2, 0, w * q, h) } else { box(0, h * (1 - q) / 2, w, h * q) }
        case "wheel", "wedge":
            let n = name == "wheel" ? max(1, Int(arg) ?? 1) : 1, R = hypot(w, h), one = 2 * CGFloat.pi / CGFloat(n)
            if q >= 1 { m.addRect(r); break }
            for k in 0..<n where q > 0 {
                let a = name == "wedge" ? -CGFloat.pi / 2 - .pi * q : -CGFloat.pi / 2 + CGFloat(k) * one
                m.move(to: c); m.addArc(center: c, radius: R, startAngle: a, endAngle: a + one * q, clockwise: false); m.closeSubpath()
            }
        case "circle": grow { k in let a = w * 0.7072 * k, b = h * 0.7072 * k; m.addEllipse(in: CGRect(x: c.x - a, y: c.y - b, width: 2 * a, height: 2 * b)) }
        case "box": grow { k in m.addRect(CGRect(x: c.x - w / 2 * k, y: c.y - h / 2 * k, width: w * k, height: h * k)) }
        case "diamond": grow { k in m.addLines(between: [CGPoint(x: c.x, y: c.y - h * k), CGPoint(x: c.x + w * k, y: c.y), CGPoint(x: c.x, y: c.y + h * k), CGPoint(x: c.x - w * k, y: c.y)]); m.closeSubpath() }
        case "plus": grow { k in let a = w / 2 * k, b = h / 2 * k
            m.addRect(CGRect(x: c.x - a, y: r.minY, width: 2 * a, height: h)); m.addRect(CGRect(x: r.minX, y: c.y - b, width: w / 2 - a, height: 2 * b)); m.addRect(CGRect(x: c.x + a, y: c.y - b, width: w / 2 - a, height: 2 * b)) }
        case "blinds": for k in 0..<6 { let k = CGFloat(k) / 6; if arg == "vertical" { box(w * k, 0, w / 6 * q, h) } else { box(0, h * k, w, h / 6 * q) } }
        case "checkerboard":
            let nx = 6, ny = 6, a = w / CGFloat(nx), b = h / CGFloat(ny), down = arg == "down"
            for y in 0..<ny { for x in 0..<nx {
                // Соседние клетки закрываются со сдвигом на полхода
                let late: CGFloat = (x + y) % 2 == 0 ? 0 : 0.5, k = min(1, max(0, q * 1.5 - late))
                if down { box(CGFloat(x) * a, CGFloat(y) * b, a, b * k) } else { box(CGFloat(x) * a, CGFloat(y) * b, a * k, b) }
            } }
        case "randombar": for k in 0..<48 where dice(k) < q || q >= 1 { let k = CGFloat(k) / 48; if arg == "vertical" { box(w * k, 0, w / 48, h) } else { box(0, h * k, w, h / 48) } }
        case "dissolve": for y in 0..<20 { for x in 0..<26 where dice(y * 31 + x) < q || q >= 1 { box(w * CGFloat(x) / 26, h * CGFloat(y) / 20, w / 26, h / 20) } }
        case "strips":
            let up = arg.lowercased().contains("up"), left = arg.lowercased().contains("left")
            for k in 0..<12 { let row = CGFloat(up ? k : 11 - k) / 12, len = min(1, max(0, q * 2 - (1 - row))) * w; box(left ? w - len : 0, h * CGFloat(k) / 12, len, h / 12) }
        default: if q >= 0.5 { m.addRect(r) }
        }
        if out { m.addRect(r) }
        return m
    }
}

// MARK: - Сцена

/// Слайд, разложенный на неподвижные слои и анимированные объекты. Одна сцена показывается сразу на нескольких экранах
final class AnimStage {
    /// Какая по счёту буква: во всём объекте и в своём абзаце
    private struct Unit { let all: Int, of: Int, inside: Int, count: Int }
    /// Отдельная картинка: объект целиком, фигура без текста, один абзац или одна буква
    private final class Sprite {
        let spid: String, para: Int?, image: CGImage, area: CGRect, seen: CGRect       // area — место картинки на слайде без поворота, seen — где в ней что-то нарисовано
        let base: AnimLook, core: CGPoint, turn: Double
        let unit: Unit?
        init(_ spid: String, _ para: Int?, _ unit: Unit?, _ image: CGImage, _ area: CGRect, _ base: AnimLook, _ core: CGPoint, _ turn: Double) {
            self.unit = unit
            self.spid = spid; self.para = para; self.image = image; self.area = area; self.base = base; self.core = core; self.turn = turn
            seen = AnimStage.inked(image).map { CGRect(x: area.minX + $0.minX * area.width, y: area.minY + $0.minY * area.height, width: $0.width * area.width, height: $0.height * area.height) } ?? area
        }
    }
    private enum Slice { case still(CGImage, CGRect, [Item], Bool), sprite(Sprite) }
    private final class Run { let fx: AnimFx, step: Int; var begin: Double, over = false, fired = false; init(_ f: AnimFx, _ b: Double, _ s: Int) { fx = f; begin = b; step = s } }

    let size: CGSize
    private(set) var steps: [[AnimFx]] = [], done = 0
    private var own = false, slices: [Slice] = [], runs: [Run] = [], timer: Timer?, hosts: [(host: CALayer, layers: [CALayer])] = []
    private let renderer: Renderer, scale: Double
    private var began: Double?
    /// Видео на слайде: команда и номер объекта
    var onMedia: ((String, String) -> Void)?
    /// Шаг сменился или движение закончилось
    var onChange: (() -> Void)?

    /// chain — все шаги идут сами друг за другом: для просмотра в редакторе
    init(_ deck: Deck, _ part: String, number: Int, width: Double, _ list: [Anim], chain: Bool = false, hollow: Set<String> = []) {
        size = deck.size
        scale = width / Double(max(1, deck.size.width))
        renderer = Renderer(Ctx(deck, part), number: number)
        renderer.hollow = hollow
        let l = chain ? list.enumerated().map { $0.offset == 0 || $0.element.start == .click ? $0.element.starting(.after) : $0.element } : list
        let slide = renderer.ctx.slide, plan = AnimPlan(l, slide)
        own = plan.own
        steps = plan.steps.map { s in s.map { AnimFx($0.anim, at: $0.at, slide) } }
        build()
    }
    deinit { timer?.invalidate() }

    /// На слайде анимированы сами объекты, а не только видео
    var isFlat: Bool { slices.isEmpty }
    var hasNext: Bool { done < steps.count }
    var canBack: Bool { done > (own ? 1 : 0) }
    var left: Int { steps.count - done }
    var nextIsFilm: Bool { hasNext && steps[done].allSatisfy { $0.cls == .media } }
    var busy: Bool { let t = Clock.now; return runs.contains { !$0.over && $0.fx.span.isFinite && t < $0.begin + $0.fx.span } }

    /// Хоть что-то движется, считая бесконечные эффекты
    var moving: Bool { let t = Clock.now; return runs.contains { !$0.over && t < $0.begin + $0.fx.span + 0.05 } }

    // MARK: Подготовка

    private func build() {
        let all = steps.flatMap { $0 }.filter { $0.cls != .media && !$0.acts.isEmpty }
        let ids = Set(all.map { $0.spid }), kids = renderer.ctx.slide.at("cSld/spTree")?.kids ?? []
        var mine: [Int: String] = [:]
        for (i, n) in kids.enumerated() { let id = Editor.animID(n); if ids.contains(id) { mine[i] = id } }
        guard !mine.isEmpty else { return }
        // Поворот объекта делает слой, поэтому рисуется он прямо
        var turns: [Int: Double] = [:]
        for i in mine.keys {
            guard let f = renderer.topFrame(i) else { continue }
            if kids[i].local == "AlternateContent", !Ink.isInk(kids[i]) { turns[i] = 0; continue }
            turns[i] = f.rot
            var g = f; g.rot = 0
            renderer.overrides[i] = g
        }
        let items = renderer.items()
        var still: [Item] = [], first = true
        func flush() {
            if first || !still.isEmpty, let s = shot(still, back: first) { slices.append(s) }
            first = false; still = []
        }
        var k = 0
        while k < items.count {
            let i = items[k].path[0]
            var part: [Item] = []
            while k < items.count, items[k].path[0] == i { part.append(items[k]); k += 1 }
            guard let id = mine[i], let f = renderer.topFrame(i) else { still += part; continue }
            flush()
            sprites(id, part, f, turns[i] ?? 0, all.filter { $0.spid == id })
        }
        if first || !still.isEmpty { flush() }
        renderer.overrides = [:]
        if !slices.contains(where: { if case .sprite = $0 { return true }; return false }) { slices = [] }
    }

    private func shot(_ l: [Item], back: Bool) -> Slice? {
        let full = CGRect(origin: .zero, size: size)
        var area = full
        if !back {
            guard var u = l.first.map({ $0.frame.rect.applying($0.frame.transform(flip: false)).applying($0.outer) }) else { return nil }
            for i in l { u = u.union(i.frame.rect.applying(i.frame.transform(flip: false)).applying(i.outer)) }
            area = u.insetBy(dx: -48, dy: -48).intersection(full)
            guard !area.isNull, area.width > 1, area.height > 1 else { return nil }
        }
        let r = renderer, z = size
        guard let i = Renderer.bitmap(area, scale, { cg in
            if back { r.layer = .back; r.draw(cg, z); r.layer = .all }
            for it in l { r.draw(cg, it) }
        }) else { return nil }
        return .still(i, area, l, back)
    }

    private func sprites(_ id: String, _ l: [Item], _ f: Frame, _ turn: Double, _ fx: [AnimFx]) {
        let r = renderer, W = Double(size.width), H = Double(size.height)
        func look(_ c: CGPoint, _ w: Double, _ h: Double) -> AnimLook {
            let q = c.applying(Frame(x: f.x, y: f.y, w: f.w, h: f.h, rot: turn).transform(flip: false))
            var k = AnimLook()
            k.x = Double(q.x) / W; k.y = Double(q.y) / H; k.w = w / W; k.h = h / H
            return k
        }
        func add(_ para: Int?, unit: Unit? = nil, _ area: CGRect, _ core: CGPoint, _ w: Double, _ h: Double, _ body: @escaping (CGContext) -> Void) {
            let sharp = min(scale, 3400 / Double(max(area.width, area.height, 1)))
            guard let i = Renderer.bitmap(area, sharp, body) else { return }
            slices.append(.sprite(Sprite(id, para, unit, i, area, look(core, w, h), core, turn)))
        }
        let pad = CGFloat(max(40, 0.12 * max(f.w, f.h))), wide = f.rect.insetBy(dx: -pad, dy: -pad), core = f.center
        let paras = Set(fx.compactMap { $0.para }), spelled = fx.filter { $0.spelled != nil }, every = spelled.contains { $0.para == nil }
        if !paras.isEmpty || every || fx.contains(where: { $0.bodyOnly }), let it = l.first, l.count == 1, let bands = r.paragraphBands(it) {
            let moving = fx.contains(where: { $0.bodyOnly }) && paras.isEmpty && !every ? [] : bands.indices.filter { every || paras.contains($0) }
            // Буквы — отдельными картинками; очень длинный текст делится на слова, а то и не делится вовсе
            var units: [TextLayout.Unit] = []
            let text = spelled.isEmpty ? nil : it.node.first("txBody").map { r.measure(r.textBox(it, $0)) }
            if let t = text?.0 {
                let mine = Set(spelled.compactMap { $0.para })
                units = t.units(words: spelled.allSatisfy { $0.spelled?.words == true }).filter { every || mine.contains($0.para) }
                if units.count > 500 { units = t.units(words: true).filter { every || mine.contains($0.para) } }
                if units.count > 500 { units = [] }
            }
            let cut = Set(units.map { $0.para })
            add(nil, wide, core, f.w, f.h) { cg in
                r.textless = true; r.draw(cg, it); r.textless = false
                // Абзацы без своей анимации остаются с фигурой
                r.textOnly = true
                for (i, b) in bands.enumerated() where !moving.contains(i) { cg.saveGState(); cg.clip(to: b.insetBy(dx: -400, dy: 0)); r.draw(cg, it); cg.restoreGState() }
                r.textOnly = false
            }
            for i in moving where bands[i].height > 0.5 && !cut.contains(i) {
                let b = bands[i], a = b.insetBy(dx: -24, dy: -6)
                add(i, a, CGPoint(x: b.midX, y: b.midY), Double(b.width), Double(b.height)) { cg in
                    cg.saveGState(); cg.clip(to: b.insetBy(dx: -24, dy: 0)); r.textOnly = true; r.draw(cg, it); r.textOnly = false; cg.restoreGState()
                }
            }
            guard let (t, place) = text else { return }
            var inside: [Int: Int] = [:]
            let sizes = Dictionary(units.map { ($0.para, 1) }, uniquingKeysWith: +)
            for (n, u) in units.enumerated() {
                let b = u.box.offsetBy(dx: place.minX, dy: place.minY), k = inside[u.para] ?? 0
                inside[u.para] = k + 1
                add(u.para, unit: Unit(all: n, of: units.count, inside: k, count: sizes[u.para] ?? 1), b.insetBy(dx: -b.height * 0.4, dy: -b.height * 0.25), CGPoint(x: b.midX, y: b.midY), Double(b.width), Double(b.height)) { _ in
                    t.draw(u, at: place.origin)
                }
            }
        } else { add(nil, wide, core, f.w, f.h) { cg in for it in l { r.draw(cg, it) } } }
    }

    /// Где на картинке есть хоть что-то, в долях её размера
    private static func inked(_ i: CGImage) -> CGRect? {
        let n = 96
        var px = [UInt8](repeating: 0, count: n * n)
        let ok: Bool = px.withUnsafeMutableBytes { p in
            guard let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var x0 = n, y0 = n, x1 = -1, y1 = -1
        for y in 0..<n { for x in 0..<n where px[y * n + x] > 6 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= 0 else { return nil }
        let k = CGFloat(n)
        return CGRect(x: CGFloat(x0) / k, y: CGFloat(y0) / k, width: CGFloat(x1 - x0 + 1) / k, height: CGFloat(y1 - y0 + 1) / k)
    }

    /// Под играющим прозрачным видео не должно быть его заставки
    func repaint(hollow: Set<String>) {
        renderer.hollow = hollow
        for (n, s) in slices.enumerated() { if case .still(_, _, let l, let back) = s, back || l.contains(where: { $0.node.local == "pic" }), let new = shot(l, back: back) { slices[n] = new } }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for h in hosts { for (l, s) in zip(h.layers, slices) { if case .still(let i, _, _, _) = s { l.contents = i } } }
        CATransaction.commit()
    }

    // MARK: Ход

    /// Небольшая пауза: картинки должны дойти до экрана, иначе начало первого эффекта пропадёт
    func start() { if own, done == 0 { CATransaction.flush(); next(after: Clock.fixed == nil ? 0.15 : 0) } }
    func next(after pause: Double = 0) {
        guard hasNext else { return }
        // Щелчок раньше времени: то, что ещё движется, сразу встаёт на место
        for r in runs { r.over = true; fire(r) }
        let now = Clock.now + pause
        began = Clock.now
        for f in steps[done] { runs.append(Run(f, now + f.at, done)) }
        done += 1
        tick(); run()
        onChange?()
    }
    func back() {
        guard canBack else { return }
        done -= 1
        runs.removeAll { $0.step >= done }
        runs.forEach { $0.over = true }
        tick()
        onChange?()
    }
    /// Всё уже показано: сюда вернулись со следующего слайда
    func finish() {
        for n in done..<max(done, steps.count) { for f in steps[n] { let r = Run(f, 0, n); r.fired = true; runs.append(r) } }
        runs.forEach { $0.over = true }
        done = steps.count
        tick()
    }
    func stop() { timer?.invalidate(); timer = nil; hosts.forEach { $0.host.removeFromSuperlayer() }; hosts = [] }

    /// Экспорт в видео: кадры идут не от часов, а по одному
    func pump() { tick() }
    private func fire(_ r: Run) { guard !r.fired, let c = r.fx.command else { return }; r.fired = true; onMedia?(c, r.fx.spid) }
    private func run() {
        guard timer == nil, Clock.fixed == nil else { return }
        let t = Timer(timeInterval: 1.0 / Double(max(60, NSScreen.screens.map { $0.maximumFramesPerSecond }.max() ?? 60)), repeats: true) { [weak self] _ in
            guard let s = self else { return }
            // Первый кадр опоздал — движение начинается с него, а не с середины
            if let b = s.began { s.began = nil; let lost = Clock.now - b - 0.04; if lost > 0 { for r in s.runs where !r.over { r.begin += lost } } }
            s.tick()
            let now = Clock.now
            if s.runs.allSatisfy({ $0.over || now > $0.begin + $0.fx.span + 0.05 }) { s.timer?.invalidate(); s.timer = nil; s.onChange?() }
        }
        t.tolerance = 0
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func tick() {
        let now = Clock.now
        for r in runs where now >= r.begin { fire(r) }
        guard !hosts.isEmpty else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (n, s) in slices.enumerated() {
            guard case .sprite(let p) = s else { continue }
            let k = look(p, now)
            for h in hosts where n < h.layers.count { dress(h.layers[n], p, k, h.host.bounds.width / size.width) }
        }
        CATransaction.commit()
    }

    /// Насколько буква отстаёт от начала эффекта
    private static func late(_ p: Sprite, _ f: AnimFx) -> Double {
        guard let s = f.spelled, let u = p.unit else { return 0 }
        let whole = f.para == nil, n = whole ? u.of : u.count, i = whole ? u.all : u.inside
        return (f.leads ? f.one : 0) + s.step * Double(s.back ? n - 1 - i : i)
    }
    /// Вид картинки сейчас. До своего первого появления объект не виден
    private func look(_ p: Sprite, _ now: Double) -> AnimLook {
        func mine(_ f: AnimFx) -> Bool { f.spid == p.spid && f.cls != .media && (f.bodyOnly ? p.para == nil : (f.para == nil || f.para == p.para)) }
        var k = p.base
        k.visible = steps.joined().first(where: mine)?.cls != .entr
        for r in runs where mine(r.fx) { r.fx.apply(now - r.begin - AnimStage.late(p, r.fx), over: r.over, &k, p.base) }
        return k
    }

    private func dress(_ l: CALayer, _ p: Sprite, _ k: AnimLook, _ s: CGFloat) {
        l.isHidden = !k.visible || k.opacity <= 0.001
        guard !l.isHidden else { return }
        l.opacity = Float(min(1, k.opacity))
        l.position = CGPoint(x: CGFloat(k.x + k.dx) * size.width * s, y: (1 - CGFloat(k.y + k.dy)) * size.height * s)
        var sx = p.base.w > 1e-6 ? k.w / p.base.w * k.sx : k.sx, sy = p.base.h > 1e-6 ? k.h / p.base.h * k.sy : k.sy
        if abs(sx) < 1e-4 { sx = 1e-4 }
        if abs(sy) < 1e-4 { sy = 1e-4 }
        l.transform = CATransform3DScale(CATransform3DMakeRotation(CGFloat(-(p.turn + k.turn) * .pi / 180), 0, 0, 1), CGFloat(sx), CGFloat(sy), 1)
        guard !k.masks.isEmpty else { l.mask = nil; return }
        let m = (l.mask as? CAShapeLayer) ?? CAShapeLayer()
        m.frame = l.bounds
        m.fillRule = .evenOdd
        m.fillColor = CGColor(gray: 0, alpha: 1)
        let q = k.masks[k.masks.count - 1], room = p.seen.insetBy(dx: -1, dy: -1)
        var t = CGAffineTransform(a: s, b: 0, c: 0, d: -s, tx: -p.area.minX * s, ty: p.area.maxY * s)
        m.path = AnimMask.path(q.filter, q.p, out: q.out, room).copy(using: &t)
        l.mask = m
    }

    /// Слои для одного экрана; r — место слайда на нём
    func add(_ top: CALayer, _ r: CGRect, z: CGFloat) {
        guard !isFlat, r.width > 2 else { return }
        let host = CALayer(), s = r.width / size.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        host.frame = r; host.masksToBounds = true; host.zPosition = z
        var layers: [CALayer] = []
        for (n, q) in slices.enumerated() {
            let l = CALayer()
            l.zPosition = CGFloat(n)
            l.minificationFilter = .trilinear
            switch q {
            case .still(let i, let a, _, _): l.contents = i; l.frame = CGRect(x: a.minX * s, y: (size.height - a.maxY) * s, width: a.width * s, height: a.height * s)
            case .sprite(let p):
                l.contents = p.image
                l.anchorPoint = CGPoint(x: (p.core.x - p.area.minX) / p.area.width, y: 1 - (p.core.y - p.area.minY) / p.area.height)
                l.bounds = CGRect(x: 0, y: 0, width: p.area.width * s, height: p.area.height * s)
                dress(l, p, look(p, Clock.now), s)
            }
            host.addSublayer(l)
            layers.append(l)
        }
        top.addSublayer(host)
        CATransaction.commit()
        hosts.append((host, layers))
    }

    /// Экран закрыли или он изменил размер
    func leave(_ top: CALayer) { for h in hosts where h.host.superlayer === top { h.host.removeFromSuperlayer() }; hosts.removeAll { $0.host.superlayer == nil } }

    /// Слайд, каким он выглядит сейчас, одной картинкой: для перехода
    func compose() -> CGImage? {
        let now = Clock.now, z = size
        return Renderer.bitmap(CGRect(origin: .zero, size: z), scale) { cg in
            for q in self.slices {
                func put(_ i: CGImage, _ a: CGRect) { cg.saveGState(); cg.translateBy(x: a.minX, y: a.maxY); cg.scaleBy(x: 1, y: -1); cg.draw(i, in: CGRect(x: 0, y: 0, width: a.width, height: a.height)); cg.restoreGState() }
                switch q {
                case .still(let i, let a, _, _): put(i, a)
                case .sprite(let p):
                    let k = self.look(p, now)
                    guard k.visible, k.opacity > 0.001 else { continue }
                    cg.saveGState()
                    cg.setAlpha(CGFloat(min(1, k.opacity)))
                    cg.translateBy(x: CGFloat(k.x + k.dx) * z.width, y: CGFloat(k.y + k.dy) * z.height)
                    cg.rotate(by: CGFloat((p.turn + k.turn) * .pi / 180))
                    cg.scaleBy(x: CGFloat(p.base.w > 1e-6 ? k.w / p.base.w * k.sx : k.sx), y: CGFloat(p.base.h > 1e-6 ? k.h / p.base.h * k.sy : k.sy))
                    cg.translateBy(x: -p.core.x, y: -p.core.y)
                    put(p.image, p.area)
                    cg.restoreGState()
                }
            }
        }
    }
    /// Объект ещё не появился или уже ушёл
    func hides(_ id: String) -> Bool {
        let now = Clock.now, mine = slices.compactMap { q -> Sprite? in if case .sprite(let p) = q, p.spid == id { return p }; return nil }
        return !mine.isEmpty && mine.allSatisfy { !look($0, now).visible }
    }
    /// Объекты, которых сейчас не видно: в переходе с движением содержимого их тоже быть не должно
    var unseen: Set<Int> {
        let now = Clock.now, kids = renderer.ctx.slide.at("cSld/spTree")?.kids ?? []
        var hidden = Set<String>(), seen = Set<String>()
        for q in slices { if case .sprite(let p) = q { if look(p, now).visible { seen.insert(p.spid) } else { hidden.insert(p.spid) } } }
        return Set(kids.indices.filter { let id = Editor.animID(kids[$0]); return hidden.contains(id) && !seen.contains(id) })
    }
}

extension Renderer {
    /// Полосы абзацев на слайде, без учёта поворота; nil — у объекта нет обычного текста
    func paragraphBands(_ it: Item) -> [CGRect]? {
        guard it.node.local == "sp", let body = it.node.first("txBody") else { return nil }
        let b = textBox(it, body, outline(it))
        guard b.vertical == 0, b.columns == 1, !it.frame.flipV else { return nil }
        let (l, r) = measure(b)
        return l.bands().map { $0.offsetBy(dx: r.minX, dy: r.minY) }
    }
}

// MARK: - Просмотр в редакторе

final class AnimView: NSView {
    private var stage: AnimStage?
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    init(_ f: NSRect) { super.init(frame: f); layer = CALayer(); wantsLayer = true; layer?.masksToBounds = true }
    required init?(coder: NSCoder) { fatalError() }

    func run(_ s: AnimStage) {
        guard let l = layer else { return }
        stage = s
        s.add(l, bounds, z: 1)
        s.onChange = { [weak self, weak s] in
            guard let v = self, let s = s, !s.busy, !s.hasNext else { return }
            // Итог немного держится на экране, иначе его не рассмотреть
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { v.close() }
        }
        s.start()
    }
    func close() { stage?.stop(); stage = nil; removeFromSuperview() }
}

extension Editor {
    /// only — номера эффектов; nil — весь слайд
    func previewAnims(_ only: Set<Int>? = nil) {
        guard !sorting, let c = canvas, let p = part else { return }
        commit()
        c.stopPreview()
        var l = anims
        if let o = only { l = l.enumerated().filter { o.contains($0.offset) }.map { $0.element } }
        l = l.filter { $0.cls != .media }.map { $0.times == nil ? $0.repeated(3) : $0 }      // бесконечное в просмотре повторяется трижды
        guard !l.isEmpty else { return }
        let scale = c.k * (c.window?.backingScaleFactor ?? 2)
        let s = AnimStage(deck, p, number: index + 1, width: Double(min(2560, max(640, deck.size.width * scale))), l, chain: true)
        guard !s.isFlat else { NSSound.beep(); return }
        c.preview(s)
    }
}
