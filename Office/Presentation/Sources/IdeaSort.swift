// Разбор сложного слайда: много отдельных фигур, надписей и значков складываются в блоки по смыслу.
// Карточка с заливкой, значок рядом с подписью, логотип, список — всё это определяется по местам на слайде. Здесь только расчёт, без файла.
import Foundation

struct Sorter {
    /// Предмет на слайде. kind: text, shape, pic. fill — есть заливка или линия. mark — кегль самого крупного текста
    struct Obj { var n = 0, kind = "shape", x = 0.0, y = 0.0, w = 0.0, h = 0.0, text = "", mark = 0.0, fill = false }
    /// Пункт: надписи сверху вниз и значок; dot — вместо значка просто точка
    struct Unit { var texts: [Int] = [], icon = -1, dot = false }
    struct Part { var x = 0.0, y = 0.0, w = 0.0, h = 0.0, head: [Int] = [], logo = -1, pics: [Int] = [], units: [Unit] = [], card = false }
    /// Чем оказались предметы; всё остальное было оформлением
    var title = -1, over: [Int] = [], sub: [Int] = [], parts: [Part] = [], pics: [Int] = [], keep: [Int] = [], bottom = 0.0, cover = false

    private static func inside(_ a: Obj, _ b: Obj) -> Bool { a.x + a.w / 2 > b.x && a.x + a.w / 2 < b.x + b.w && a.y + a.h / 2 > b.y && a.y + a.h / 2 < b.y + b.h && a.w * a.h < b.w * b.h }
    private static func lap(_ a0: Double, _ a1: Double, _ b0: Double, _ b1: Double) -> Double { max(0, min(a1, b1) - max(a0, b0)) / max(1, min(a1 - a0, b1 - b0)) }

    static func sort(_ l: [Obj], _ W: Double, _ H: Double, _ known: Int) -> Sorter? {
        var s = Sorter()
        let area = W * H
        var rest: [Obj] = []
        for o in l {
            // Подложка во весь слайд и строка внизу остаются как есть
            if o.kind != "text" && o.text.isEmpty && o.w * o.h > area * 0.80 { s.keep.append(o.n); continue }
            if o.y > H * 0.925 { s.keep.append(o.n); continue }
            rest.append(o)
        }
        // Карточка: фигура с заливкой, в которой есть надписи
        var cards: [Obj] = []
        for o in rest {
            if !o.fill || o.w * o.h < area * 0.018 { continue }
            var has = !o.text.isEmpty
            for q in rest { if q.n != o.n && !q.text.isEmpty && inside(q, o) { has = true } }
            if has { cards.append(o) }
        }
        // Карточка в карточке — это схема: связь частей держится на местах
        for c in cards { for q in cards { if q.n != c.n && inside(q, c) { return nil } } }
        func home(_ o: Obj) -> Int {
            var best = -1, size = 1e12
            for c in cards { if c.n != o.n && inside(o, c) && c.w * c.h < size { best = c.n; size = c.w * c.h } }
            return best
        }
        // Заголовок: самый крупный текст наверху вне карточек
        s.title = known
        if s.title < 0 {
            var top = 0.0
            for o in rest { if !o.text.isEmpty && !o.fill && o.y < H * 0.24 && o.text.count < 160 && home(o) < 0 && o.mark > top + 0.5 { top = o.mark; s.title = o.n } }
            if top < 15 { s.title = -1 }
        }
        if s.title < 0 && cards.isEmpty {
            // Обложка: главный текст заметно крупнее остального
            let l = rest.filter { !$0.text.isEmpty }.sorted { a, b in a.mark > b.mark }
            guard let t = l.first, t.mark >= 24, l.count == 1 || t.mark > l[1].mark * 1.35 else { return nil }
            s.title = t.n; s.cover = true
            for o in l {
                if o.n == t.n { continue }
                if s.sub.isEmpty && o.y >= t.y + t.h * 0.6 && o.y < t.y + t.h + H * 0.14 && lap(o.x, o.x + o.w, t.x, t.x + t.w) > 0.4 { s.sub.append(o.n) } else { s.keep.append(o.n) }
            }
            for o in rest { if o.kind == "pic" { if o.w * o.h < area * 0.03 && (o.y < H * 0.2 || o.y > H * 0.8) { s.keep.append(o.n) } else if o.w * o.h > area * 0.05 { s.pics.append(o.n) } } }
            s.bottom = t.y + t.h
            return s
        }
        if s.title >= 0, let t = rest.first(where: { $0.n == s.title }) {
            if t.y > H * 0.40 { return nil }
            s.bottom = t.y + t.h
            for o in rest {
                if o.n == t.n || o.text.isEmpty || o.fill || home(o) >= 0 { continue }
                if o.y + o.h <= t.y + t.h * 0.35 { s.over.append(o.n) } else if o.y < t.y + t.h + H * 0.05 && o.y > t.y + t.h * 0.5 && o.h < H * 0.16 && (o.w > W * 0.45 || abs(o.x - t.x) < W * 0.01) && o.mark < t.mark {
                    // Подзаголовок: сразу под заголовком и с тем же краем, а рядом с ним ничего не стоит
                    var alone = true
                    for q in rest { if q.n != o.n && q.n != t.n && !q.text.isEmpty && home(q) < 0 && lap(q.y, q.y + q.h, o.y, o.y + o.h) > 0.5 { alone = false } }
                    if alone && s.sub.isEmpty { s.sub.append(o.n); s.bottom = max(s.bottom, o.y + min(o.h, o.mark * 2.8)) }
                }
            }
        }
        let head = [s.title] + s.over + s.sub
        rest = rest.filter { !head.contains($0.n) }
        // Мелочь вокруг заголовка (черта, полоска) — оформление; логотип в углу остаётся
        for o in rest { if o.kind == "pic" && home(o) < 0 && o.y + o.h < max(s.bottom, H * 0.16) && o.w * o.h < area * 0.03 { s.keep.append(o.n) } }
        rest = rest.filter { !s.keep.contains($0.n) }

        var groups: [(card: Int, l: [Obj])] = cards.map { (card: $0.n, l: []) }
        var loose: [Obj] = []
        for o in rest {
            if let g = groups.firstIndex(where: { $0.card == o.n }) {
                if !o.text.isEmpty { var q = o; q.fill = false; groups[g].l.append(q) }
                continue
            }
            let c = home(o)
            if c >= 0, let g = groups.firstIndex(where: { $0.card == c }) { groups[g].l.append(o) } else { loose.append(o) }
        }
        for g in groups {
            guard let c = cards.first(where: { $0.n == g.card }) else { continue }
            if !g.l.contains(where: { !$0.text.isEmpty }) { continue }
            guard var p = part(g.l, area, W, H) else { return nil }
            p.x = c.x; p.y = c.y; p.w = c.w; p.h = c.h; p.card = true
            s.parts.append(p)
        }
        // Вне карточек: крупные рисунки сами по себе, надписи со значками — общий блок
        for o in loose { if o.kind == "pic" && o.w * o.h > area * 0.022 { s.pics.append(o.n) } }
        loose = loose.filter { !s.pics.contains($0.n) }
        if loose.contains(where: { !$0.text.isEmpty }) {
            guard var p = part(loose, area, W, H) else { return nil }
            // Рядом с карточками стрелки и подписи к ним — тоже схема
            if !s.parts.isEmpty && p.pics.count + (p.logo >= 0 ? 1 : 0) > 1 { return nil }
            let t = loose.filter { !$0.text.isEmpty }
            p.x = t.reduce(1e9) { min($0, $1.x) }; p.y = t.reduce(1e9) { min($0, $1.y) }
            p.w = t.reduce(0.0) { max($0, $1.x + $1.w) } - p.x; p.h = t.reduce(0.0) { max($0, $1.y + $1.h) } - p.y
            s.parts.append(p)
        }
        s.parts.sort { a, b in abs(a.y - b.y) > H * 0.04 ? a.y < b.y : a.x < b.x }
        let units = s.parts.reduce(0) { $0 + $1.units.count }
        guard !s.parts.isEmpty, s.parts.count <= 9, units <= 30, s.pics.count <= 6 else { return nil }
        return s
    }

    /// Содержимое одной карточки
    private static func part(_ l: [Obj], _ area: Double, _ W: Double, _ H: Double) -> Part? {
        var p = Part()
        var texts = l.filter { !$0.text.isEmpty }
        texts.sort { a, b in abs(a.y - b.y) > H * 0.015 ? a.y < b.y : a.x < b.x }
        for o in l { if o.kind == "pic" && o.w * o.h >= area * 0.022 { p.pics.append(o.n) } }
        // Значок: картинка вместе с кружком под ней, или просто точка
        var icons: [(pic: Int, x: Double, y: Double, w: Double, h: Double, dot: Bool)] = []
        for o in l { if o.kind == "pic" && o.w * o.h < area * 0.022 {
            var a = o
            for q in l { if q.kind == "shape" && q.text.isEmpty && inside(o, q) && q.w * q.h < area * 0.03 { a = q } }
            icons.append((pic: o.n, x: a.x, y: a.y, w: a.w, h: a.h, dot: false))
        } }
        for o in l { if o.kind == "shape" && o.text.isEmpty && o.w < W * 0.02 && o.h < H * 0.035 && abs(o.w - o.h) < max(o.w, o.h) * 0.4 { icons.append((pic: -1, x: o.x, y: o.y, w: o.w, h: o.h, dot: true)) } }
        // Короткая надпись в кружке — номер пункта: он не значок и не потеряется, но и отдельным пунктом не станет
        var pairs: [(d: Double, icon: Int, text: Int)] = []
        for (i, a) in icons.enumerated() {
            for (j, t) in texts.enumerated() {
                let gapX = t.x - (a.x + a.w), gapY = t.y - (a.y + a.h), mid = abs(t.y + t.h / 2 - a.y - a.h / 2)
                if gapX > -W * 0.02 && gapX < W * 0.05 && lap(a.y, a.y + a.h, t.y, t.y + t.h) > 0.5 { pairs.append((d: max(0, gapX) + mid * 0.5, icon: i, text: j)) }
                if gapY > -H * 0.02 && gapY < H * 0.09 && lap(a.x, a.x + a.w, t.x, t.x + t.w) > 0.7 { pairs.append((d: max(0, gapY) + 2 + (a.dot ? 60 : 0), icon: i, text: j)) }
            }
        }
        pairs.sort { $0.d < $1.d }
        var iconOf = [Int](repeating: -1, count: texts.count), taken: [Int] = []
        for q in pairs { if iconOf[q.text] < 0 && !taken.contains(q.icon) { iconOf[q.text] = q.icon; taken.append(q.icon) } }
        let marked = iconOf.filter { $0 >= 0 }.count
        var last: [Int] = []           // последняя надпись каждого пункта
        for (j, t) in texts.enumerated() {
            var near = -1, dist = 1e9
            for (u, k) in last.enumerated() {
                let q = texts[k], gap = t.y - (q.y + q.h)
                if lap(q.x, q.x + q.w, t.x, t.x + t.w) > 0.5 && gap < H * 0.07 && gap > -H * 0.06 && t.y > q.y && gap < dist { near = u; dist = gap }
            }
            if iconOf[j] >= 0 || near < 0 {
                if iconOf[j] < 0 && marked >= 2 && p.units.isEmpty { p.head.append(t.n); continue }
                var u = Unit(texts: [t.n])
                if iconOf[j] >= 0 { u.icon = icons[iconOf[j]].pic; u.dot = icons[iconOf[j]].dot }
                p.units.append(u); last.append(j)
            } else { p.units[near].texts.append(t.n); last[near] = j }
        }
        for (i, a) in icons.enumerated() { if a.pic >= 0 && !taken.contains(i) {
            // Один пункт и картинка сбоку — это его значок; иначе логотип блока
            if p.units.count == 1 && p.units[0].icon < 0 { p.units[0].icon = a.pic; p.units[0].dot = false } else if p.logo < 0 { p.logo = a.pic } else { p.pics.append(a.pic) }
        } }
        if p.units.isEmpty { if p.head.isEmpty { return nil }; p.units = [Unit(texts: p.head)]; p.head = [] }
        return p
    }
}
