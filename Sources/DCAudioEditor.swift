// Инструмент «Загрузка и конвертация»: мини-редактор звука перед конвертацией (как редактор обрезки у видео).
// Форма волны всего файла, прослушивание с любого места, «Начало здесь», «Конец здесь» и вырезание кусков.
import SwiftUI
import AppKit
import AVFoundation

/// Картинка формы волны всего файла (через ffmpeg — работает для любого формата) и его длительность
final class WaveLoader: ObservableObject {
    @Published var image: NSImage?
    @Published var duration: Double

    init(input: URL?, duration: Double?) {
        self.duration = duration ?? 0
        guard let t = ToolsManager.shared.tools, let input = input else { return }
        let needDur = (duration ?? 0) <= 0
        DispatchQueue.global(qos: .userInitiated).async {
            if needDur {
                let d = MediaInfo.probe(t, input).duration ?? 0
                DispatchQueue.main.async { self.duration = d }
            }
            let p = Process()
            p.executableURL = t.ffmpeg
            p.arguments = ["-hide_banner", "-loglevel", "error", "-nostdin", "-i", input.path,
                           "-filter_complex", "[0:a:0]aformat=channel_layouts=mono,showwavespic=s=1600x240:colors=0x3B82F6",
                           "-frames:v", "1", "-f", "image2pipe", "-c:v", "png", "-"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            var img: NSImage?
            if (try? p.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 { img = NSImage(data: data) }
            }
            DispatchQueue.main.async { self.image = img }
        }
    }
}

/// Прослушивание: системный плеер (MP3, M4A, WAV, AIFF, FLAC, звук из MP4 и MOV). Форматы, которые система не играет
/// (OGG, Opus, MKV…), редактировать можно, но без прослушивания
final class AudioPreview: ObservableObject {
    @Published var playing = false
    @Published var playable = true
    let player: AVPlayer
    private var token: Any?
    private var statusObs: NSKeyValueObservation?
    /// Время плеера → маркер редактора
    var onTime: ((Double) -> Void)?
    /// Конец оставляемого звука: дальше проигрывание не идёт
    var stopAt: Double?

    init(url: URL?) {
        player = url.map { AVPlayer(url: $0) } ?? AVPlayer()
        statusObs = player.currentItem?.observe(\.status, options: [.new]) { [weak self] it, _ in
            if it.status == .failed { DispatchQueue.main.async { self?.playable = false; self?.playing = false } }
        }
        token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main) { [weak self] time in
            guard let self = self, self.playing else { return }
            let s = time.seconds
            guard s.isFinite else { return }
            if let e = self.stopAt, s >= e - 0.02 { self.pause() }
            self.onTime?(s)
        }
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) { [weak self] _ in
            self?.pause()
        }
    }

    func play(from t: Double) {
        guard playable else { NSSound.beep(); return }
        player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        playing = true
    }

    func pause() { player.pause(); playing = false }

    func seek(_ t: Double) {
        guard !playing else { return }
        player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    deinit {
        if let t = token { player.removeTimeObserver(t) }
        player.pause()
    }
}

struct AudioEditorView: View {
    let jobID: UUID
    @Environment(\.dismiss) private var dismiss
    @StateObject private var wave: WaveLoader
    @StateObject private var audio: AudioPreview
    @State private var edit: Edit
    @State private var t: Double = 0
    @State private var cutMark: Double?
    @State private var fromPlayer = false
    private let title: String

    init(jobID: UUID) {
        self.jobID = jobID
        let job = AudioConverter.shared.jobs.first { $0.id == jobID }
        title = job?.input.lastPathComponent ?? ""
        _edit = State(initialValue: job?.edit ?? Edit())
        _wave = StateObject(wrappedValue: WaveLoader(input: job?.input, duration: job?.duration))
        _audio = StateObject(wrappedValue: AudioPreview(url: job?.input))
    }

    private var dur: Double { wave.duration }
    /// Куски, которые будут убраны: всё, что между оставляемыми и по краям
    private var removed: [Segment] {
        guard dur > 0 else { return [] }
        var out: [Segment] = []
        var cur = 0.0
        for k in edit.keep(dur) { if k.a > cur + 0.001 { out.append(Segment(a: cur, b: k.a)) }; cur = k.b }
        if dur > cur + 0.001 { out.append(Segment(a: cur, b: dur)) }
        return out
    }
    private var maxT: Double { max(0, dur - 0.05) }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "waveform", title: title, subtitle: L("ed.subAudio"))

            // форма волны с тем, что останется и что будет убрано, и маркером; тяните мышью
            GeometryReader { g in
                let w = g.size.width
                let x: (Double) -> CGFloat = { v in dur > 0 ? CGFloat(v / dur) * w : 0 }
                ZStack(alignment: .leading) {
                    Color(nsColor: .textBackgroundColor)
                    if let img = wave.image {
                        Image(nsImage: img).resizable().frame(width: w, height: g.size.height)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    // убираемое — красноватой заливкой поверх волны
                    ForEach(Array(removed.enumerated()), id: \.offset) { _, r in
                        Rectangle().fill(Color.red.opacity(0.28)).frame(width: max(1, x(r.b) - x(r.a))).offset(x: x(r.a))
                    }
                    if let m = cutMark {
                        Rectangle().fill(Color.orange).frame(width: 3).offset(x: x(m) - 1.5)
                    }
                    Rectangle().fill(Color.primary).frame(width: 2).offset(x: x(t) - 1)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    guard dur > 0, w > 0 else { return }
                    t = min(max(0, Double(v.location.x / w) * dur), maxT)
                })
            }
            .frame(minHeight: 200)
            .padding(8)
            .mZone()

            TrimControls(dur: dur, edit: $edit, t: $t, cutMark: $cutMark) {
                Button { togglePlay() } label: {
                    MLabel(audio.playing ? L("ed.pause") : L("ed.play"), audio.playing ? "pause.fill" : "play.fill", .blue)
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!audio.playable || dur <= 0)
                .help(audio.playable ? L("ed.playHelp") : L("ed.noPlay"))
            }

            MButtonPanel(status: !audio.playable ? L("ed.noPlay")
                         : (dur > 0 ? LF("ed.remains", formatTime(edit.keptDuration(dur), precise: true), formatTime(dur, precise: true))
                                    : L("ed.detecting"))) {
                mPanelButton(L("ed.resetAll")) { edit = Edit(); cutMark = nil }
                    .disabled(!edit.isActive && cutMark == nil)
                mPanelButton(L("common.cancel")) { audio.pause(); dismiss() }.keyboardShortcut(.cancelAction)
                mPanelButton(L("common.done"), prominent: true) {
                    audio.pause()
                    AudioConverter.shared.setEdit(jobID, edit)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(10)
        .frame(width: 820, height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
        .mToolStyle()
        .onAppear {
            audio.onTime = { s in fromPlayer = true; t = min(s, maxT) }
        }
        .onChange(of: t) { v in
            // маркер двигали рукой во время прослушивания — слушаем с нового места
            if fromPlayer { fromPlayer = false; return }
            if audio.playing { audio.play(from: v) } else { audio.seek(v) }
        }
        .onDisappear { audio.pause() }
    }

    /// Пуск — с маркера; если он в вырезанном куске или за концом — с ближайшего оставляемого места; играет до конца оставляемого
    private func togglePlay() {
        if audio.playing { audio.pause(); return }
        let keep = edit.keep(dur)
        var from = t
        if let s = keep.first(where: { from < $0.b - 0.05 }) { from = max(from, s.a) } else if let s = keep.first { from = s.a }
        audio.stopAt = keep.last?.b
        if abs(from - t) > 0.001 { fromPlayer = true; t = from }
        audio.play(from: from)
    }

}
