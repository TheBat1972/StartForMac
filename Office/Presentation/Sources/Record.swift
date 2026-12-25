// Запись показа: рассказ с камерой или только голосом, по отдельному файлу на слайд.
// Вместе с ним запоминается, сколько слайд был на экране и когда щёлкали анимацию.
import AppKit
import SwiftUI
import AVFoundation
import CoreImage

final class Rec: ObservableObject {
    enum State { case ready, counting, going, paused, saving }
    struct Take {
        var url: URL?
        let film: Bool
        let length: Double
        let clicks: [Double]
    }

    @Published private(set) var state = State.ready
    @Published private(set) var count = 0
    @Published private(set) var takes: [String: Take] = [:]
    @Published var camera = Rec.usesCamera && Cam.shared.cameraNow != nil { didSet { Rec.usesCamera = camera; tune() } }
    @Published var mic = Rec.usesMic && Cam.shared.micNow != nil { didSet { Rec.usesMic = mic; tune() } }
    static var usesCamera: Bool { get { !UserDefaults.standard.bool(forKey: "recNoCamera") } set { UserDefaults.standard.set(!newValue, forKey: "recNoCamera") } }
    static var usesMic: Bool { get { !UserDefaults.standard.bool(forKey: "recNoMic") } set { UserDefaults.standard.set(!newValue, forKey: "recNoMic") } }

    weak var show: Show?
    private var part: String?, tape: Tape?, clicks: [Double] = [], ran = 0.0, since: Double?
    private let saving = DispatchGroup()

    /// Во время записи менять камеру и микрофон нельзя: у файла уже выбран состав
    var isBusy: Bool { state == .going || state == .paused || state == .counting || state == .saving }
    var elapsed: Double { ran + (since.map { CACurrentMediaTime() - $0 } ?? 0) }
    var total: Double { takes.values.reduce(0) { $0 + $1.length } }

    func open(_ s: Show) { show = s; tune() }
    private func tune() {
        Cam.shared.want("rec", camera: camera, mic: mic)
        show?.recast()
    }

    // MARK: Кнопки

    func press() {
        switch state {
        case .ready: start()
        case .going: hold(true)
        case .paused: hold(false)
        default: break
        }
    }
    private func start() {
        guard let s = show, !s.isOver else { return }
        state = .counting; count = 3
        s.restart()
        tick()
    }
    private func tick() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let r = self, r.state == .counting else { return }
            r.count -= 1
            if r.count > 0 { r.tick() } else { r.state = .going; r.show?.restart() }      // слайд начинается заново, вместе с записью
        }
    }
    private func hold(_ on: Bool) {
        state = on ? .paused : .going
        if on { ran = elapsed; since = nil } else { since = CACurrentMediaTime() }
        let t = tape
        Cam.shared.after { t?.hold(on) }
        show?.objectWillChange.send()
    }
    /// Этот слайд ещё раз, с самого начала
    func again() {
        guard state == .going || state == .paused, let p = part else { return }
        drop()
        takes[p] = nil
        start()
    }

    // MARK: Слайды

    /// Показ открыл слайд. nil — показ кончился
    func turn(_ p: String?) {
        guard state == .going || state == .paused else { return }
        cut()
        guard let p = p else { state = .ready; return }
        begin(p)
    }
    func click() { if state == .going { clicks.append(elapsed) } }

    private func begin(_ p: String) {
        part = p; clicks = []; ran = 0; since = state == .going ? CACurrentMediaTime() : nil
        if let s = show { Cam.shared.setScene(camera ? s.backdrop() : nil) }
        tape = camera || mic ? Tape(film: camera, sound: mic) : nil
        if state == .paused { let t = tape; Cam.shared.after { t?.hold(true) } }
        Cam.shared.record(tape)
    }
    /// Слайд записан: файл дописывается, пока идёт следующий
    private func cut() {
        guard let p = part else { return }
        let t = tape, length = elapsed
        part = nil; tape = nil; since = nil; ran = 0
        Cam.shared.record(nil)
        guard length > 0.3 else { Cam.shared.after { t?.drop() }; return }       // пролистали, а не записали
        let old = takes[p]?.url
        takes[p] = Take(url: nil, film: t?.film ?? false, length: length, clicks: clicks)
        old.map { try? FileManager.default.removeItem(at: $0) }
        guard let x = t else { return }
        saving.enter()
        Cam.shared.after {
            x.close { ok in
                DispatchQueue.main.async {
                    if ok, self.takes[p] != nil { self.takes[p]?.url = x.url }
                    self.saving.leave()
                }
            }
        }
    }
    private func drop() {
        let t = tape
        part = nil; tape = nil; since = nil; ran = 0
        Cam.shared.record(nil)
        Cam.shared.after { t?.drop() }
    }

    /// Показ закрыт: дождаться файлов и положить их на слайды
    func end(_ e: Editor) {
        if state == .going || state == .paused { cut() } else { drop() }
        state = .saving
        saving.notify(queue: .main) {
            Cam.shared.setScene(nil)
            Cam.shared.want("rec", camera: false)
            let made = self.takes
            guard self.mic, !made.isEmpty else { e.keep(made); return }
            Voice.level(made.values.compactMap { $0.url }) { new, quiet in
                e.keep(made.mapValues { t in var x = t; if let u = t.url, let n = new[u] { x.url = n }; return x })
                if quiet { Rec.silent() }
            }
        }
    }

    static func silent() {
        let a = NSAlert()
        a.messageText = T("В записи почти нет звука")
        a.informativeText = Tf("Микрофон «%@» ничего не услышал. Выберите другой на вкладке «Запись» или проверьте его громкость в Системных настройках: «Звук» → «Вход».", Cam.shared.micNow?.localizedName ?? "—")
        a.runModal()
    }

    // MARK: Начало

    static func open(_ e: Editor, from i: Int) {
        Cam.ready(camera: usesCamera, mic: usesMic) { ok in
            if !ok { Cam.refused(); return }
            e.document?.finishInput()
            guard e.slides.contains(where: { !e.deck.isHidden($0) }) else { NSSound.beep(); return }
            Show.start(e, from: i, presenter: true, rec: Rec())
        }
    }
}

// MARK: - Что записано, в файле

/// Пометка на слайде: когда щёлкали и что вернуть, если запись уберут. PowerPoint её не замечает
struct Told {
    var clicks: [Double] = [], own = false, after: Double?
    private static let uri = "{7D3B1C52-5A0E-4E0B-9C57-2F6E3A41D9B8}"
    static func read(_ slide: XNode?) -> Told? {
        guard let n = slide?.first("extLst")?.all("ext").first(where: { $0["uri"] == uri })?.elements.first else { return nil }
        return Told(clicks: (n["clicks"] ?? "").split(separator: " ").compactMap { Double($0) }, own: n.flag("own") ?? false, after: n.dbl("after"))
    }
    func write(_ slide: XNode) {
        Told.wipe(slide)
        let c = clicks.map { String(format: "%.2f", $0) }.joined(separator: " "), a = after.map { " after=\"\($0)\"" } ?? "", o = own ? " own=\"1\"" : ""
        slide.ensure("p:extLst").kids.append(XNode.make("<p:ext uri=\"\(Told.uri)\"><rec:told xmlns:rec=\"urn:presentation:recording\" clicks=\"\(c)\"\(o)\(a)/></p:ext>"))
    }
    static func wipe(_ slide: XNode) {
        guard let l = slide.first("extLst") else { return }
        l.kids.removeAll { $0["uri"] == uri }
        if l.elements.isEmpty { slide.remove("extLst") }
    }
}

extension Editor {
    func isTold(_ p: String) -> Bool {
        let s = deck.tree(p)
        return Told.read(s) != nil || !Cameo.told(s).isEmpty || Cameo.on(s).flatMap { s?.at("cSld/spTree")?.kids[$0] }.map { Cameo.isTaken($0) } == true
    }

    /// Записи ложатся на свои слайды одной правкой: «Отменить» убирает их все
    func keep(_ takes: [String: Rec.Take]) {
        let list = slides.filter { takes[$0] != nil }
        guard !list.isEmpty else { return }
        edit("Запись показа") {
            for p in list {
                guard let t = takes[p] else { continue }
                forget(p)
                let was = Transit.read(deck.tree(p))
                var told = Told(clicks: t.clicks, own: false, after: was.after), length = t.length
                if let u = t.url {
                    if t.film { told.own = film(u, p) } else { addSound(u, p, told: true) }
                    let d = AVURLAsset(url: u).duration.seconds
                    if d.isFinite, d > 0 { length = max(length, d) }
                }
                let s = deck.edit(p)
                told.write(s)
                var tr = was
                tr.after = length
                tr.write(s)
            }
        }
    }
    /// Видео встаёт на место камео. true — камео на слайде не было, его пришлось добавить
    private func film(_ u: URL, _ p: String) -> Bool {
        guard let d = try? Data(contentsOf: u, options: .mappedIfSafe) else { return false }
        let own = Cameo.on(deck.tree(p)) == nil
        if own {
            let img = deck.addRel(p, kind: "image", target: deck.addImage(Cameo.poster, ext: "png")), s = deck.edit(p)
            _ = Editor.put(Cameo.node(id: Editor.freeID(s), poster: img, Cameo.place(deck.size)), s)
        }
        let file = deck.freeName(like: Deck.dir(deck.presPart) + "media/media1.mp4")
        deck.ensureDefault(ext: "mp4", type: "video/mp4")
        deck.put(file, Blob(raw: d, method: 0, crc: Zip.crc32(d), size: d.count))
        let link = deck.addRel(p, kind: "video", target: file), embed = deck.addRel(p, kind: "media", target: file, fullType: "http://schemas.microsoft.com/office/2007/relationships/media")
        let shot = VideoFile.poster(u).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.88]) }
        let pic = shot.map { deck.addRel(p, kind: "image", target: deck.addImage($0, ext: "jpeg")) }
        let s = deck.edit(p)
        guard let i = Cameo.on(s), let n = s.at("cSld/spTree")?.kids[i], let nv = n.at("nvPicPr/nvPr"), let id = Int(Cameo.id(n)) else { return own }
        n.at("nvPicPr/cNvPr")?.kids.insert(XNode.make("<a:hlinkClick r:id=\"\" action=\"ppaction://media\"/>"), at: 0)
        nv.insert(XNode.make("<a:videoFile r:link=\"\(link)\"/>"), before: ["custDataLst", "extLst"])
        nv.ensure("p:extLst").kids.append(XNode.make("<p:ext uri=\"\(Cameo.media)\"><p14:media xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" r:embed=\"\(embed)\"/></p:ext>"))
        if let r = pic { swapPicture(n, r) }
        Editor.addVideoTiming(s, id)
        VideoFile.node(s, String(id))?["vol"] = "100000"
        var plan = FilmPlan()
        plan.start = .auto
        VideoFile.write(plan, s, n, playing: 1)
        return own
    }
    private func swapPicture(_ n: XNode, _ rid: String) {
        guard let b = n.at("blipFill/blip") else { return }
        b.kids.removeAll { $0.local == "extLst" }            // там мог лежать силуэт PowerPoint в SVG
        b.attrs.removeAll { $0.k.hasSuffix(":embed") || $0.k.hasSuffix(":link") }
        b["r:embed"] = rid
    }

    /// Убрать запись со слайда; камео снова живое, время показа — прежнее
    func forget(_ p: String) {
        guard isTold(p) else { return }
        let told = Told.read(deck.tree(p)), s = deck.edit(p)
        guard let t = s.at("cSld/spTree") else { return }
        let voices = Cameo.told(s)
        if !voices.isEmpty { t.kids.removeAll { voices.contains(Cameo.id($0)) }; Editor.cleanTiming(s, voices) }
        if let i = Cameo.on(s), Cameo.isTaken(t.kids[i]) {
            let n = t.kids[i], id = Cameo.id(n)
            if told?.own == true { t.kids.remove(at: i); Editor.cleanTiming(s, [id]) } else {
                Editor.unplay(s, id)
                n.at("nvPicPr/cNvPr")?.remove("hlinkClick")
                if let nv = n.at("nvPicPr/nvPr") {
                    nv.remove("videoFile")
                    if let l = nv.first("extLst") { l.kids.removeAll { $0.first("media") != nil }; if l.elements.isEmpty { nv.remove("extLst") } }
                }
                swapPicture(n, deck.addRel(p, kind: "image", target: deck.addImage(Cameo.poster, ext: "png")))
            }
        }
        if let x = told {
            var tr = Transit.read(s)
            tr.after = x.after
            tr.write(s)
        }
        Told.wipe(s)
        deck.pruneImages(p)
    }
    /// Запуск видео уходит из анимации, а появление самого объекта остаётся
    private static func unplay(_ s: XNode, _ id: String) {
        let l = Anims.list(s), left = l.filter { !($0.cls == .media && $0.spid == id) }
        if left.count != l.count { Anims.write(left, s) }
        guard let top = s.at("timing/tnLst/par/cTn/childTnLst") else { return }
        func aims(_ n: XNode) -> Bool { var r = false; n.walk { if $0.local == "spTgt", $0["spid"] == id { r = true } }; return r }
        let gone = top.kids.filter { k in
            if ["video", "audio"].contains(k.local) { return aims(k) }
            return k.local == "seq" && k.first("cTn")?["nodeType"] == "interactiveSeq" && aims(k)
        }
        top.kids.removeAll { k in gone.contains { $0 === k } }
        if top.elements.isEmpty { s.remove("timing") }
    }

    func forgetTakes(all: Bool) {
        commit()
        let list = (all ? slides : [part].compactMap { $0 }).filter { isTold($0) }
        guard !list.isEmpty else { NSSound.beep(); return }
        let a = NSAlert()
        a.messageText = T(all ? "Убрать запись со всех слайдов?" : "Убрать запись с этого слайда?")
        a.informativeText = T("Видео и голос будут удалены из презентации, камео снова станет живой камерой. Это можно отменить: ⌘Z.")
        a.addButton(withTitle: T("Убрать")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        edit("Удаление записи") { for p in list { forget(p) }; selection = [] }
    }
}

// MARK: - Пульт записи на экране докладчика

struct RecBar: View {
    @ObservedObject var r: Rec
    @ObservedObject var s: Show
    @ObservedObject var cam = Cam.shared
    init(r: Rec, s: Show) { self.r = r; self.s = s }
    private let red = Color(red: 0.95, green: 0.22, blue: 0.20)

    private var title: String {
        switch r.state {
        case .ready: return s.part.map { r.takes[$0] != nil } == true ? "Записать заново" : "Начать запись"
        case .counting: return "Приготовьтесь…"
        case .going: return "Пауза"
        case .paused: return "Продолжить"
        case .saving: return "Сохранение…"
        }
    }
    var body: some View {
        let going = r.state == .going
        HStack(spacing: 12) {
            Button { r.press() } label: {
                HStack(spacing: 9) {
                    Sym(going ? "pause.fill" : "record.circle").font(.system(size: 19, weight: .semibold))
                    Text(T(title)).font(.system(size: 14, weight: .semibold))
                }.foregroundColor(.white).padding(.horizontal, 18).frame(height: 40).background(Capsule().fill(going ? Color.white.opacity(0.16) : red))
            }.buttonStyle(.plain).focusable(false).disabled(s.isOver || r.state == .counting)
            if r.state == .going || r.state == .paused {
                TimelineView(.periodic(from: Date(), by: 0.2)) { t in
                    HStack(spacing: 7) {
                        Circle().fill(red).frame(width: 11, height: 11).opacity(going && Int(t.date.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? 1 : 0.35)
                        Text(PresenterView.clock(r.elapsed)).font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(.white)
                    }
                }
                Button { r.again() } label: { Label(T("Слайд заново"), systemImage: "arrow.counterclockwise").font(.system(size: 12.5)).foregroundColor(.white.opacity(0.85)).padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(Color.white.opacity(0.10))) }
                    .buttonStyle(.plain).focusable(false).help(T("Стереть запись этого слайда и начать его сначала"))
            }
            if !r.takes.isEmpty { Text(Tf("Записано слайдов: %@ · %@", String(r.takes.count), PresenterView.clock(r.total))).font(.system(size: 12)).foregroundColor(.white.opacity(0.65)) }
            Spacer()
            if r.mic {
                HStack(spacing: 2) { ForEach(0..<12, id: \.self) { i in Capsule().fill(Double(i) / 12 < cam.level ? (i > 9 ? red : Color(red: 0.35, green: 0.85, blue: 0.50)) : Color.white.opacity(0.15)).frame(width: 4, height: 18) } }.help(T("Громкость микрофона"))
            }
            toggle("mic.fill", "mic.slash.fill", "Микрофон", r.mic) { flip(mic: true) }
            toggle("video.fill", "video.slash.fill", "Камера", r.camera) { flip(mic: false) }
        }.padding(.horizontal, 18).frame(height: 56).background(Color(white: 0.12))
    }
    private func flip(mic: Bool) {
        if mic, r.mic { r.mic = false; return }
        if !mic, r.camera { r.camera = false; return }
        Cam.ready(camera: !mic, mic: mic) { ok in if !ok { NSSound.beep() } else if mic { r.mic = true } else { r.camera = true } }
    }
    private func toggle(_ on: String, _ off: String, _ name: String, _ v: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack(spacing: 6) { Sym(v ? on : off).font(.system(size: 14)); Text(T(name)).font(.system(size: 12)) }.foregroundColor(v ? .white : .white.opacity(0.5))
                .padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(v ? Tint.pink.opacity(0.75) : Color.white.opacity(0.08)))
        }.buttonStyle(.plain).focusable(false).disabled(r.isBusy).help(T(r.isBusy ? "Состав записи меняется только до её начала" : name))
    }
}

struct RecCount: View {
    @ObservedObject var r: Rec
    var body: some View {
        if r.state == .counting {
            Text(String(r.count)).font(.system(size: 220, weight: .bold, design: .rounded)).foregroundColor(.white).shadow(radius: 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.45)).allowsHitTesting(false)
        }
    }
}

// MARK: - Вкладка «Запись»

struct RecTab: View {
    @ObservedObject var e: Editor
    @ObservedObject var cam = Cam.shared
    @State private var camera = Rec.usesCamera
    @State private var mic = Rec.usesMic
    init(e: Editor) { self.e = e }

    var body: some View {
        let told = e.slides.filter { e.isTold($0) }, here = e.part.map { told.contains($0) } ?? false
        Group2(title: T("Записать показ")) {
            Big(icon: "record.circle", title: T("С начала"), tint: Tint.red) { Rec.open(e, from: 0) }
            Big(icon: "record.circle.fill", title: T("С текущего слайда"), tint: Tint.red) { Rec.open(e, from: e.index) }
            VStack(alignment: .leading, spacing: 5) {
                Toggle(isOn: Binding(get: { camera }, set: { camera = $0; Rec.usesCamera = $0 })) { Text(T("Камера")).font(.system(size: 11)) }.toggleStyle(.checkbox)
                Toggle(isOn: Binding(get: { mic }, set: { mic = $0; Rec.usesMic = $0 })) { Text(T("Микрофон")).font(.system(size: 11)) }.toggleStyle(.checkbox)
                Drop(icon: "mic.fill", text: cam.micNow?.localizedName ?? T("Микрофон не найден"), help: T("Какой микрофон пишет"), tint: Tint.steel) {
                    DropTitle(T("Какой микрофон пишет"))
                    ForEach(cam.mics, id: \.uniqueID) { d in DropRow(title: d.localizedName, tint: d.uniqueID == cam.micNow?.uniqueID ? Theme.accent : Tint.steel, action: { cam.mic = d.uniqueID }) { Sym(d.uniqueID == cam.micNow?.uniqueID ? "checkmark.circle.fill" : "mic").frame(width: 24) } }
                }.disabled(cam.mics.isEmpty)
            }.onAppear { camera = Rec.usesCamera; mic = Rec.usesMic; cam.find() }
        }
        Group2(title: T("Добавить")) {
            Big(icon: "person.crop.circle.badge.plus", title: T("Камео на слайд"), tint: Tint.pink) { e.addCameo(all: false) }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "square.stack.3d.up.fill", help: T("Живая камера на каждом слайде"), text: T("На все слайды"), tint: Tint.pink) { e.addCameo(all: true) }
                Small(icon: "person.crop.circle.badge.xmark", help: T("Убрать камео со всех слайдов"), text: T("Убрать со всех"), tint: Tint.red) { e.removeCameos() }.disabled(!e.hasCameo)
                Small(icon: "speaker.wave.2.fill", help: T("Звук из файла"), text: T("Звук из файла…"), tint: Tint.pink) { e.chooseSound() }
            }
        }
        CameoGroup(e: e)
        Group2(title: told.isEmpty ? T("Записи пока нет") : Tf("Записано слайдов: %@", String(told.count))) {
            Big(icon: "play.rectangle.fill", title: T("Посмотреть"), tint: Tint.green) { Actions.show(e, from: told.first.flatMap { e.slides.firstIndex(of: $0) } ?? 0) }.disabled(told.isEmpty)
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "trash", help: T("Убрать запись с этого слайда"), text: T("Убрать здесь"), tint: Tint.red) { e.forgetTakes(all: false) }.disabled(!here)
                Small(icon: "trash.fill", help: T("Убрать запись со всех слайдов"), text: T("Убрать везде"), tint: Tint.red) { e.forgetTakes(all: true) }.disabled(told.isEmpty)
            }
        }
    }
}
