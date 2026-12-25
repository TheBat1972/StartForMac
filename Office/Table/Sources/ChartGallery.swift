// Выбор вида диаграммы: семейства с крупными образцами и рекомендуемые, нарисованные по данным самого листа.
import AppKit
import SwiftUI

/// Простой рисованный образец 40 × 30: настоящая диаграмма в таком размере мельчит и теряется
enum ChartSketch {
    private static var made: [String: NSImage] = [:]
    static func image(_ k: ChartKind, _ st: Styles, _ zoom: CGFloat = 1) -> NSImage {
        let a = st.theme("accent1"), b = st.theme("accent2"), c = st.theme("accent3"), key = k.rawValue + a.hex + b.hex + c.hex + String(Double(zoom))
        if let i = made[key] { return i }
        let i = NSImage(size: NSSize(width: 40 * zoom, height: 30 * zoom), flipped: true) { _ in
            if let g = NSGraphicsContext.current?.cgContext { g.scaleBy(x: zoom, y: zoom); draw(k, g, a, b, c) }
            return true
        }
        made[key] = i
        return i
    }
    private static func draw(_ k: ChartKind, _ g: CGContext, _ ca: RGBA, _ cb: RGBA, _ cc: RGBA) {
        let a = ca.cg, b = cb.cg, c = cc.cg, gray = NSColor(white: 0.6, alpha: 1).cgColor
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ q: CGColor) {
            g.setFillColor(q); g.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(0.8, CGFloat(min(w, h) / 2)), cornerHeight: min(0.8, CGFloat(min(w, h) / 2)), transform: nil)); g.fillPath()
        }
        func points(_ l: [(Double, Double)]) -> [CGPoint] { l.map { CGPoint(x: $0.0, y: $0.1) } }
        func shape(_ l: [(Double, Double)], _ q: CGColor) { g.setFillColor(q); g.addLines(between: points(l)); g.closePath(); g.fillPath() }
        func line(_ l: [(Double, Double)], _ q: CGColor, _ w: Double = 2.6) {
            g.setStrokeColor(q); g.setLineWidth(CGFloat(w)); g.setLineCap(.round); g.setLineJoin(.round)
            g.addLines(between: points(l)); g.strokePath()
        }
        func curve(_ l: [(Double, Double)], _ q: CGColor) {
            let p = points(l)
            g.setStrokeColor(q); g.setLineWidth(2.4); g.setLineCap(.round); g.move(to: p[0])
            for i in 1..<p.count { let m = (p[i - 1].x + p[i].x) / 2; g.addCurve(to: p[i], control1: CGPoint(x: m, y: p[i - 1].y), control2: CGPoint(x: m, y: p[i].y)) }
            g.strokePath()
        }
        func hill(_ l: [(Double, Double)], _ q: CGColor) { shape([(2, 28)] + l + [(38, 28)], q) }
        func dots(_ l: [(Double, Double)], _ q: CGColor, _ r: Double = 2.7) { g.setFillColor(q); for p in l { g.fillEllipse(in: CGRect(x: p.0 - r, y: p.1 - r, width: r * 2, height: r * 2)) } }
        func slice(_ from: Double, _ to: Double, _ q: CGColor, _ hole: Double, _ x: Double = 20, _ r: Double = 13.8) {
            let f = (from - 90) * Double.pi / 180, t = (to - 90) * Double.pi / 180, m = (f + t) / 2, o = CGPoint(x: x + cos(m) * 0.7, y: 15 + sin(m) * 0.7)
            g.setFillColor(q)
            if hole > 0 {
                g.addArc(center: o, radius: CGFloat(r), startAngle: CGFloat(f), endAngle: CGFloat(t), clockwise: false)
                g.addArc(center: o, radius: CGFloat(hole), startAngle: CGFloat(t), endAngle: CGFloat(f), clockwise: true)
            } else { g.move(to: o); g.addArc(center: o, radius: CGFloat(r), startAngle: CGFloat(f), endAngle: CGFloat(t), clockwise: false) }
            g.closePath(); g.fillPath()
        }
        /// Брусок с верхом и боком
        func cube(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ q: RGBA, _ d: Double = 3) {
            shape([(x + w, y), (x + w + d, y - d * 0.7), (x + w + d, y + h - d * 0.7), (x + w, y + h)], ChartArt.tone(q, 0.68).cg)
            shape([(x, y), (x + d, y - d * 0.7), (x + w + d, y - d * 0.7), (x + w, y)], ChartArt.tone(q, 1.3).cg)
            g.setFillColor(q.cg); g.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        func ribbon(_ l: [(Double, Double)], _ q: RGBA) {
            for i in 1..<l.count { let u = l[i - 1], v = l[i]; shape([(u.0, u.1), (v.0, v.1), (v.0 + 4, v.1 - 3), (u.0 + 4, u.1 - 3)], ChartArt.tone(q, v.1 > u.1 ? 0.75 : 1.1).cg) }
        }
        func mound(_ l: [(Double, Double)], _ q: RGBA, _ floor: Double = 28) {
            let e = l[l.count - 1]
            shape([(e.0, e.1), (e.0 + 4, e.1 - 3), (e.0 + 4, floor - 3), (e.0, floor)], ChartArt.tone(q, 0.65).cg)
            for i in 1..<l.count { let u = l[i - 1], v = l[i]; shape([(u.0, u.1), (v.0, v.1), (v.0 + 4, v.1 - 3), (u.0 + 4, u.1 - 3)], ChartArt.tone(q, 1.3).cg) }
            shape([(l[0].0, floor)] + l + [(e.0, floor)], q.cg)
        }
        func web(_ r: Double) -> [(Double, Double)] { (0..<5).map { i in let w = (Double(i) * 72 - 90) * Double.pi / 180; return (20 + cos(w) * r, 16 + sin(w) * r) } }
        func star(_ l: [Double]) -> [(Double, Double)] { l.enumerated().map { q in let w = (Double(q.offset) * 72 - 90) * Double.pi / 180; return (20 + cos(w) * q.element, 16 + sin(w) * q.element) } }
        func loop(_ l: [(Double, Double)], _ q: CGColor, _ w: Double) { line(l + [l[0]], q, w) }

        if [.bar, .barStack, .barFull, .bar3, .barStack3, .barFull3].contains(k) || k.xy { box(1.2, 1, 1.1, 28.3, gray) }
        if !k.flat, !k.round, !k.sheetlike, !k.tree, k != .funnel, k != .map, ChartGroup.of(k) != .other || k.stocks { box(1, 28.2, 38, 1.1, gray) }
        let up: [(Double, Double)] = [(4, 19), (14, 9), (24, 15), (36, 4)], low: [(Double, Double)] = [(4, 25), (14, 19), (24, 22.5), (36, 13)]
        let pairs: [(Double, Double)] = [(8, 5), (11, 7), (13, 9), (16, 10.5)], shares: [Double] = [16, 11, 18, 14]
        switch k {
        case .column:
            let l: [(Double, Double)] = [(10, 16), (20, 13), (18, 26)]
            for (i, v) in l.enumerated() { let x = 3 + Double(i) * 12.2; box(x, 28 - v.0, 5.2, v.0, a); box(x + 5.6, 28 - v.1, 5.2, v.1, b) }
        case .columnStack: for (i, v) in pairs.enumerated() { let x = 3 + Double(i) * 9.1; box(x, 28 - v.0, 7, v.0, a); box(x, 28 - v.0 - v.1, 7, v.1, b) }
        case .columnFull: for (i, v) in shares.enumerated() { let x = 3 + Double(i) * 9.1; box(x, 28 - v, 7, v, a); box(x, 1.5, 7, 26.5 - v, b) }
        case .column3:
            let l: [(Double, Double)] = [(10, 15), (19, 13), (17, 24)]
            for (i, v) in l.enumerated() { let x = 2.5 + Double(i) * 12.4; cube(x, 28 - v.0, 4.4, v.0, ca, 2.6); cube(x + 4.4, 28 - v.1, 4.4, v.1, cb, 2.6) }
        case .columnStack3: for (i, v) in pairs.enumerated() { let x = 2.5 + Double(i) * 9.3; cube(x, 28 - v.0, 5.6, v.0, ca, 2.8); cube(x, 28 - v.0 - v.1, 5.6, v.1, cb, 2.8) }
        case .columnFull3: for (i, v) in shares.enumerated() { let x = 2.5 + Double(i) * 9.3; cube(x, 28 - v, 5.6, v, ca, 2.8); cube(x, 3, 5.6, 25 - v, cb, 2.8) }
        case .columnDeep:
            for (i, v) in [18.0, 14, 21].enumerated() { cube(8.5 + Double(i) * 9.8, 23.5 - v, 5.6, v, cb, 2.6) }
            for (i, v) in [8.0, 13, 10].enumerated() { cube(2.5 + Double(i) * 9.8, 28 - v, 5.6, v, ca, 2.6) }
        case .bar:
            let l: [(Double, Double)] = [(34, 24), (18, 27), (13, 20)]
            for (i, v) in l.enumerated() { let y = 1.4 + Double(i) * 9.2; box(2.6, y, v.0, 4, a); box(2.6, y + 4.2, v.1, 4, b) }
        case .barStack, .barStack3:
            let l: [(Double, Double)] = [(8, 6), (13, 8), (16, 12), (19, 14)]
            for (i, v) in l.enumerated() { let y = 22.4 - Double(i) * 7; if k == .barStack { box(2.6, y, v.0, 5.6, a); box(2.6 + v.0, y, v.1, 5.6, b) } else { cube(2.6, y + 2, v.0, 4, ca, 2.4); cube(2.6 + v.0, y + 2, v.1, 4, cb, 2.4) } }
        case .barFull, .barFull3:
            for (i, v) in [14.0, 23, 17, 20].enumerated() { let y = 22.4 - Double(i) * 7; if k == .barFull { box(2.6, y, v, 5.6, a); box(2.6 + v, y, 35.4 - v, 5.6, b) } else { cube(2.6, y + 2, v, 4, ca, 2.4); cube(2.6 + v, y + 2, 32.5 - v, 4, cb, 2.4) } }
        case .bar3:
            let l: [(Double, Double)] = [(13, 19), (18, 25), (32, 23)]
            for (i, v) in l.enumerated() { let y = 21 - Double(i) * 9.2; cube(2.6, y + 4, v.1, 3.4, cb, 2.2); cube(2.6, y + 0.6, v.0, 3.4, ca, 2.2) }
        case .line: line(up, a); line(low, b)
        case .lineMark: line(up, a); line(low, b); dots(up, a); dots(low, b)
        case .lineStack, .lineMarkStack:
            let u: [(Double, Double)] = [(4, 16), (14, 11), (24, 12), (36, 3)], v: [(Double, Double)] = [(4, 23), (14, 20), (24, 21), (36, 14)]
            line(u, b); line(v, a); if k == .lineMarkStack { dots(u, b); dots(v, a) }
        case .lineFull, .lineMarkFull:
            let u: [(Double, Double)] = [(4, 3.5), (14, 3.5), (24, 3.5), (36, 3.5)], v: [(Double, Double)] = [(4, 20), (14, 13), (24, 17), (36, 11)]
            line(u, b); line(v, a); if k == .lineMarkFull { dots(u, b); dots(v, a) }
        case .line3: ribbon([(8, 14), (17, 7), (25, 11), (34, 5)], cb); ribbon([(2.5, 24), (12, 17), (21, 21), (31, 13)], ca)
        case .area: hill([(2, 16), (12, 8), (22, 13), (38, 2)], a); hill([(2, 23), (12, 17), (22, 21), (38, 12)], b)
        case .areaStack: hill([(2, 14), (12, 9), (24, 7), (38, 2)], b); hill([(2, 21), (12, 18), (24, 19), (38, 13)], a)
        case .areaFull: hill([(2, 2), (38, 2)], b); hill([(2, 19), (12, 13), (24, 17), (38, 10)], a)
        case .area3: mound([(7, 14), (16, 7), (25, 11), (35, 5)], cb, 24.5); mound([(2, 23), (12, 17), (21, 20), (31, 14)], ca)
        case .areaStack3: mound([(2, 15), (12, 10), (23, 9), (34, 4)], cb); mound([(2, 22), (12, 19), (23, 20), (34, 14)], ca)
        case .areaFull3: mound([(2, 4), (34, 4)], cb); mound([(2, 19), (12, 14), (23, 18), (34, 12)], ca)
        case .pie: slice(0, 170, a, 0); slice(170, 280, b, 0); slice(280, 360, c, 0)
        case .doughnut: slice(0, 170, a, 7); slice(170, 280, b, 7); slice(280, 360, c, 7)
        case .pie3:
            func cake(_ from: Double, _ to: Double, _ q: CGColor, _ d: Double) {
                let l = (0...20).map { i -> (Double, Double) in let w = (from + (to - from) * Double(i) / 20) * Double.pi / 180; return (20 + cos(w) * 17.5, 12.5 + d + sin(w) * 10) }
                shape([(20, 12.5 + d)] + l, q)
            }
            for d in [5.0, 4, 3, 2, 1] { cake(-90, 60, ChartArt.tone(ca, 0.65).cg, d); cake(60, 180, ChartArt.tone(cb, 0.65).cg, d) }
            cake(-90, 60, a, 0); cake(60, 180, b, 0); cake(180, 270, c, 0)
        case .pieOf, .barOf:
            slice(125, 270, a, 0, 12, 11); slice(270, 415, b, 0, 12, 11); slice(55, 125, gray, 0, 12, 11)
            line([(21, 9), (31, 7)], gray, 0.8); line([(21, 21), (31, 23)], gray, 0.8)
            if k == .pieOf { slice(0, 200, c, 0, 32, 7); slice(200, 360, ChartArt.tone(ca, 1.4).cg, 0, 32, 7) } else { box(28.5, 6.5, 8, 10, c); box(28.5, 16.5, 8, 7, ChartArt.tone(ca, 1.4).cg) }
        case .scatter: dots([(8, 22), (15, 13), (25, 18), (33, 5)], a); dots([(16, 23.5), (20, 6), (28, 11), (35, 14)], b)
        case .scatterSmoothDots, .scatterSmooth:
            let l: [(Double, Double)] = [(6, 23), (16, 8), (26, 19), (36, 4)]
            curve(l, a); if k == .scatterSmoothDots { dots(l, b) }
        case .scatterLineDots, .scatterLine:
            let l: [(Double, Double)] = [(6, 23), (16, 8), (26, 19), (36, 4)]
            line(l, a, 2.3); if k == .scatterLineDots { dots(l, b) }
        case .bubble: dots([(12, 19)], a, 6.5); dots([(27, 9)], b, 7.5); dots([(31, 22)], c, 4)
        case .bubble3:
            let l: [(Double, Double, Double, RGBA)] = [(12, 19, 6.5, ca), (27, 9, 7.5, cb), (31, 22, 4, cc)]
            for (x, y, r, q) in l { dots([(x, y)], ChartArt.tone(q, 0.7).cg, r); dots([(x - r * 0.12, y - r * 0.12)], q.cg, r * 0.86); dots([(x - r * 0.35, y - r * 0.35)], ChartArt.tone(q, 1.65).cg, r * 0.3) }
        case .comboLine, .comboSecond:
            for (i, v) in [9.0, 14, 11, 18].enumerated() { box(3 + Double(i) * 9.1, 28 - v, 7, v, a) }
            line([(6, 12), (15.5, 5), (24.5, 9), (34, 3)], b, 2.4)
            if k == .comboSecond { box(38.3, 1, 1.1, 28.3, b) }
        case .comboArea:
            hill([(2, 15), (12, 9), (22, 13), (38, 3)], b)
            for (i, v) in [7.0, 11, 9, 14].enumerated() { box(4.5 + Double(i) * 8.8, 28 - v, 5, v, a) }
        case .stock, .stockVolume:
            if k == .stockVolume { for (i, v) in [7.0, 10, 6, 9].enumerated() { box(4 + Double(i) * 9, 28 - v, 6, v, ChartArt.tone(ca, 1.5).cg) } }
            let l: [(Double, Double, Double)] = [(9, 23, 17), (4, 17, 8), (8, 20, 13), (2, 14, 5)]
            for (i, v) in l.enumerated() { let x = 7 + Double(i) * 9; line([(x, v.0), (x, v.1)], gray, 1.6); line([(x, v.2), (x + 3, v.2)], a, 2.4) }
        case .stockOpen, .stockVolumeOpen:
            if k == .stockVolumeOpen { for (i, v) in [7.0, 10, 6, 9].enumerated() { box(4 + Double(i) * 9, 28 - v, 6, v, ChartArt.tone(ca, 1.5).cg) } }
            let l: [(Double, Double, Double, Double)] = [(8, 24, 12, 20), (3, 19, 7, 15), (7, 21, 10, 17), (1, 14, 4, 10)], tones = [a, b, a, b]
            for (i, v) in l.enumerated() { let x = 7 + Double(i) * 9; line([(x, v.0), (x, v.1)], gray, 1.6); box(x - 2.4, v.2, 4.8, v.3 - v.2, tones[i]) }
        case .surface, .surfaceWire:
            let l: [[(Double, Double)]] = [[(12, 13), (20, 6), (29, 9), (38, 5)], [(7, 19), (16, 11), (24, 15), (34, 10)], [(2, 26), (11, 20), (20, 23), (29, 17)]], tones = [ca, cb, cc]
            for r in 0..<2 { for i in 0..<3 {
                let q = [l[r][i], l[r][i + 1], l[r + 1][i + 1], l[r + 1][i]], t = tones[(r + i) % 3]
                if k == .surface { shape(q, ChartArt.tone(t, i == 1 ? 0.85 : 1.1).cg) }
                loop(q, k == .surface ? NSColor(white: 1, alpha: 0.7).cgColor : t.cg, k == .surface ? 0.7 : 1.3)
            } }
        case .contour: box(3, 2, 34, 26, a); g.setFillColor(b); g.fillEllipse(in: CGRect(x: 7, y: 5, width: 25, height: 20)); g.setFillColor(c); g.fillEllipse(in: CGRect(x: 13, y: 9, width: 13, height: 11))
        case .contourWire:
            for (q, r) in [(a, CGRect(x: 3, y: 2, width: 34, height: 26)), (b, CGRect(x: 8, y: 6, width: 24, height: 18)), (c, CGRect(x: 14, y: 10.5, width: 12, height: 9))] { g.setStrokeColor(q); g.setLineWidth(2); g.strokeEllipse(in: r) }
        case .waterfall:
            box(3, 14, 6, 14, a); box(11, 7, 6, 7, a); box(19, 7, 6, 11, b); box(27, 11, 6, 7, a)
            line([(9, 14), (11, 14)], gray, 0.8); line([(17, 7), (19, 7)], gray, 0.8); line([(25, 18), (27, 18)], gray, 0.8)
            box(34.5, 11, 4, 17, c)
        case .funnel: for (i, w) in [36.0, 27, 19, 12, 7].enumerated() { box(20 - w / 2, 1.5 + Double(i) * 5.6, w, 4.8, [a, a, a, a, b][i]) }
        case .treemap:
            box(2, 1.5, 18, 27, a); box(21, 1.5, 17, 15, b); box(21, 17.5, 9.5, 11, c); box(31.5, 17.5, 6.5, 11, ChartArt.tone(ca, 1.4).cg)
            let w = NSColor(white: 1, alpha: 0.8).cgColor; box(2, 15, 18, 0.8, w); box(11, 15, 0.8, 13.5, w); box(29, 1.5, 0.8, 15, w)
        case .sunburst:
            slice(0, 170, ChartArt.tone(ca, 1.3).cg, 9.5); slice(170, 280, ChartArt.tone(cb, 1.3).cg, 9.5)
            slice(0, 170, a, 4, 20, 9); slice(170, 280, b, 4, 20, 9); slice(280, 360, c, 4, 20, 9)
        case .histogram: for (i, v) in [5.0, 12, 21, 26, 17, 8, 3].enumerated() { box(3 + Double(i) * 5, 28 - v, 4.7, v, a) }
        case .pareto:
            for (i, v) in [22.0, 15, 9, 5, 3].enumerated() { box(3 + Double(i) * 7, 28 - v, 6.6, v, a) }
            line([(6, 13), (13, 7), (20, 4), (27, 2.6), (35, 2)], b, 2.2)
        case .box:
            let l: [(Double, Double, Double, Double, Double)] = [(3, 9, 15, 20, 26), (6, 11, 14, 22, 27), (1.5, 5, 10, 15, 21)], q = [a, b, c]
            for (i, v) in l.enumerated() { let x = 8 + Double(i) * 12; line([(x, v.0), (x, v.4)], gray, 1.4); box(x - 4, v.1, 8, v.3 - v.1, q[i]); box(x - 4, v.2 - 0.5, 8, 1.2, NSColor.white.cgColor) }
        case .map:
            shape([(3, 9), (10, 3), (18, 7), (16, 15), (8, 20), (4, 16)], a); shape([(18, 7), (28, 3), (37, 8), (34, 14), (25, 16), (16, 15)], ChartArt.tone(ca, 1.45).cg)
            shape([(8, 20), (16, 15), (25, 16), (27, 24), (18, 28), (11, 26)], ChartArt.tone(ca, 1.7).cg); shape([(25, 16), (34, 14), (36, 21), (27, 24)], ChartArt.tone(ca, 0.8).cg)
        case .radar, .radarMark, .radarFill:
            loop(web(14), gray, 0.8); loop(web(7), gray, 0.6)
            let u = star([12, 8, 11, 6, 10]), v = star([6, 11, 5, 10, 5])
            if k == .radarFill { shape(u, ca.withAlpha(0.65).cg); shape(v, cb.withAlpha(0.65).cg) } else { loop(u, a, 2); loop(v, b, 2); if k == .radarMark { dots(u, a, 2); dots(v, b, 2) } }
        }
    }
}
private extension RGBA { func withAlpha(_ x: Double) -> RGBA { var c = self; c.a = x; return c } }

/// Семейства диаграмм в два ряда; каждое открывает свои виды
struct ChartGroups: View {
    @ObservedObject var e: Editor
    let now: ChartKind?, pick: (ChartKind) -> Void
    var body: some View {
        LazyHGrid(rows: [GridItem(.fixed(32), spacing: 2), GridItem(.fixed(32), spacing: 2)], spacing: 2) {
            ForEach(ChartGroup.allCases, id: \.self) { g in ChartGroupTile(g: g, st: e.book.styles, now: now, pick: pick) }
        }.frame(height: 66)
    }
}
private struct ChartGroupTile: View {
    let g: ChartGroup, st: Styles, now: ChartKind?, pick: (ChartKind) -> Void
    @State private var open = false
    private var mine: ChartKind? { now.flatMap { k in g.parts.contains { $0.kinds.contains(k) } ? k : nil } }
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 2) {
                Image(nsImage: ChartSketch.image(mine ?? g.parts[0].kinds[0], st)).frame(width: 40, height: 30)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.secondary)
            }.padding(.horizontal, 3).padding(.vertical, 1)
        }
        .buttonStyle(RibbonButton(on: open || mine != nil, tint: Tint.green)).help(T(g.title))
        .popover(isPresented: $open, arrowEdge: .bottom) { ChartKindsPanel(g: g, st: st, now: now, pick: pick) }
    }
}
private struct ChartKindsPanel: View {
    let g: ChartGroup, st: Styles, now: ChartKind?, pick: (ChartKind) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(g.parts, id: \.title) { p in
                Text(T(p.title)).font(.system(size: 12, weight: .semibold)).padding(.leading, 4)
                HStack(alignment: .top, spacing: 4) {
                    ForEach(p.kinds, id: \.self) { k in
                        Button { dismiss(); pick(k) } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: ChartSketch.image(k, st, 1.7)).frame(width: 68, height: 51)
                                Text(T(k.title)).font(.system(size: 10)).multilineTextAlignment(.center).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                            }.frame(width: 100, alignment: .top).frame(minHeight: 92, alignment: .top).padding(5)
                        }.buttonStyle(RibbonButton(on: now == k, tint: Tint.green)).help(T(k.needs ?? k.title))
                    }
                }
                if p.title != g.parts.last?.title { Divider() }
            }
        }.padding(10)
    }
}

// MARK: Рекомендуемые

extension Editor {
    /// Диаграмма по выделенным данным, нарисованная без правки книги
    func chartSample(_ k: ChartKind, _ l: [Area]) -> ChartArt? {
        let s = sheet
        var feed = ChartFeed(book: book, sheet: s), x = ChartSpec()
        x.kind = k
        switch chartPlan(s, l, across: nil, kind: k, group: k.folds) {
        case .ready(let q): x.list = q
        case .fold(let f): let q = book.mock(f); x.list = q.list; feed.extra = q.extra
        }
        guard x.list.contains(where: { (feed.nums($0.vals) ?? []).contains { $0 != nil } }), let fit = ChartSpec.fitted(x.list, k, feed) else { return nil }
        x.list = fit
        dressChart(&x, feed)
        return ChartArt(x.build(feed), feed)
    }
    /// Какие виды подходят этим данным и чем хороши
    func chartIdeas(_ l: [Area]) -> [(kind: ChartKind, why: String)] {
        guard let p = chartSample(.column, l)?.plots.first, let first = p.list.first else { return chartSample(.scatter, l) == nil ? [] : [(kind: .scatter, why: "Связь двух величин")] }
        let rows = p.list.count, n = p.list.map { $0.vals.count }.max() ?? 0, v = p.list.flatMap { $0.vals.compactMap { $0 } }, minus = v.contains { $0 < 0 }
        let long = (first.cats.map { $0.count }.max() ?? 0) > 14
        let times = ["янв", "фев", "мар", "апр", "май", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек", "jan", "feb", "apr", "jun", "jul", "aug", "sep", "oct", "nov", "dec", "кварт", "quarter"]
        func timely(_ s: String) -> Bool { let t = s.lowercased(); return times.contains { t.hasPrefix($0) || t.contains($0 + "т") && t.contains("кварт") } || (Int(t).map { $0 > 1900 && $0 < 2100 } ?? false) || (t.filter { $0 == "." || $0 == "/" }.count == 2 && t.first?.isNumber == true) }
        let time = n > 2 && first.cats.filter { timely($0) }.count * 3 > n * 2, none = first.cats.allSatisfy { $0.isEmpty }
        /// Ряды разной величины на одной шкале не видны
        let tops = p.list.map { $0.vals.compactMap { $0.map { abs($0) } }.max() ?? 0 }.filter { $0 > 0 }, uneven = rows > 1 && (tops.max() ?? 1) / max(1e-12, tops.min() ?? 1) > 10
        var out: [(kind: ChartKind, why: String)] = []
        func add(_ k: ChartKind, _ w: String) { if !out.contains(where: { $0.kind == k }) { out.append((kind: k, why: w)) } }
        if Atlas.shared.phase == .ready, n > 1, Atlas.shared.layer(first.cats).hits * 5 >= n * 3 { add(.map, "Где больше, а где меньше: места видны сразу") }
        if uneven { add(.comboSecond, "Величины разного порядка: у каждой своя шкала") }
        if time {
            add(n > 24 ? .line : .lineMark, "Как меняется со временем")
            if !uneven { add(.column, "Сравнить периоды") }
            if rows > 1, !minus { add(.areaStack, "Общий объём и вклад каждого ряда") }
            if rows == 1 { add(.area, "Размах изменений со временем") }
        }
        if none, rows > 1 { add(.scatter, "Связь двух величин") }
        if long || n > 9 { add(.bar, "Длинные подписи читаются целиком") }
        if !uneven { add(.column, "Сравнить значения") }
        if rows == 1, ChartSpec.guessTotals(first.cats).count > 0 || minus, n > 2 { add(.waterfall, "Из чего сложился итог: что прибавило, что убавило") }
        if rows == 1, !minus, n > 2, n <= 8, !time, first.vals.compactMap({ $0 }) == first.vals.compactMap({ $0 }).sorted(by: >) { add(.funnel, "Сколько остаётся на каждом шаге") }
        if rows == 1, !minus, n > 1, n <= 8, !time { add(.pie, "Доли целого"); add(.doughnut, "Доли целого") }
        if rows == 1, !minus, n > 8, n <= 16, !time { add(.barOf, "Доли целого, мелкие вынесены отдельно") }
        if rows > 1, !minus, !uneven { add(.columnStack, "Итог и из чего он сложен"); add(.columnFull, "Как меняются доли") }
        if rows > 1, rows <= 5, n >= 3, n <= 10, !minus, !uneven, !time { add(.radar, "Сравнить по многим показателям") }
        if !time { add(.bar, "Сравнить значения") }
        if let q = chartSample(.treemap, l)?.extra, q.levels.count > 1 { add(.treemap, "Доли внутри групп"); add(.sunburst, "Доли внутри групп") }
        if let q = chartSample(.histogram, l)?.extra?.rows.first, q.vals.count > 20 { add(.histogram, "Какие значения встречаются чаще") }
        if rows == 1, !minus, n > 4, !time { add(.pareto, "Что даёт основную часть итога") }
        if rows > 1 { add(.line, "Ход каждого ряда"); add(.comboLine, "Последний ряд линией поверх столбцов") }
        if rows > 1, n > 2 { add(.scatter, "Связь двух величин") }
        return Array(out.prefix(12))
    }
}
final class ChartIdeas: ObservableObject {
    struct Item: Identifiable { let id: ChartKind, why: String, image: NSImage }
    let list: [Item]
    init(_ e: Editor) {
        guard let l = e.chartAreas else { list = []; return }
        list = e.chartIdeas(l).compactMap { q in
            guard let a = e.chartSample(q.kind, l) else { return nil }
            let i = NSImage(size: NSSize(width: 228, height: 142), flipped: true) { _ in
                // Рисуется в обычном размере и уменьшается: пропорции букв и линий как у готовой
                if let g = NSGraphicsContext.current?.cgContext { g.scaleBy(x: 0.57, y: 0.57); a.draw(g, 400, 249) }
                return true
            }
            return Item(id: q.kind, why: q.why, image: i)
        }
    }
}
private struct ChartIdeasPanel: View {
    let e: Editor
    @StateObject private var m: ChartIdeas
    @Environment(\.dismiss) private var dismiss
    init(e: Editor) { self.e = e; _m = StateObject(wrappedValue: ChartIdeas(e)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(T("Рекомендуемые диаграммы")).font(.system(size: 13, weight: .semibold))
            if m.list.isEmpty { Text(T("Поставьте курсор в таблицу с числами или выделите нужные столбцы")).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 300, alignment: .leading) } else {
                Text(T("Построены по вашим данным. Щёлкните, чтобы вставить")).font(.system(size: 11)).foregroundColor(.secondary)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.fixed(240)), GridItem(.fixed(240)), GridItem(.fixed(240))], alignment: .leading, spacing: 10) {
                        ForEach(m.list) { q in
                            Button { dismiss(); e.insertChart(q.id) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Image(nsImage: q.image).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line, lineWidth: 1))
                                    Text(T(q.id.title)).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                    Text(T(q.why)).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }.frame(width: 228, alignment: .leading).padding(6)
                            }.buttonStyle(RibbonButton(tint: Tint.green))
                        }
                    }
                }.frame(width: 746, height: m.list.count > 3 ? 440 : 226)
            }
        }.padding(14)
    }
}
struct ChartIdeasButton: View {
    @ObservedObject var e: Editor
    @State private var open = false
    var body: some View {
        Big(icon: "wand.and.stars", title: T("Рекомендуемые диаграммы"), tint: Tint.green) { open = true }
            .popover(isPresented: $open, arrowEdge: .bottom) { ChartIdeasPanel(e: e) }
    }
}
