// Контуры фигур: готовые (prstGeom) и произвольные (custGeom с формулами).
import Foundation
import CoreGraphics

/// Короткие записи с точным типом: длинные формулы так компилируются намного быстрее
func P(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func R(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

struct Geo {
    struct Part { var path: CGPath; var fill = true; var stroke = true; var shade = 0.0 }   // shade: <0 темнее, >0 светлее
    var parts: [Part] = []
    var text: CGRect
}

enum Geometry {
    /// У этих фигур есть только линия: заливка им не нужна
    static let openShapes: Set<String> = ["line", "lineInv", "straightConnector1", "bentConnector2", "bentConnector3", "bentConnector4", "bentConnector5", "curvedConnector2", "curvedConnector3", "curvedConnector4", "curvedConnector5", "arc", "leftBrace", "rightBrace", "leftBracket", "rightBracket", "bracePair", "bracketPair"]

    static func of(_ spPr: XNode?, _ w: Double, _ h: Double) -> Geo {
        if let c = spPr?.first("custGeom") { return custom(c, w, h) }
        let g = spPr?.first("prstGeom")
        var adj: [String: Double] = [:]
        for x in g?.first("avLst")?.all("gd") ?? [] {
            if let n = x["name"], let f = x["fmla"], f.hasPrefix("val "), let v = Double(f.dropFirst(4).trimmingCharacters(in: .whitespaces)) { adj[n] = v }
        }
        return preset(g?["prst"] ?? "rect", w, h, adj)
    }

    /// Дуга эллипса; углы в градусах по часовой стрелке (ось y вниз)
    private static func arc(_ m: CGMutablePath, _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ st: Double, _ sw: Double, move: Bool = false) {
        let n = max(1, Int((abs(sw) / 45).rounded(.up)))
        var a: Double = st * .pi / 180
        let d: Double = sw * .pi / 180 / Double(n)
        let k: Double = 4.0 / 3.0 * tan(d / 4)
        func at(_ u: Double, _ v: Double) -> CGPoint { P(cx + rx * u, cy + ry * v) }
        let p0 = at(cos(a), sin(a))
        if move || m.isEmpty { m.move(to: p0) } else { m.addLine(to: p0) }
        for _ in 0..<n {
            let b: Double = a + d
            let ca: Double = cos(a), sa: Double = sin(a), cb: Double = cos(b), sb: Double = sin(b)
            m.addCurve(to: at(cb, sb), control1: at(ca - k * sa, sa + k * ca), control2: at(cb + k * sb, sb - k * cb))
            a = b
        }
    }

    // Формул в фигуре бывает больше сотни, а рисуется она при каждом движении мыши: готовые контуры запоминаются
    private struct Key: Hashable { let name: String; let w: Double, h: Double; let adj: [String: Double] }
    private static var cache: [Key: Geo] = [:]
    private static let lock = NSLock()

    /// Контур по имени: стандартная фигура или своя («own:…»). Неизвестная рисуется прямоугольником, в файле остаётся собой
    static func preset(_ name: String, _ w: Double, _ h: Double, _ adj: [String: Double]) -> Geo {
        guard let d = Shapes.presets[name] ?? Shapes.own[name]?.node else {
            let r = R(0, 0, w, h)
            return Geo(parts: [.init(path: CGPath(rect: r, transform: nil))], text: r)
        }
        let k = Key(name: name, w: w, h: h, adj: adj)
        lock.lock()
        let old = cache[k]
        lock.unlock()
        if let g = old { return g }
        let g = custom(d, w, h, adj)
        lock.lock()
        if cache.count > 3000 { cache = [:] }
        cache[k] = g
        lock.unlock()
        return g
    }

    // MARK: Произвольный контур

    private static func custom(_ c: XNode, _ w: Double, _ h: Double, _ adj: [String: Double] = [:]) -> Geo {
        let W = max(w * 12700, 1), H = max(h * 12700, 1), s = min(W, H)
        var v: [String: Double] = ["w": W, "h": H, "l": 0, "t": 0, "r": W, "b": H, "hc": W / 2, "vc": H / 2, "ss": s, "ls": max(W, H),
                                   "cd2": 10800000, "cd4": 5400000, "cd8": 2700000, "3cd4": 16200000, "3cd8": 8100000, "5cd8": 13500000, "7cd8": 18900000]
        for d in [2, 3, 4, 5, 6, 8, 10, 12, 16, 32] { v["wd\(d)"] = W / Double(d); v["hd\(d)"] = H / Double(d); v["ssd\(d)"] = s / Double(d) }
        func val(_ x: String?) -> Double { guard let x = x else { return 0 }; return v[x] ?? Double(x) ?? 0 }
        let rad = Double.pi / 180 / 60000
        let own = c.first("avLst")?.all("gd") ?? []
        for (i, g) in (own + (c.first("gdLst")?.all("gd") ?? [])).enumerated() {
            guard let n = g["name"], let f = g["fmla"] else { continue }
            if i < own.count, let a = adj[n] { v[n] = a; continue }      // величина, заданная в файле, вместо обычной
            let t = f.split(separator: " ").map(String.init)
            let x = val(t.count > 1 ? t[1] : nil), y = val(t.count > 2 ? t[2] : nil), z = val(t.count > 3 ? t[3] : nil)
            var r = 0.0
            switch t.first ?? "" {
            case "val": r = x
            case "*/": r = z == 0 ? 0 : x * y / z
            case "+-": r = x + y - z
            case "+/": r = z == 0 ? 0 : (x + y) / z
            case "?:": r = x > 0 ? y : z
            case "abs": r = abs(x)
            case "at2": r = atan2(y, x) / rad
            case "cat2": r = x * cos(atan2(z, y))
            case "sat2": r = x * sin(atan2(z, y))
            case "cos": r = x * cos(y * rad)
            case "sin": r = x * sin(y * rad)
            case "tan": r = x * tan(y * rad)
            case "max": r = max(x, y)
            case "min": r = min(x, y)
            case "mod": r = (x * x + y * y + z * z).squareRoot()
            case "pin": r = min(max(y, x), z)
            case "sqrt": r = max(0, x).squareRoot()
            default: break
            }
            v[n] = r
        }
        var parts: [Geo.Part] = []
        for p in c.first("pathLst")?.all("path") ?? [] {
            let pw = p.dbl("w") ?? 0, ph = p.dbl("h") ?? 0
            let kx = pw > 0 ? w / pw : 1 / 12700, ky = ph > 0 ? h / ph : 1 / 12700
            let m = CGMutablePath()
            var cur = (0.0, 0.0)
            func pts(_ n: XNode) -> [CGPoint] {
                n.all("pt").map { q in cur = (val(q["x"]), val(q["y"])); return P(cur.0 * kx, cur.1 * ky) }
            }
            for n in p.elements {
                switch n.local {
                case "moveTo": if let a = pts(n).first { m.move(to: a) }
                case "lnTo": if let a = pts(n).first, !m.isEmpty { m.addLine(to: a) }
                case "cubicBezTo": let a = pts(n); if a.count == 3, !m.isEmpty { m.addCurve(to: a[2], control1: a[0], control2: a[1]) }
                case "quadBezTo": let a = pts(n); if a.count == 2, !m.isEmpty { m.addQuadCurve(to: a[1], control: a[0]) }
                case "arcTo":
                    let rx = val(n["wR"]), ry = val(n["hR"]), st = val(n["stAng"]) * rad, sw = val(n["swAng"]) * rad
                    // углы заданы «зрительно»: переводим в параметр эллипса
                    func par(_ a: Double) -> Double { rx > 0 && ry > 0 ? atan2(rx * sin(a), ry * cos(a)) : a }
                    let p0 = par(st)
                    var dp = par(st + sw) - p0
                    if sw > 0 { while dp <= 1e-9 { dp += 2 * .pi } } else if sw < 0 { while dp >= -1e-9 { dp -= 2 * .pi } }
                    if abs(sw) >= 2 * .pi - 1e-6 { dp = sw > 0 ? 2 * .pi : -2 * .pi }
                    let cx = cur.0 - rx * cos(p0), cy = cur.1 - ry * sin(p0)
                    if !m.isEmpty, sw != 0 { arc(m, cx * kx, cy * ky, rx * kx, ry * ky, p0 * 180 / .pi, dp * 180 / .pi) }
                    cur = (cx + rx * cos(p0 + dp), cy + ry * sin(p0 + dp))
                case "close": if !m.isEmpty { m.closeSubpath() }
                default: break
                }
            }
            let shades: [String: Double] = ["lighten": 0.4, "lightenLess": 0.2, "darken": -0.4, "darkenLess": -0.2]
            let shade: Double = shades[p["fill"] ?? ""] ?? 0
            parts.append(.init(path: m, fill: p["fill"] != "none", stroke: p.flag("stroke") ?? true, shade: shade))
        }
        var text = R(0, 0, w, h)
        if let r = c.first("rect") {
            let l = val(r["l"]) / 12700, t = val(r["t"]) / 12700, rr = val(r["r"]) / 12700, b = val(r["b"]) / 12700
            if rr > l, b > t { text = R(l, t, rr - l, b - t) }
        }
        return Geo(parts: parts, text: text)
    }
}
