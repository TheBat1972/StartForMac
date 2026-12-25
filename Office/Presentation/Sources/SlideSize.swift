// Размер слайда: готовые форматы, свой размер, книжная ориентация. Содержимое всех слайдов, макетов и образцов подгоняется под новый размер.
import AppKit
import SwiftUI

struct SizePreset {
    let id: String, title: String, w: Int, h: Int, type: String?       // стороны в EMU, как в файле
    static let all: [SizePreset] = [
        SizePreset(id: "wide", title: "Широкоэкранный (16:9)", w: 12192000, h: 6858000, type: nil),
        SizePreset(id: "4x3", title: "Экран (4:3)", w: 9144000, h: 6858000, type: "screen4x3"),
        SizePreset(id: "16x9", title: "Экран (16:9)", w: 9144000, h: 5143500, type: "screen16x9"),
        SizePreset(id: "16x10", title: "Экран (16:10)", w: 9144000, h: 5715000, type: "screen16x10"),
        SizePreset(id: "a4", title: "Лист A4 (210×297 мм)", w: 9906000, h: 6858000, type: "A4"),
        SizePreset(id: "a3", title: "Лист A3 (297×420 мм)", w: 12801600, h: 9601200, type: "A3"),
        SizePreset(id: "b4", title: "Лист B4 (250×353 мм)", w: 10826750, h: 8120063, type: "B4ISO"),
        SizePreset(id: "b5", title: "Лист B5 (176×250 мм)", w: 7169150, h: 5376863, type: "B5ISO"),
        SizePreset(id: "letter", title: "Лист Letter (8,5×11 дюймов)", w: 9144000, h: 6858000, type: "letter"),
        SizePreset(id: "ledger", title: "Лист Ledger (11×17 дюймов)", w: 12179300, h: 9134475, type: "ledger"),
        SizePreset(id: "35mm", title: "Слайд 35 мм", w: 10287000, h: 6858000, type: "35mm"),
        SizePreset(id: "film", title: "Прозрачная плёнка", w: 9144000, h: 6858000, type: "overhead"),
        SizePreset(id: "banner", title: "Баннер", w: 7315200, h: 914400, type: "banner")
    ]
}

/// Что делать с содержимым: уместить целиком, заполнить весь слайд или не менять размеры
enum SizeFit: String { case fit, fill, keep }

extension Deck {
    /// only — для предпросмотра: пересчитать лишь этот слайд
    func setSlideSize(_ w: Int, _ h: Int, _ type: String?, _ how: SizeFit, only: String? = nil) {
        let old = size, W = Double(old.width), H = Double(old.height), nw = Double(w) / 12700, nh = Double(h) / 12700
        let sx = nw / W, sy = nh / H
        let k = how == .keep ? 1 : (how == .fit ? min(sx, sy) : max(sx, sy))
        let z = edit(presPart).ensure("p:sldSz", before: ["notesSz"])
        z["cx"] = String(w); z["cy"] = String(h); z["type"] = type
        guard abs(sx - 1) > 0.0005 || abs(sy - 1) > 0.0005 else { return }
        if abs(k - 1) > 0.0005, let d = edit(presPart).first("defaultTextStyle") { Deck.scaleLook(d, k) }

        func own(_ n: XNode) -> Frame? {
            if let c = Ink.content(n)?.node { return Frame(c.first("xfrm")) }
            switch n.local {
            case "graphicFrame": return Frame(n.first("xfrm"))
            case "grpSp": return Frame(n.at("grpSpPr/xfrm"))
            case "AlternateContent":
                for b in n.elements.reversed() { for x in b.elements { if let f = own(x) { return f } } }
                return nil
            default: return Frame(n.at("spPr/xfrm"))
            }
        }
        /// Доля свободного места: прижатое к краю остаётся у края, среднее — в середине
        func rest(_ x: Double, _ w: Double, _ all: Double, _ w2: Double, _ all2: Double) -> Double {
            abs(all - w) < 1 ? x * all2 / all : x / (all - w) * (all2 - w2)
        }
        func move(_ tree: XNode, base: Bool) {
            for n in tree.elements {
                guard var f = own(n) else { continue }
                let straight = abs(f.rot.truncatingRemainder(dividingBy: 180)) < 0.5, bendy = ["sp", "cxnSp"].contains(n.local)
                let wide = straight && f.x <= 1 && f.x + f.w >= W - 1, tall = straight && f.y <= 1 && f.y + f.h >= H - 1
                var r = f
                if base, Ctx.ph(n) != nil { r.x = f.x * sx; r.w = f.w * sx; r.y = f.y * sy; r.h = f.h * sy }
                else if base || (bendy && (wide || tall)) {
                    r.w = bendy && wide ? f.w * sx : f.w * k; r.h = bendy && tall ? f.h * sy : f.h * k
                    if !bendy, wide, tall { let q = max(sx, sy); r.w = f.w * q; r.h = f.h * q }
                    r.x = bendy && wide ? f.x * sx : rest(f.x, f.w, W, r.w, nw); r.y = bendy && tall ? f.y * sy : rest(f.y, f.h, H, r.h, nh)
                    if !bendy, wide, tall { r.x = (nw - r.w) / 2; r.y = (nh - r.h) / 2 }
                } else {
                    // Рисунок во весь слайд остаётся во весь слайд
                    let q = wide && tall ? max(sx, sy) : k
                    r.w = f.w * q; r.h = f.h * q
                    r.x = (f.x - W / 2) * q + nw / 2; r.y = (f.y - H / 2) * q + nh / 2
                }
                f = r
                Editor.setFrame(n, f)
            }
        }
        func back(_ part: String) {
            guard let b = tree(part)?.at("cSld/bg/bgPr/blipFill"), b.first("stretch") != nil, let t = rel(part, id: b.first("blip")?.rAttr("embed")), !t.external,
                  let i = blob(t.target)?.image, i.width > 0, i.height > 0, let e = edit(part).at("cSld/bg/bgPr/blipFill") else { return }
            let q = (nw / nh) / (Double(i.width) / Double(i.height))
            let x = q < 1 ? Int((1 - q) / 2 * 100000) : 0, y = q > 1 ? Int((1 - 1 / q) / 2 * 100000) : 0
            e.remove("srcRect")
            e.insert(XNode("a:srcRect", [(k: "l", v: String(x)), (k: "t", v: String(y)), (k: "r", v: String(x)), (k: "b", v: String(y))]), before: ["stretch", "tile"])
        }
        func work(_ part: String, base: Bool) {
            let t = edit(part)
            if abs(k - 1) > 0.0005 { Deck.scaleLook(t, k) }
            if let s = t.at("cSld/spTree") { move(s, base: base) }
            if abs(sx - sy) > 0.0005 { back(part) }
        }
        for m in masters { work(m, base: true); for l in layouts(m) { work(l, base: true) } }
        for s in slides where only == nil || only == s {
            work(s, base: false)
            // Пути анимации записаны в долях слайда
            let px = k * W / nw, py = k * H / nh
            edit(s).walk { n in if n.local == "animMotion", let p = n["path"] { n["path"] = Deck.scalePath(p, px, py) } }
            if abs(k - 1) > 0.0005 { for r in rels(s) where r.kind == "chart" && !r.external { Deck.scaleLook(edit(r.target), k) } }
        }
        guard only == nil else { return }
        for s in slides {
            let c = Ctx(self, s)
            for n in c.slide.at("cSld/spTree")?.elements ?? [] where n.at("txBody/bodyPr/normAutofit") != nil { if let b = n.first("txBody") { Editor.fit(c, n, b) } }
        }
    }

    private static func scalePath(_ p: String, _ x: Double, _ y: Double) -> String {
        var odd = true
        return p.split(separator: " ", omittingEmptySubsequences: true).map { t -> String in
            // Буква команды бывает приклеена к числу: «M0»
            let head = String(t.prefix(while: { $0.isLetter })), rest = String(t.dropFirst(head.count))
            if !head.isEmpty { odd = true }
            guard let v = Double(rest) else { return String(t) }
            let r = String(format: "%.5f", v * (odd ? x : y))
            odd.toggle()
            return head + r
        }.joined(separator: " ")
    }

    /// Всё, что задано в пунктах: кегль, отступы, толщина линий, тени, сетка таблиц
    private static func scaleLook(_ root: XNode, _ k: Double) {
        func mul(_ n: XNode, _ keys: [String], least: Double? = nil) {
            for a in keys { if let v = n.dbl(a) { var r = v * k; if let m = least { r = max(m, r) }; n[a] = String(Int(r.rounded())) } }
        }
        root.walk { n in
            switch n.local {
            case "rPr", "defRPr", "endParaRPr": mul(n, ["sz"], least: 100); mul(n, ["spc"])
            case "ln", "lnL", "lnR", "lnT", "lnB", "lnTlToBr", "lnBlToTr", "uLn": mul(n, ["w"])
            case "bodyPr": mul(n, ["lIns", "tIns", "rIns", "bIns", "spcCol"])
            case "tcPr": mul(n, ["marL", "marR", "marT", "marB"])
            case "spcPts": mul(n, ["val"])
            case "tab": mul(n, ["pos"])
            case "gridCol": mul(n, ["w"])
            case "tr": mul(n, ["h"])
            case "outerShdw", "innerShdw", "reflection": mul(n, ["blurRad", "dist"])
            case "softEdge", "glow", "blur": mul(n, ["rad"])
            case "bevelT", "bevelB", "bevel": mul(n, ["w", "h"])
            case "sp3d": mul(n, ["extrusionH", "contourW", "z"])
            default: if n.local == "pPr" || n.local == "defPPr" || (n.local.hasSuffix("pPr") && n.local.hasPrefix("lvl")) { mul(n, ["marL", "marR", "indent", "defTabSz"]) }
            }
        }
    }
}

final class SizeModel: ObservableObject {
    @Published var preset: String
    @Published var w: Double          // см
    @Published var h: Double
    @Published var how: SizeFit { didSet { Habit.set("size.fit", how.rawValue); draw() } }
    @Published private(set) var image: NSImage?
    let deck: Deck, part: String?, number: Int, wasW: Int, wasH: Int, wasType: String?
    private static let cm = 360000.0, low = 2.54, high = 142.24

    init(_ d: Deck, _ p: String?, _ n: Int) {
        deck = d; part = p; number = n
        let z = d.pres.first("sldSz"), a = z?.int("cx") ?? 9144000, b = z?.int("cy") ?? 6858000, t = z?["type"]
        wasW = a; wasH = b; wasType = t
        w = Double(a) / SizeModel.cm; h = Double(b) / SizeModel.cm
        func same(_ x: SizePreset) -> Bool { abs(max(a, b) - max(x.w, x.h)) < 2000 && abs(min(a, b) - min(x.w, x.h)) < 2000 }
        let fits = SizePreset.all.filter { same($0) }
        preset = (fits.first { $0.type == t } ?? fits.first)?.id ?? "own"
        how = SizeFit(rawValue: Habit.text("size.fit") ?? "") ?? .fit
        draw()
    }
    var emu: (w: Int, h: Int) { (Int((w * SizeModel.cm).rounded()), Int((h * SizeModel.cm).rounded())) }
    var type: String? { preset == "own" ? (emu.w == wasW && emu.h == wasH ? wasType : "custom") : SizePreset.all.first { $0.id == preset }?.type }
    var isNew: Bool { abs(emu.w - wasW) > 100 || abs(emu.h - wasH) > 100 }
    /// Изменились пропорции, а не только масштаб
    var bends: Bool { abs(Double(emu.w) / Double(emu.h) - Double(wasW) / Double(wasH)) > 0.002 }
    var tall: Bool { h > w }

    func choose(_ id: String) {
        preset = id
        guard let p = SizePreset.all.first(where: { $0.id == id }) else { return }
        let up = tall
        w = Double(up ? p.h : p.w) / SizeModel.cm; h = Double(up ? p.w : p.h) / SizeModel.cm
        draw()
    }
    func turn(_ up: Bool) { if up != tall { (w, h) = (h, w); draw() } }
    func set(_ a: Double, _ b: Double) {
        w = min(SizeModel.high, max(SizeModel.low, a)); h = min(SizeModel.high, max(SizeModel.low, b))
        preset = "own"
        draw()
    }
    private func draw() {
        guard let p = part else { return }
        let d = Deck(copy: deck), e = emu
        if isNew { d.setSlideSize(e.w, e.h, type, how, only: p) }
        let z = d.size
        image = Renderer.image(d, p, number: number, width: Double(min(300, 230 * z.width / max(1, z.height))))
    }
}

struct SizeView: View {
    @ObservedObject var m: SizeModel
    let done: () -> Void, cancel: () -> Void
    init(m: SizeModel, done: @escaping () -> Void, cancel: @escaping () -> Void) { self.m = m; self.done = done; self.cancel = cancel }

    private func text(_ v: Double) -> String { let s = String(format: "%.2f", v); return Loc.english ? s : s.replacingOccurrences(of: ".", with: ",") }
    private func side(_ icon: String, _ name: String, _ v: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Sym(icon).font(.system(size: 13)).foregroundColor(Tint.blue).frame(width: 20)
            Text(T(name)).font(.system(size: 12)).frame(width: 58, alignment: .leading)
            NumberField(value: v, set: set).frame(width: 70, height: 21)
            Stepper("", value: Binding(get: { v }, set: { set($0) }), in: 2.54...142.24, step: 0.5).labelsHidden()
            Text(T("см")).font(.system(size: 12)).foregroundColor(.secondary)
        }
    }
    private func way(_ up: Bool, _ name: String) -> some View {
        let on = m.tall == up
        return Button { m.turn(up) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).stroke(on ? Color.white : Tint.steel, lineWidth: 1.5).frame(width: up ? 12 : 18, height: up ? 18 : 12).frame(width: 20, height: 20)
                Text(T(name)).font(.system(size: 12, weight: .medium)).foregroundColor(on ? .white : .primary)
            }.frame(maxWidth: .infinity).frame(height: 32).background(RoundedRectangle(cornerRadius: 8).fill(on ? Tint.steel : Tint.steel.opacity(0.12))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func fit(_ k: SizeFit, _ icon: String, _ name: String, _ note: String, _ c: Color) -> some View {
        let on = m.how == k
        return Button { m.how = k } label: {
            HStack(spacing: 10) {
                Sym(icon).font(.system(size: 16)).foregroundColor(c).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) { Text(T(name)).font(.system(size: 12, weight: .semibold)); Text(T(note)).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundColor(on ? c : .secondary)
            }.padding(8).background(RoundedRectangle(cornerRadius: 9).fill(on ? c.opacity(0.13) : Theme.card)).overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? c.opacity(0.6) : Theme.line)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Sym("aspectratio.fill").font(.system(size: 20)).foregroundColor(Tint.steel)
                VStack(alignment: .leading, spacing: 1) { Text(T("Размер слайда")).font(.system(size: 15, weight: .bold)); Text(T("Один для всей презентации")).font(.system(size: 11)).foregroundColor(.secondary) }
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 11) {
                    Picker("", selection: Binding(get: { m.preset }, set: { m.choose($0) })) {
                        ForEach(SizePreset.all, id: \.id) { p in Text(T(p.title)).tag(p.id) }
                        Divider()
                        Text(T("Произвольный")).tag("own")
                    }.labelsHidden()
                    HStack(spacing: 8) { way(false, "Альбомная"); way(true, "Книжная") }
                    side("arrow.left.and.right", "Ширина", m.w) { m.set($0, m.h) }
                    side("arrow.up.and.down", "Высота", m.h) { m.set(m.w, $0) }
                    if m.isNew {
                        Text(T("Содержимое слайдов")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).padding(.top, 2)
                        if m.bends {
                            fit(.fit, "arrow.down.right.and.arrow.up.left", "Уместить", "Всё останется на слайде, по краям может появиться место", Tint.green)
                            fit(.fill, "arrow.up.left.and.arrow.down.right", "Заполнить", "Крупнее, но края могут уйти за границу слайда", Tint.orange)
                        } else { fit(.fit, "arrow.up.left.and.arrow.down.right", "Подогнать", "Всё изменится вместе со слайдом", Tint.green) }
                        fit(.keep, "equal.square", "Не менять размер", "Объекты и буквы останутся прежними, сдвинутся к середине", Tint.blue)
                    }
                }.frame(width: 300)
                VStack(spacing: 8) {
                    Group { if let i = m.image { Image(nsImage: i).resizable().interpolation(.high).aspectRatio(contentMode: .fit).overlay(Rectangle().stroke(Theme.line)).shadow(color: .black.opacity(0.18), radius: 5, y: 2) } }.frame(width: 300, height: 230)
                    Text(text(m.w) + " × " + text(m.h) + " " + T("см")).font(.system(size: 12, weight: .medium))
                }.padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Theme.side))
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 684, height: 500).background(Theme.bar)
    }
}

extension Editor {
    func editSlideSize() {
        commit()
        guard let win = canvas?.window else { NSSound.beep(); return }
        let m = SizeModel(deck, part, index + 1), w = Editor.dialog(684, 500)
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: SizeView(m: m, done: { [weak self] in
            // Цифра, которую набрали и не подтвердили, тоже считается
            if let f = (w.firstResponder as? NSTextView)?.delegate as? NSTextField, let a = f.action { NSApp.sendAction(a, to: f.target, from: f) }
            close()
            let z = m.emu
            guard let e = self, m.isNew || m.type != m.wasType else { return }
            e.edit("Размер слайда") { e.deck.setSlideSize(z.w, z.h, m.type, m.how == .fill && !m.bends ? .fit : m.how) }
        }, cancel: { close() }))
        win.beginSheet(w)
    }
}
