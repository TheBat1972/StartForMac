// Небольшой редактор видео: отрезать начало и конец, вырезать куски.
// Начало и конец — только отметки, их можно вернуть. Если вырезан кусок из середины, видео внутри презентации собирается заново.
import AppKit
import SwiftUI
import AVFoundation

final class FilmEdit: ObservableObject {
    struct Cut: Identifiable { let id = UUID(); var a: Double, b: Double }
    let film: Film
    let source: VideoFile.Source
    @Published var start = 0.0 { didSet { holes() } }
    @Published var end: Double? { didSet { holes() } }
    @Published var cuts: [Cut] = [] { didSet { holes() } }
    @Published var mark: Double?
    @Published var frames: [CGImage] = []
    @Published var busy = false
    @Published var progress = 0.0
    private let first: (start: Double, end: Double)
    private var session: AVAssetExportSession?, timer: Timer?, keys: Any?

    init(_ s: VideoFile.Source, _ t: (start: Double, end: Double), _ v: (volume: Double, muted: Bool)) {
        source = s; film = Film(s); first = t
        film.sound(v.volume, v.muted)
        film.onReady = { [weak self] in
            guard let m = self else { return }
            m.start = min(t.start, m.length)
            m.end = t.end > 0.01 ? m.length - t.end : nil
            m.film.strip(16) { m.frames = $0 }
            m.film.seek(m.start)
        }
        // По номеру клавиши, а не по букве: в русской раскладке I, O и X работают так же
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let m = self, m.film.ready, !m.busy, ev.window?.sheetParent != nil, !ev.modifierFlags.contains(.command) else { return ev }
            let far = ev.modifierFlags.contains(.shift)
            switch ev.keyCode {
            case 49: m.toggle()
            case 123: m.film.pause(); m.film.skip(far ? -1 : -0.1)
            case 124: m.film.pause(); m.film.skip(far ? 1 : 0.1)
            case 34: m.setStart()
            case 31: m.setEnd()
            case 7: m.cut()
            default: return ev
            }
            return nil
        }
    }
    func toggle() {
        if !film.playing, film.time >= stop - 0.06 { film.seek(start) }     // от конца — снова с начала
        film.toggle()
    }
    var length: Double { film.length }
    var stop: Double { end ?? length }

    /// Вырезанное внутри оставшегося, по порядку и без наложений
    var removed: [(a: Double, b: Double)] {
        var out: [(a: Double, b: Double)] = []
        for c in cuts.sorted(by: { $0.a < $1.a }) {
            let a = max(c.a, start), b = min(c.b, stop)
            guard b - a > 0.02 else { continue }
            if let l = out.last, a <= l.b { out[out.count - 1].b = max(l.b, b) } else { out.append((a: a, b: b)) }
        }
        return out
    }
    var kept: Double { max(0, stop - start - removed.reduce(0) { $0 + $1.b - $1.a }) }
    var changed: Bool { !cuts.isEmpty || abs(start - min(first.start, length)) > 0.005 || abs(stop - (length - first.end)) > 0.005 }

    private func holes() {
        var h = removed.map { $0.a...$0.b }
        if start > 0.01 { h.append(0...start) }
        if stop < length - 0.01 { h.append(stop...length) }
        film.holes = h
    }

    func setStart() { let t = film.time; guard t < length - 0.1 else { NSSound.beep(); return }; start = t; if let e = end, e <= t + 0.1 { end = nil } }
    func setEnd() { let t = film.time; guard t > start + 0.1 else { NSSound.beep(); return }; end = t >= length - 0.02 ? nil : t }
    func cut() {
        let t = film.time
        guard let m = mark else { mark = t; return }
        if abs(t - m) > 0.05 { cuts.append(Cut(a: min(m, t), b: max(m, t))) } else { NSSound.beep() }
        mark = nil
    }
    func reset() { start = 0; end = nil; cuts = []; mark = nil }

    /// Собирает видео без вырезанных кусков
    func build(_ done: @escaping (URL?) -> Void) {
        guard let a = film.asset else { done(nil); return }
        let c = AVMutableComposition(), list = removed
        func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 6000) }
        do { try c.insertTimeRange(CMTimeRange(start: .zero, duration: a.duration), of: a, at: .zero) } catch { done(nil); return }
        for r in list.reversed() { c.removeTimeRange(CMTimeRange(start: t(r.a), end: t(r.b))) }
        if let v = a.tracks(withMediaType: .video).first { for k in c.tracks(withMediaType: .video) { k.preferredTransform = v.preferredTransform } }
        guard let s = AVAssetExportSession(asset: c, presetName: AVAssetExportPresetHighestQuality) else { done(nil); return }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("presentation-cut-\(UUID().uuidString).mp4")
        s.outputURL = u; s.outputFileType = .mp4; s.shouldOptimizeForNetworkUse = true
        session = s; busy = true; progress = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.progress = Double(self?.session?.progress ?? 0) }
        s.exportAsynchronously { [weak self] in
            DispatchQueue.main.async {
                guard let m = self else { return }
                m.timer?.invalidate(); m.timer = nil; m.busy = false; m.session = nil
                done(s.status == .completed ? u : nil)
            }
        }
    }
    func close() { timer?.invalidate(); timer = nil; session?.cancelExport(); session = nil; if let k = keys { NSEvent.removeMonitor(k) }; keys = nil; film.close() }
}

extension Editor {
    func editFilm() {
        commit()
        guard let p = part, selection.count == 1, let i = selection.first, let win = canvas?.window, let n = spTree?.kids[i], let s = VideoFile.source(deck, p, n) else { NSSound.beep(); return }
        canvas?.films.film?.pause()
        let m = FilmEdit(s, VideoFile.trim(n), VideoFile.sound(deck.tree(p), s.id))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 690), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { m.close(); win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: FilmEditorView(m: m, f: m.film, cancel: { close() }, done: { [weak self] in
            guard let e = self else { close(); return }
            let a = m.start, b = max(0, m.length - m.stop), len = m.length
            m.film.pause()
            guard !m.removed.isEmpty else { close(); if m.changed { e.setTrim(a, b, length: len) }; return }
            let gone = m.removed.reduce(0) { $0 + $1.b - $1.a }
            m.build { u in
                guard let u = u, let d = try? Data(contentsOf: u) else {
                    let al = NSAlert()
                    al.messageText = T("Не удалось собрать видео")
                    al.informativeText = T("Видео в презентации осталось прежним.")
                    al.beginSheetModal(for: w)
                    return
                }
                try? FileManager.default.removeItem(at: u)
                close()
                e.replaceFilm(i, d, start: a, end: b, length: len - gone)
            }
        }))
        win.beginSheet(w)
    }

    /// Новое видео вместо прежнего у одного объекта; прежнее уходит из файла, если больше нигде не нужно
    private func replaceFilm(_ i: Int, _ d: Data, start: Double, end: Double, length: Double) {
        guard let p = part else { return }
        edit("Вырезание из видео") {
            guard let nv = deck.edit(p).at("cSld/spTree")?.kids[i].at("nvPicPr/nvPr"), let v = nv.first("videoFile") else { return }
            let media = deck.freeName(like: Deck.dir(deck.presPart) + "media/media1.mp4")
            deck.ensureDefault(ext: "mp4", type: "video/mp4")
            deck.put(media, Blob(raw: d, method: 0, crc: Zip.crc32(d), size: d.count))
            func set(_ n: XNode, _ key: String, _ id: String) { if let k = n.attrs.firstIndex(where: { $0.k.hasSuffix(":" + key) }) { n.attrs[k].v = id } }
            set(v, "link", deck.addRel(p, kind: "video", target: media))
            if let m = nv.first("extLst")?.descend("media") { set(m, "embed", deck.addRel(p, kind: "media", target: media, fullType: "http://schemas.microsoft.com/office/2007/relationships/media")) }
            deck.pruneImages(p)
            setTrim(start, end, length: length)
        }
    }
}

// MARK: - Окно

struct FilmScreen: NSViewRepresentable {
    let film: Film
    final class V: NSView {
        var pic: AVPlayerLayer?
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true); pic?.frame = bounds; CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> V {
        let v = V(), l = film.screen()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        v.layer?.addSublayer(l)
        v.pic = l
        return v
    }
    func updateNSView(_ v: V, context: Context) {}
}

struct FilmEditorView: View {
    @ObservedObject var m: FilmEdit
    @ObservedObject var f: Film
    let cancel: () -> Void, done: () -> Void

    static func clock(_ t: Double) -> String {
        let d = Int((max(0, t) * 10).rounded())
        return FilmBar.clock(Double(d / 10)) + (Loc.english ? "." : ",") + String(d % 10)
    }

    private func button(_ icon: String?, _ title: String, _ key: String, _ tint: Color, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 6) {
                if let i = icon { Sym(i).foregroundColor(tint) }
                Text(title).font(.system(size: 12))
                if !key.isEmpty { Text(key).font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary).padding(.horizontal, 4).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.18))) }
            }.padding(.horizontal, 9).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(tint.opacity(0.12)))
        }.buttonStyle(.plain).help(help)
    }

    private func grip(_ x: CGFloat, _ move: @escaping (CGFloat) -> Void) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Tint.green).frame(width: 12, height: 64)
            .overlay(Capsule().fill(Color.white).frame(width: 2.5, height: 22)).contentShape(Rectangle())
            .offset(x: x).gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("line")).onChanged { move($0.location.x) })
    }

    private var line: some View {
        GeometryReader { g in
            let w = g.size.width, h: CGFloat = 64, len = max(f.length, 0.01)
            let x: (Double) -> CGFloat = { CGFloat($0 / len) * w }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<m.frames.count, id: \.self) { i in
                        Image(decorative: m.frames[i], scale: 1).resizable().scaledToFill().frame(width: w / CGFloat(max(1, m.frames.count)), height: h).clipped()
                    }
                }.frame(width: w, height: h, alignment: .leading).background(Color.gray.opacity(0.3))
                Color.black.opacity(0.68).frame(width: max(0, x(m.start)), height: h)
                Color.black.opacity(0.68).frame(width: max(0, w - x(m.stop)), height: h).offset(x: x(m.stop))
                ForEach(Array(m.removed.enumerated()), id: \.offset) { c in
                    ZStack { Color(red: 0.75, green: 0.1, blue: 0.1).opacity(0.72); Image(systemName: "scissors").font(.system(size: 12, weight: .bold)).foregroundColor(.white) }
                        .frame(width: max(2, x(c.element.b) - x(c.element.a)), height: h).clipped().offset(x: x(c.element.a))
                }
                if let k = m.mark {
                    Tint.orange.opacity(0.45).frame(width: max(2, abs(x(f.time) - x(k))), height: h).offset(x: min(x(k), x(f.time)))
                    Tint.orange.frame(width: 3, height: h).offset(x: x(k) - 1.5)
                }
                Rectangle().stroke(Tint.green, lineWidth: 2.5).frame(width: max(4, x(m.stop) - x(m.start)), height: h).offset(x: x(m.start))
                Rectangle().fill(Color.white).frame(width: 2.5, height: h + 10).shadow(color: .black.opacity(0.7), radius: 1.5).offset(x: min(max(0, x(f.time) - 1.2), w - 2), y: -5)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { f.scrub(Double($0.location.x / w) * len) }.onEnded { _ in f.scrubbed() })
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    grip(x(m.start) - 6) { p in let t = min(max(0, Double(p / w) * len), m.stop - 0.2); m.start = t; f.pause(); f.seek(t) }
                    grip(x(m.stop) - 6) { p in let t = max(min(len, Double(p / w) * len), m.start + 0.2); m.end = t > len - 0.05 ? nil : t; f.pause(); f.seek(t) }
                }
            }
            .coordinateSpace(name: "line")
        }.frame(height: 64)
    }

    private var tools: some View {
        HStack(spacing: 6) {
            Button { m.toggle() } label: {
                ZStack { Circle().fill(Tint.pink); Image(systemName: f.playing ? "pause.fill" : "play.fill").font(.system(size: 13, weight: .bold)).foregroundColor(.white) }.frame(width: 32, height: 32)
            }.buttonStyle(.plain).help(T(f.playing ? "Пауза" : "Воспроизвести") + " (" + T("Пробел") + ")")
            Text(FilmEditorView.clock(f.time)).font(.system(size: 14, weight: .semibold).monospacedDigit()).frame(width: 70, alignment: .leading)
            button("backward.frame.fill", "", "←", Tint.gray, T("Назад на 0,1 секунды, с ⇧ — на секунду")) { f.skip(-0.1) }
            button("forward.frame.fill", "", "→", Tint.gray, T("Вперёд на 0,1 секунды, с ⇧ — на секунду")) { f.skip(0.1) }
            Spacer()
            button("arrow.right.to.line", T("Начало здесь"), "I", Tint.green, T("Всё, что раньше, будет отрезано")) { m.setStart() }
            button("arrow.left.to.line", T("Конец здесь"), "O", Tint.green, T("Всё, что позже, будет отрезано")) { m.setEnd() }
            button("scissors", T(m.mark == nil ? "Вырезать: отметить начало" : "Вырезать до этого места"), "X", m.mark == nil ? Tint.red : Tint.orange, T("Отметьте начало и конец куска, который нужно убрать")) { m.cut() }
            if m.mark != nil { button("xmark", "", "", Tint.gray, T("Отменить отметку")) { m.mark = nil } }
        }
    }

    private var list: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if m.cuts.isEmpty { Text(T("Вырезанных кусков нет")).font(.system(size: 11.5)).foregroundColor(.secondary) }
                ForEach(m.cuts) { c in
                    HStack(spacing: 5) {
                        Image(systemName: "scissors").font(.system(size: 10)).foregroundColor(Tint.red)
                        Button(FilmEditorView.clock(c.a) + " – " + FilmEditorView.clock(c.b)) { f.pause(); f.seek(c.a) }.buttonStyle(.plain).font(.system(size: 11.5).monospacedDigit())
                        Button { m.cuts.removeAll { $0.id == c.id } } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }.buttonStyle(.plain).help(T("Не вырезать этот кусок"))
                    }.padding(.horizontal, 8).frame(height: 24).background(Capsule().fill(Tint.red.opacity(0.12)))
                }
            }
        }.frame(height: 26)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                FilmScreen(film: f)
                if f.failed { Text(T("Этот формат видео Mac не воспроизводит. Подходят MP4, M4V и MOV")).foregroundColor(.white) }
                else if !f.ready { ProgressView() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 13) {
                line.padding(.horizontal, 6)
                tools
                list
            }.padding(14).disabled(!f.ready || m.busy)
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 10) {
                if m.busy {
                    ProgressView(value: m.progress).frame(width: 220)
                    Text(T("Собираю видео…")).font(.system(size: 11.5)).foregroundColor(.secondary)
                } else {
                    Text(Tf("Останется %@ из %@", FilmEditorView.clock(m.kept), FilmEditorView.clock(f.length))).font(.system(size: 12, weight: .medium).monospacedDigit())
                    if !m.removed.isEmpty { Text(T("Вырезанное удалится из видео в презентации. Исходный файл на диске не меняется.")).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(2) }
                }
                Spacer()
                Button(T("Сбросить всё")) { m.reset() }.disabled(m.busy || (m.start == 0 && m.end == nil && m.cuts.isEmpty && m.mark == nil))
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction).disabled(!f.ready || m.busy || m.kept < 0.1)
            }.padding(12).background(Theme.bar)
        }.frame(width: 900, height: 690).background(Theme.side)
    }
}
