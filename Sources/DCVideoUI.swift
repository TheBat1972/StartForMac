// Инструмент «Загрузка и конвертация» (раньше — отдельное приложение Download and Convert).
// Раздел «Видео → MP4»: окно, редактор обрезки, полоса времени.
import SwiftUI
import AppKit

struct EditTarget: Identifiable { let id: UUID }

struct VideoView: View {
    @ObservedObject var c = VideoConverter.shared
    @ObservedObject var tm = ToolsManager.shared
    @State private var targeted = false
    @State private var editing: EditTarget?

    var body: some View {
        SectionPage {
            VStack(alignment: .leading, spacing: 9) {
                OptionRow(L("vid.merge")) {
                    Toggle(L("vid.merge.on"), isOn: $c.mergeAll).toggleStyle(.checkbox).fixedSize()
                }
                if c.mergeAll {
                    OptionRow("") {
                        Toggle(L("vid.merge.copy"), isOn: $c.mergeCopy).toggleStyle(.checkbox).fixedSize()
                    }
                    OptionRow("") { HintText(c.mergeCopy ? L("vid.merge.hintCopy") : L("vid.merge.hintEnc")) }
                }
                Group {
                OptionRow(L("pre.title"), alignment: .center) { PresetBar(presets: c.presets) }
                OptionRow(L("vid.sound")) {
                    Picker("", selection: $c.sound) {
                        ForEach(SoundMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .disabled(!c.format.hasAudio)
                }
                if c.format.hasAudio && c.sound == .only {
                    // режим «Только звук»: форматы и качество — звуковые
                    OptionRow(L("common.format")) {
                        Picker("", selection: $c.audioFormat) {
                            ForEach(AudioFormat.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    OptionRow("") { HintText(c.audioFormat.hint) }
                    OptionRow(L("common.quality")) {
                        if c.audioFormat.isLossy {
                            Picker("", selection: $c.audioKbps) {
                                ForEach([128, 192, 256, 320], id: \.self) { Text(LF("aud.kbps", String($0))).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        } else {
                            Text(L("aud.lossless")).foregroundColor(.secondary)
                        }
                    }
                } else {
                    OptionRow(L("common.format")) {
                        Picker("", selection: $c.format) {
                            ForEach(VideoFormat.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    OptionRow("") { HintText(c.format.hint) }
                    if c.format.usesCodecChoice {
                        OptionRow(L("vid.codec")) {
                            Picker("", selection: $c.codec) {
                                ForEach(Codec.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                        OptionRow("") { HintText(c.codec.hint) }
                    }
                    OptionRow(L("common.quality")) {
                        Picker("", selection: $c.quality) {
                            ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    if c.format != .gif {
                        OptionRow(L("vid.bitrate")) {
                            HStack(spacing: 8) {
                                Toggle(L("vid.bitrate.on"), isOn: $c.customBitrate).toggleStyle(.checkbox).fixedSize()
                                if c.customBitrate {
                                    TextField("8", text: $c.bitrateMbps).textFieldStyle(MFieldStyle()).frame(width: 60)
                                    Text(L("vid.bitrate.unit")).foregroundColor(.secondary)
                                }
                            }
                        }
                        if c.customBitrate {
                            OptionRow("") {
                                if let v = c.bitrateValue {
                                    // примерный размер на минуту: видео + звук 160 кбит/с
                                    let mb = (v * 1000 + 160) * 60 / 8 / 1000
                                    HintText(LF("vid.bitrate.hint", String(format: "%.0f", mb)))
                                } else {
                                    Text(L("vid.bitrate.bad")).font(.caption).foregroundColor(.red)
                                }
                            }
                        }
                    }
                    OptionRow(L("vid.resize")) {
                        Picker("", selection: $c.size) {
                            ForEach(VideoSize.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().fixedSize().disabled(c.format == .gif)
                    }
                    if c.size == .custom && c.format != .gif {
                        OptionRow("") {
                            HStack(spacing: 6) {
                                TextField("1920", text: $c.resizeW).textFieldStyle(MFieldStyle()).frame(width: 70)
                                Text("×")
                                TextField("1080", text: $c.resizeH).textFieldStyle(MFieldStyle()).frame(width: 70)
                                Text("px").foregroundColor(.secondary)
                            }
                        }
                        OptionRow("") {
                            if c.resizeBox == nil {
                                Text(L("vid.resize.bad")).font(.caption).foregroundColor(.red)
                            } else {
                                HintText(L("vid.resize.hint"))
                            }
                        }
                    } else if c.size != .original && c.format != .gif {
                        OptionRow("") { HintText(L("vid.resize.hintSide")) }
                    }
                }
                }
                // без перекомпрессии настройки не применяются: результат повторяет первый файл
                .disabled(c.mergeAll && c.mergeCopy).opacity(c.mergeAll && c.mergeCopy ? 0.45 : 1)
                OptionRow(L("common.saveTo")) {
                    Text(L("common.toDownloads"))
                }
            }
            .disabled(c.isRunning)
        } content: {
            if c.jobs.isEmpty {
                DropZone(icon: "film", title: L("vid.dropTitle"), subtitle: L("vid.dropSub"),
                         targeted: targeted) { c.add(chooseMediaFiles(prompt: L("common.add"))) }
            } else {
                List {
                    ForEach(c.jobs) { job in
                        JobRow(input: job.input, inputSize: job.inputSize, duration: job.duration, state: job.state,
                               edited: job.edit.isActive,
                               trimmedTo: job.duration.map { job.edit.keptDuration($0) },
                               canEdit: tm.tools != nil && !job.state.isRunning,
                               onEdit: { editing = EditTarget(id: job.id) },
                               onRetry: { c.retry(job.id) }, onRemove: { c.remove(job.id) })
                    }
                }
            }
        } bottom: {
            HStack {
                Button(L("common.add")) { c.add(chooseMediaFiles(prompt: L("common.add"))) }
                Button(L("common.clearFinished")) { c.clearFinished() }.disabled(!c.hasFinished)
                Button(L("common.clearAll")) { c.clearAll() }.disabled(!c.jobs.contains { !$0.state.isRunning })
                Spacer()
                if c.isRunning, let fc = c.forecastText {
                    Text(fc).font(.caption).monospacedDigit().foregroundColor(.secondary).lineLimit(1)
                } else if !c.isRunning, let est = c.sizeEstimate {
                    Text(T("Прогноз:") + " " + est).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        .help(T("Грубая оценка размера по настройкам вывода: он зависит от картинки. Во время вывода прогноз уточняется и показывается оставшееся время."))
                }
                Text(c.totalsText).font(.caption).foregroundColor(.secondary).lineLimit(1)
                if c.isRunning {
                    Button(L("common.stop")) { c.stop() }
                } else {
                    Button(L("common.convert")) { c.start() }
                        .keyboardShortcut(.defaultAction).buttonStyle(MButtonStyle(prominent: true))
                        .disabled(!c.hasWaiting || tm.tools == nil)
                }
            }
        }
        .fileDrop(targeted: $targeted) { c.add($0) }
        .sheet(item: $editing) { target in
            EditorView(jobID: target.id)
        }
    }
}

// MARK: - Обрезка

/// Показывает кадр в выбранный момент (через ffmpeg — работает для любого формата)
final class FrameLoader: ObservableObject {
    @Published var image: NSImage?
    @Published var duration: Double
    private let ffmpeg: URL?
    private let input: URL?
    private var busy = false
    private var queued: Double?

    init(input: URL?, duration: Double?) {
        let tools = ToolsManager.shared.tools
        self.ffmpeg = tools?.ffmpeg
        self.input = input
        self.duration = duration ?? 0
        if (duration ?? 0) <= 0, let t = tools, let input = input {
            DispatchQueue.global(qos: .userInitiated).async {
                let d = MediaInfo.probe(t, input).duration ?? 0
                DispatchQueue.main.async { self.duration = d }
            }
        }
    }

    func request(_ time: Double) {
        if busy { queued = time; return }
        guard let ffmpeg = ffmpeg, let input = input else { return }
        busy = true
        let p = Process()
        p.executableURL = ffmpeg
        p.arguments = ["-hide_banner", "-loglevel", "error", "-nostdin",
                       "-ss", String(format: "%.3f", max(0, time)), "-i", input.path,
                       "-frames:v", "1", "-vf", "scale=960:-2", "-f", "image2pipe", "-c:v", "png", "-"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        DispatchQueue.global(qos: .userInitiated).async {
            var img: NSImage?
            if (try? p.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 { img = NSImage(data: data) }
            }
            DispatchQueue.main.async {
                if let img = img { self.image = img }
                self.busy = false
                if let q = self.queued { self.queued = nil; self.request(q) }
            }
        }
    }
}

struct EditorView: View {
    let jobID: UUID
    @Environment(\.dismiss) private var dismiss
    @StateObject private var frames: FrameLoader
    @State private var edit: Edit
    @State private var t: Double = 0
    @State private var cutMark: Double?
    private let title: String

    init(jobID: UUID) {
        self.jobID = jobID
        let job = VideoConverter.shared.jobs.first { $0.id == jobID }
        title = job?.input.lastPathComponent ?? ""
        _edit = State(initialValue: job?.edit ?? Edit())
        _frames = StateObject(wrappedValue: FrameLoader(input: job?.input, duration: job?.duration))
    }

    private var dur: Double { frames.duration }
    private var maxT: Double { max(0, dur - 0.05) }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "film", title: title, subtitle: L("ed.subVideo"))

            // кадр под маркером
            ZStack {
                Color.black
                if let img = frames.image {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                }
            }
            .frame(minHeight: 280)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(8)
            .mZone()

            TrimControls(dur: dur, edit: $edit, t: $t, cutMark: $cutMark, leading: { EmptyView() })

            MButtonPanel(status: dur > 0 ? LF("ed.remains", formatTime(edit.keptDuration(dur), precise: true), formatTime(dur, precise: true))
                                         : L("ed.detecting")) {
                mPanelButton(L("ed.resetAll")) { edit = Edit(); cutMark = nil }
                    .disabled(!edit.isActive && cutMark == nil)
                mPanelButton(L("common.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                mPanelButton(L("common.done"), prominent: true) {
                    VideoConverter.shared.setEdit(jobID, edit)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(10)
        .frame(width: 820, height: 720)
        .background(Color(nsColor: .windowBackgroundColor))
        .mToolStyle()
        .onChange(of: t) { frames.request($0) }
        .onAppear { frames.request(0) }
    }

}

/// Общая часть редакторов обрезки (видео и звук): время и длительность, полоса времени, шаги, «Начало здесь», «Конец здесь»,
/// вырезание кусков и их список — в зоне окна, кнопки сгруппированы, как в окнах инструментов
struct TrimControls<Leading: View>: View {
    let dur: Double
    @Binding var edit: Edit
    @Binding var t: Double
    @Binding var cutMark: Double?
    @ViewBuilder var leading: () -> Leading

    private var maxT: Double { max(0, dur - 0.05) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                leading()
                Text(formatTime(t, precise: true)).font(.system(.title3, design: .monospaced))
                Spacer()
                HintText(L("ed.stepHint"))
            }

            Timeline(duration: dur, edit: edit, cutMark: cutMark, t: $t)
                .frame(height: 30)

            HStack(spacing: 8) {
                MToolGroup {
                    Button(L("ed.minus1")) { step(-1) }.keyboardShortcut(.leftArrow, modifiers: .shift)
                    Button(L("ed.minus01")) { step(-0.1) }.keyboardShortcut(.leftArrow, modifiers: [])
                    Button(L("ed.plus01")) { step(0.1) }.keyboardShortcut(.rightArrow, modifiers: [])
                    Button(L("ed.plus1")) { step(1) }.keyboardShortcut(.rightArrow, modifiers: .shift)
                }
                MToolGroup {
                    Button { setStart() } label: { MLabel(L("ed.startHere"), "arrow.right.to.line", .green) }
                        .keyboardShortcut("i", modifiers: [])
                        .help(L("ed.startHelp"))
                    Button { setEnd() } label: { MLabel(L("ed.endHere"), "arrow.left.to.line", .green) }
                        .keyboardShortcut("o", modifiers: [])
                        .help(L("ed.endHelp"))
                }
                MToolGroup {
                    Button { markCut() } label: {
                        MLabel(cutMark == nil ? L("ed.cutMarkStart") : L("ed.cutMarkEnd"), "scissors", .red)
                    }
                    .keyboardShortcut("x", modifiers: [])
                    .help(L("ed.cutHelp"))
                    if cutMark != nil {
                        Button(L("ed.cancelMark")) { cutMark = nil }
                    }
                }
                Spacer(minLength: 0)
            }
            .disabled(dur <= 0)

            HStack(spacing: 6) {
                Text(LF("ed.start", formatTime(edit.start, precise: true)))
                if edit.start > 0.01 {
                    Button(L("ed.reset")) { edit.start = 0 }.buttonStyle(.link)
                }
                Text("·").foregroundColor(.secondary)
                Text(LF("ed.end", edit.end.map { formatTime($0, precise: true) } ?? L("ed.toEnd")))
                if edit.end != nil {
                    Button(L("ed.reset")) { edit.end = nil }.buttonStyle(.link)
                }
            }
            .font(.callout)
            if !edit.cuts.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(edit.cuts) { cut in
                            HStack(spacing: 6) {
                                Image(systemName: "scissors").foregroundColor(.red)
                                Button("\(formatTime(cut.from, precise: true)) – \(formatTime(cut.to, precise: true))") {
                                    t = cut.from
                                }
                                .buttonStyle(.link)
                                Button { edit.cuts.removeAll { $0.id == cut.id } } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help(L("ed.dontCut"))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 70)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mZone()
    }

    private func step(_ d: Double) { t = min(max(0, t + d), maxT) }

    private func setStart() {
        edit.start = t
        if let e = edit.end, e <= t + 0.1 { edit.end = nil }
    }

    private func setEnd() {
        guard t > edit.start + 0.1 else { NSSound.beep(); return }
        edit.end = t
    }

    private func markCut() {
        if let m = cutMark {
            if abs(t - m) > 0.05 { edit.cuts.append(Cut(from: min(m, t), to: max(m, t))) } else { NSSound.beep() }
            cutMark = nil
        } else {
            cutMark = t
        }
    }
}

/// Полоса времени: синее — останется, красноватое — будет убрано. Тяните мышью.
struct Timeline: View {
    let duration: Double
    let edit: Edit
    let cutMark: Double?
    @Binding var t: Double

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let x: (Double) -> CGFloat = { v in duration > 0 ? CGFloat(v / duration) * w : 0 }
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.red.opacity(0.22))
                ForEach(Array(edit.keep(duration).enumerated()), id: \.offset) { _, s in
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.8))
                        .frame(width: max(1, x(s.b) - x(s.a)))
                        .offset(x: x(s.a))
                }
                if let m = cutMark {
                    Rectangle().fill(Color.orange).frame(width: 3).offset(x: x(m) - 1.5)
                }
                Rectangle().fill(Color.primary).frame(width: 2).offset(x: x(t) - 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard duration > 0, w > 0 else { return }
                t = min(max(0, Double(v.location.x / w) * duration), max(0, duration - 0.05))
            })
        }
    }
}
