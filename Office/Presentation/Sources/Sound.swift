// Звук на слайде: вставка из файла, запись голоса, обрезка по волне, фоновая музыка на всю презентацию.
import AppKit
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

enum SoundFile {
    /// Что PowerPoint играет сам; остальное, что понимает Mac, превращается в M4A
    static let types = ["mp3": "audio/mpeg", "m4a": "audio/mp4", "wav": "audio/x-wav"]
    private static let other: Set<String> = ["aif", "aiff", "aifc", "caf", "aac", "flac", "m4b", "m4r"]
    static func fits(_ u: URL) -> Bool { let e = u.pathExtension.lowercased(); return types[e] != nil || other.contains(e) }

    static func ready(_ u: URL, _ done: @escaping (URL?) -> Void) {
        if types[u.pathExtension.lowercased()] != nil { done(u); return }
        guard let s = AVAssetExportSession(asset: AVURLAsset(url: u), presetName: AVAssetExportPresetAppleM4A) else { done(nil); return }
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("presentation-sound-" + UUID().uuidString + ".m4a")
        s.outputURL = to; s.outputFileType = .m4a
        s.exportAsynchronously { DispatchQueue.main.async { done(s.status == .completed ? to : nil) } }
    }

    /// Волна: самое громкое место в каждом из n отрезков
    static func wave(_ u: URL, _ n: Int, _ done: @escaping ([Float]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var out = [Float](repeating: 0, count: n)
            let a = AVURLAsset(url: u), rate = 8000.0, len = a.duration.seconds
            defer { let r = out; DispatchQueue.main.async { done(r) } }
            guard len.isFinite, len > 0, let t = a.tracks(withMediaType: .audio).first, let r = try? AVAssetReader(asset: a) else { return }
            let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                                                                        AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1])
            guard r.canAdd(o) else { return }
            r.add(o)
            guard r.startReading() else { return }
            while let b = o.copyNextSampleBuffer() {
                guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
                let c = CMBlockBufferGetDataLength(d) / 2, at = CMSampleBufferGetPresentationTimeStamp(b).seconds
                guard c > 0 else { continue }
                var s = [Int16](repeating: 0, count: c)
                _ = s.withUnsafeMutableBytes { p in CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: c * 2, destination: p.baseAddress!) }
                for i in 0..<c {
                    let k = Int((at + Double(i) / rate) / len * Double(n))
                    if k >= 0, k < n { out[k] = max(out[k], abs(Float(s[i])) / 32768) }
                }
            }
            let top = out.max() ?? 0
            if top > 0.0001 { out = out.map { $0 / top } }
        }
    }
}

// MARK: - Действия

extension Editor {
    func chooseSound() {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.audio]
        o.message = T("Выберите звук: MP3, M4A, WAV, AIFF или FLAC")
        guard o.runModal() == .OK, let u = o.url else { return }
        insertSound(u)
    }
    func insertSound(_ u: URL, at q: CGPoint? = nil, name: String? = nil) {
        guard let p = part else { return }
        commit()
        let title = name ?? u.deletingPathExtension().lastPathComponent
        SoundFile.ready(u) { [weak self] f in
            guard let e = self, e.slides.contains(p) else { return }
            var i: Int?
            if let f = f { e.edit("Вставка звука") { i = e.addSound(f, p, told: false, name: title, at: q) } }
            guard let k = i else {
                let a = NSAlert()
                a.messageText = T("Этот звук не удалось добавить")
                a.informativeText = T("Подходят MP3, M4A, WAV, AIFF, FLAC и CAF без защиты от копирования.")
                a.runModal()
                return
            }
            if e.part == p { e.selection = [k] }
        }
    }
    /// told — рассказ к слайду: начинается сам, значка в показе не видно
    @discardableResult func addSound(_ u: URL, _ p: String, told: Bool, name: String? = nil, at q: CGPoint? = nil) -> Int? {
        let ext = u.pathExtension.lowercased()
        guard let type = SoundFile.types[ext], let d = try? Data(contentsOf: u, options: .mappedIfSafe) else { return nil }
        let file = deck.freeName(like: Deck.dir(deck.presPart) + "media/media1." + ext)
        deck.ensureDefault(ext: ext, type: type)
        deck.put(file, Blob(raw: d, method: 0, crc: Zip.crc32(d), size: d.count))
        let link = deck.addRel(p, kind: "audio", target: file), embed = deck.addRel(p, kind: "media", target: file, fullType: "http://schemas.microsoft.com/office/2007/relationships/media")
        let pic = deck.addRel(p, kind: "image", target: deck.addImage(Cameo.speaker, ext: "png"))
        let s = deck.edit(p), id = Editor.freeID(s), z = deck.size, w = told ? 44.0 : 60.0
        var f = Frame(x: Double(z.width) - w - 12, y: Double(z.height) - w - 12, w: w, h: w)
        if !told { f = Frame(x: Double(q?.x ?? z.width / 2) - w / 2, y: Double(q?.y ?? z.height / 2) - w / 2, w: w, h: w) }
        let title = Snip.esc(told ? "Narration \(id - 1)" : name ?? u.deletingPathExtension().lastPathComponent)
        let n = XNode.make("<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"\(title)\"><a:hlinkClick r:id=\"\" action=\"ppaction://media\"/></p:cNvPr><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr><a:audioFile r:link=\"\(link)\"/><p:extLst><p:ext uri=\"\(Cameo.media)\"><p14:media xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" r:embed=\"\(embed)\"/></p:ext></p:extLst></p:nvPr></p:nvPicPr><p:blipFill><a:blip r:embed=\"\(pic)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(Snip.xfrm(f))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>")
        let i = Editor.put(n, s)
        if s.first("timing") == nil { s.insert(XNode.make(Snip.timing), before: ["extLst"]) }
        var last = 0
        s.first("timing")?.walk { if $0.local == "cTn" { last = max(last, $0.int("id") ?? 0) } }
        s.at("timing/tnLst/par/cTn")?.ensure("p:childTnLst", before: ["subTnLst"]).kids.append(XNode.make("<p:audio\(told ? " isNarration=\"1\"" : "")><p:cMediaNode vol=\"\(told ? 100000 : 80000)\"\(told ? " showWhenStopped=\"0\"" : "")><p:cTn id=\"\(last + 1)\" fill=\"hold\" display=\"0\"><p:stCondLst><p:cond delay=\"indefinite\"/></p:stCondLst><p:endCondLst><p:cond evt=\"onStopAudio\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:endCondLst></p:cTn><p:tgtEl><p:spTgt spid=\"\(id)\"/></p:tgtEl></p:cMediaNode></p:audio>"))
        var plan = FilmPlan()
        if told { plan.start = .auto }
        VideoFile.write(plan, s, n, playing: 1)
        return i
    }

    /// Запись о выбранном звуке в анимации слайда
    private var soundNode: XNode? {
        guard let p = part, let i = selection.first, let k = spTree?.kids, i < k.count else { return nil }
        return VideoFile.node(deck.tree(p), Cameo.id(k[i]))
    }
    var soundHidden: Bool { soundNode?.flag("showWhenStopped") == false }
    var soundAcross: Bool { (soundNode?.int("numSld") ?? 1) > 1 }
    private func setSound(_ f: (XNode) -> Void) {
        guard let p = part, let i = selection.first, let k = spTree?.kids, i < k.count, let id = Int(Cameo.id(k[i])) else { return }
        edit("Воспроизведение звука") {
            let s = deck.edit(p)
            if VideoFile.node(s, String(id)) == nil { Editor.addVideoTiming(s, id) }
            if let m = VideoFile.node(s, String(id)) { f(m) }
        }
    }
    func hideSound(_ on: Bool) { setSound { $0["showWhenStopped"] = on ? "0" : nil } }
    func spreadSound(_ on: Bool) { setSound { $0["numSld"] = on ? "999" : nil } }
    var isMusic: Bool { let p = plan; return p.start == .auto && p.end == .loop && soundHidden && soundAcross }
    /// Музыка под всю презентацию: сама начинается, повторяется, не прерывается сменой слайдов, значок спрятан
    func makeMusic(_ on: Bool) {
        edit("Фоновая музыка") {
            setPlan { $0.start = on ? .auto : .click; $0.end = on ? .loop : .stay }
            hideSound(on); spreadSound(on)
        }
    }
}

// MARK: - Лента

struct SoundTools: View {
    @ObservedObject var e: Editor
    @State private var cut = false
    @State private var fades = false
    init(e: Editor) { self.e = e }

    private func check(_ title: String, _ help: String, _ on: Bool, _ f: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { f($0) })) { Text(T(title)).font(.system(size: 11)) }.toggleStyle(.checkbox).help(T(help))
    }
    var body: some View {
        let p = e.plan
        Group2(title: T("Звук")) {
            if let f = e.canvas?.films.film { FilmButton(m: f) }
            Big(icon: "waveform", title: T("Обрезать"), tint: Tint.pink) { e.canvas?.films.film?.pause(); cut = true }.popover(isPresented: $cut, arrowEdge: .bottom) { SoundCut(e: e) }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "photo", help: T("Другая картинка вместо значка"), text: T("Сменить значок…"), tint: Tint.orange) { e.posterFromFile() }
                Small(icon: "square.and.arrow.up", help: T("Сохранить звук в файл"), text: T("Сохранить в файл…"), tint: Tint.pink) { e.saveVideo() }
            }
        }
        Group2(title: T("Воспроизведение в показе")) {
            Big(icon: "music.note.list", title: T("Фоновая музыка"), tint: Tint.violet, on: e.isMusic) { e.makeMusic(!e.isMusic) }
                .help(T("Звучит под всю презентацию: начинается сама, повторяется, слайды её не прерывают, значок спрятан"))
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: p.start.icon, text: T(p.start == .click ? "По щелчку на значок" : p.start.name), help: T("Когда звук начинается"), tint: Tint.pink) {
                    DropTitle(T("Когда звук начинается"))
                    ForEach(FilmStart.allCases, id: \.self) { s in
                        DropRow(title: T(s == .click ? "По щелчку на значок" : s.name), tint: s == p.start ? Tint.pink : Tint.gray, action: { e.setPlan { $0.start = s } }) { Sym(s == p.start ? "checkmark.circle.fill" : s.icon).frame(width: 24) }
                    }
                }
                Small(icon: "circle.lefthalf.filled", help: T("Громкость плавно нарастает в начале и спадает в конце"), on: p.fadeIn > 0 || p.fadeOut > 0, text: T("Нарастание и затухание…"), tint: Tint.violet) { fades = true }
                    .popover(isPresented: $fades, arrowEdge: .bottom) { FadePanel(e: e) }
            }
            VStack(alignment: .leading, spacing: 5) {
                check("Повторять", "По кругу, пока не остановят", p.end == .loop) { on in e.setPlan { $0.end = on ? .loop : .stay } }
                check("Не прерывать на других слайдах", "Звук продолжается, когда слайд сменился", e.soundAcross) { e.spreadSound($0) }
                check("Спрятать значок в показе", "При работе со слайдом значок остаётся виден", e.soundHidden) { e.hideSound($0) }
            }
        }
    }
}

/// Обрезка по волне: тянут края, сам звук в файле остаётся целым
struct SoundCut: View {
    @ObservedObject var e: Editor
    @State private var wave: [Float] = []
    @State private var a = 0.0
    @State private var b = 0.0
    @State private var len = 0.0
    init(e: Editor) { self.e = e }

    private func save() { e.setTrim(a, b, length: len) }
    private func grip(_ x: CGFloat, _ h: CGFloat) -> some View {
        Capsule().fill(Tint.pink).frame(width: 7, height: h + 8).overlay(Capsule().fill(Color.white.opacity(0.85)).frame(width: 2, height: 18)).position(x: x, y: h / 2)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(T("Обрезка звука")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { a = 0; b = 0; save() } label: { Sym("arrow.counterclockwise").foregroundColor(Tint.red).frame(width: 26, height: 22) }.buttonStyle(RibbonButton(tint: Tint.red)).help(T("Вернуть звук целиком"))
            }
            GeometryReader { g in
                let w = g.size.width, h = g.size.height, l = max(len, 0.01), x = CGFloat(a / l) * w, y = w - CGFloat(b / l) * w
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.13))
                    Path { p in
                        let s = w / CGFloat(max(1, wave.count))
                        for (i, v) in wave.enumerated() { let q = max(1.5, CGFloat(v) * (h - 10)); p.addRect(CGRect(x: CGFloat(i) * s, y: (h - q) / 2, width: max(1, s - 1), height: q)) }
                    }.fill(LinearGradient(colors: [Tint.pink, Tint.violet], startPoint: .leading, endPoint: .trailing))
                    // Отрезанное притушено, но видно: его можно вернуть
                    Rectangle().fill(Theme.bar.opacity(0.78)).frame(width: max(0, x))
                    Rectangle().fill(Theme.bar.opacity(0.78)).frame(width: max(0, w - y)).offset(x: y)
                    if let f = e.canvas?.films.film { SoundHead(m: f, len: l) }
                    grip(x, h).gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wave")).onChanged { a = min(max(0, Double($0.location.x / max(1, w)) * len), max(0, len - b - 0.2)) }.onEnded { _ in save() })
                    grip(y, h).gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wave")).onChanged { b = min(max(0, Double(1 - $0.location.x / max(1, w)) * len), max(0, len - a - 0.2)) }.onEnded { _ in save() })
                }.coordinateSpace(name: "wave")
            }.frame(height: 92)
            HStack(spacing: 8) {
                if let f = e.canvas?.films.film { SoundPlay(m: f) }
                Text(T("Начало")).font(.system(size: 11.5))
                NumberField(value: a, digits: 1) { x in a = min(max(0, x), max(0, len - b - 0.2)); save() }.frame(width: 54, height: 20)
                Text(T("Конец")).font(.system(size: 11.5))
                NumberField(value: len - b, digits: 1) { x in b = len - min(max(a + 0.2, x), len); save() }.frame(width: 54, height: 20)
                Spacer()
                Text(Tf("Останется %@ из %@", FilmBar.clock(max(0, len - a - b)), FilmBar.clock(len))).font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
        .padding(14).frame(width: 560)
        .onAppear {
            guard let p = e.part, let i = e.selection.first, let k = e.spTree?.kids, i < k.count, let s = VideoFile.source(e.deck, p, k[i]), let u = VideoFile.unpack(s) else { return }
            let t = VideoFile.trim(k[i]), d = AVURLAsset(url: u).duration.seconds
            a = t.start; b = t.end; len = d.isFinite ? d : 0
            SoundFile.wave(u, 170) { wave = $0 }
        }
    }
}
private struct SoundHead: View {
    @ObservedObject var m: Film
    let len: Double
    var body: some View { GeometryReader { g in Rectangle().fill(Color.primary.opacity(0.8)).frame(width: 1.5).offset(x: CGFloat(min(1, m.time / len)) * g.size.width) }.allowsHitTesting(false) }
}
private struct SoundPlay: View {
    @ObservedObject var m: Film
    var body: some View {
        Button { m.toggle() } label: { Sym(m.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 24)).foregroundColor(Tint.pink) }.buttonStyle(.plain).help(T(m.playing ? "Пауза" : "Воспроизвести"))
    }
}

/// Записать голос прямо на слайд
struct VoicePanel: View {
    @ObservedObject var e: Editor
    @ObservedObject var cam = Cam.shared
    @State private var tape: Tape?
    @State private var since: Date?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss
    init(e: Editor) { self.e = e }

    private func press() {
        guard let t = tape else {
            guard let n = Tape(film: false, sound: true) else { NSSound.beep(); return }
            tape = n; since = Date()
            Cam.shared.record(n)
            return
        }
        tape = nil; since = nil; busy = true
        Cam.shared.record(nil)
        Cam.shared.after {
            t.close { ok in
                guard ok else { DispatchQueue.main.async { busy = false; NSSound.beep() }; return }
                Voice.level([t.url]) { new, quiet in
                    busy = false
                    dismiss()
                    e.insertSound(new[t.url] ?? t.url, name: T("Запись голоса"))
                    if quiet { Rec.silent() }
                }
            }
        }
    }
    var body: some View {
        VStack(spacing: 13) {
            Text(T("Запись голоса")).font(.system(size: 13, weight: .bold))
            HStack(spacing: 2.5) { ForEach(0..<26, id: \.self) { i in Capsule().fill(Double(i) / 26 < cam.level ? (i > 22 ? Tint.red : Tint.green) : Color.gray.opacity(0.22)).frame(width: 5, height: 24) } }
            Button { press() } label: {
                ZStack {
                    Circle().stroke(Tint.red.opacity(0.45), lineWidth: 3).frame(width: 62, height: 62)
                    RoundedRectangle(cornerRadius: tape == nil ? 25 : 7).fill(Tint.red).frame(width: tape == nil ? 50 : 27, height: tape == nil ? 50 : 27)
                }.contentShape(Circle())
            }.buttonStyle(.plain).disabled(busy)
            TimelineView(.periodic(from: Date(), by: 0.5)) { t in
                Text(since.map { FilmBar.clock(t.date.timeIntervalSince($0)) } ?? T(busy ? "Сохранение…" : "Нажмите, чтобы начать")).font(.system(size: 12.5).monospacedDigit()).foregroundColor(.secondary)
            }
            Text(cam.micNow?.localizedName ?? T("Микрофон не найден")).font(.system(size: 11)).foregroundColor(.secondary)
        }
        .padding(18).frame(width: 260)
        .onAppear { Cam.shared.want("voice", camera: false, mic: true) }
        .onDisappear {
            if let t = tape { Cam.shared.record(nil); Cam.shared.after { t.drop() }; tape = nil }      // закрыли, не остановив: записи нет
            Cam.shared.want("voice", camera: false)
        }
    }
}
