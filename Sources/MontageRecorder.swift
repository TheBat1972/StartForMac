// MontageRecorder.swift — запись голоса (или любого источника звука) на звуковую дорожку «Видео монтажа» под проигрывание монтажа
import Foundation
import AppKit
import AVFoundation
import SwiftUI

final class MontageRecorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    static let shared = MontageRecorder()
    override init() { super.init(); refreshDevices() }

    enum State: Equatable { case idle, preparing(Int, Int), waiting, recording }

    @Published var devices: [AVCaptureDevice] = []
    @Published var deviceID: String = UserDefaults.standard.string(forKey: "montageRecDevice") ?? "" {
        didSet { UserDefaults.standard.set(deviceID, forKey: "montageRecDevice") }
    }
    /// Номер звуковой дорожки для записи (A1 = 0); −1 — свободная дорожка сама
    @Published var trackOrdinal: Int = UserDefaults.standard.object(forKey: "montageRecTrack") as? Int ?? -1 {
        didSet { UserDefaults.standard.set(trackOrdinal, forKey: "montageRecTrack") }
    }
    @Published var state: State = .idle
    /// Пока идёт запись: уровни звука (0…1, по шагу таймера) и дорожка, куда ляжет запись — монтажный стол рисует растущую волну
    @Published var liveLevels: [Float] = []
    var liveStart = 0.0
    var liveTrack: Int?
    @Published var elapsed: Double = 0
    @Published var message: String?

    private var session: AVCaptureSession?
    private var output: AVCaptureAudioFileOutput?
    private var timer: Timer?
    private var startT = 0.0           // время монтажа, с которого началась запись
    private var fileURL: URL?
    private var stopRequested = false
    private var idleTicks = 0
    private var waitTicks = 0
    private var started = Date()

    var busy: Bool { state != .idle }

    func refreshDevices() {
        var types: [AVCaptureDevice.DeviceType] = [.builtInMicrophone]
        if #available(macOS 14.0, *) { types.append(.external) } else { types.append(.externalUnknown) }
        devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified).devices
        if !devices.contains(where: { $0.uniqueID == deviceID }) { deviceID = AVCaptureDevice.default(for: .audio)?.uniqueID ?? devices.first?.uniqueID ?? "" }
    }

    var deviceName: String { devices.first(where: { $0.uniqueID == deviceID })?.localizedName ?? T("нет источника звука") }

    private var m: MontageModel { MontageModel.shared }

    // MARK: старт

    func start() {
        guard state == .idle else { return }
        message = nil
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: begin()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { if ok { self.begin() } else { self.message = T("Нет доступа к микрофону: разрешите его в «Системные настройки» → «Конфиденциальность и безопасность» → «Микрофон».") } }
            }
        default:
            message = T("Нет доступа к микрофону: разрешите его в «Системные настройки» → «Конфиденциальность и безопасность» → «Микрофон».")
        }
    }

    private func begin() {
        refreshDevices()
        guard let dev = devices.first(where: { $0.uniqueID == deviceID }) else { message = T("Нет источника звука"); return }
        guard m.contentEnd > 0.2 else { message = T("На дорожках пока ничего нет"); return }
        guard ToolsManager.shared.tools != nil else { message = T("Не найден ffmpeg"); return }
        if m.playhead >= m.contentEnd - 0.2 { m.playhead = 0 }
        stopRequested = false
        m.recordingMode = true
        m.isPlaying = false
        m.closePreview()
        state = .preparing(0, 1)
        // все куски до конца собираются заранее (уже собранные берутся из кеша): иначе воспроизведение запнётся и голос уедет
        m.prepareChunks(from: m.playhead, progress: { [weak self] k, n in self?.state = .preparing(k + 1, n) }) { [weak self] ok in
            guard let self = self else { return }
            if self.stopRequested || !ok { self.finishWithoutTake(ok ? nil : T("Не удалось подготовить просмотр")); return }
            self.beginTake(dev)
        }
    }

    private func beginTake(_ dev: AVCaptureDevice) {
        do {
            let s = AVCaptureSession()
            let input = try AVCaptureDeviceInput(device: dev)
            let out = AVCaptureAudioFileOutput()
            out.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                                 AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
            s.beginConfiguration()
            guard s.canAddInput(input), s.canAddOutput(out) else { throw MError(T("Источник звука не открылся")) }
            s.addInput(input); s.addOutput(out)
            s.commitConfiguration()
            session = s; output = out
            DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
        } catch { finishWithoutTake(error.localizedDescription); return }
        state = .waiting
        startT = m.playhead
        waitTicks = 0; idleTicks = 0; elapsed = 0
        m.playFromMarker()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        switch state {
        case .waiting:
            waitTicks += 1
            // запись включается, когда просмотр действительно пошёл: так голос ложится в то место, где маркер был в этот момент
            if stopRequested || waitTicks > 400 { finishWithoutTake(stopRequested ? nil : T("Просмотр не запустился")); return }
            if m.playerURL != nil, m.isPlaying, m.playhead > startT + 0.02, let o = output, let s = session, s.isRunning {
                let dir = MontageModel.projectDir.appendingPathComponent("Записи", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
                let url = dir.appendingPathComponent(T("Запись голоса") + " " + f.string(from: Date()) + ".wav")
                try? FileManager.default.removeItem(at: url)
                fileURL = url
                liveLevels = []
                liveStart = m.playhead
                let left = max(1, m.contentEnd - m.playhead)
                liveTrack = trackOrdinal >= 0 && trackOrdinal < MTracks.audio ? MTracks.video + trackOrdinal : m.freeTrack(false, at: m.playhead, length: left)
                state = .recording
                o.startRecording(to: url, outputFileType: .wav, recordingDelegate: self)
            }
        case .recording:
            elapsed = Date().timeIntervalSince(started)
            // уровень с микрофона: средняя мощность в дБ → 0…1 (корень — чтобы тихий голос был виден)
            let db = output?.connections.first?.audioChannels.first?.averagePowerLevel ?? -120
            liveLevels.append(Float(sqrt(pow(10, Double(max(-80, db)) / 20))))
            let atEnd = m.playhead >= m.contentEnd - 0.08
            if !m.isPlaying && !m.restarting { idleTicks += 1 } else { idleTicks = 0 }
            if stopRequested || atEnd || idleTicks > 20 { stop() }
        default: break
        }
    }

    // MARK: конец

    func stop() {
        stopRequested = true
        switch state {
        case .preparing: m.cancelPrepare()
        case .recording:
            timer?.invalidate(); timer = nil
            m.isPlaying = false
            output?.stopRecording()
        default: break
        }
    }

    private func finishWithoutTake(_ err: String?) {
        timer?.invalidate(); timer = nil
        session?.stopRunning(); session = nil; output = nil
        m.recordingMode = false
        m.isPlaying = false
        state = .idle
        liveLevels = []; liveTrack = nil
        message = err
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.started = Date()
            self.startT = self.m.estimatedPlayhead(Date())     // где был маркер в момент начала записи
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            let ok = (error as NSError?).map { ($0.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true } ?? true
            let t0 = self.startT
            self.timer?.invalidate(); self.timer = nil
            self.session?.stopRunning(); self.session = nil; self.output = nil
            self.m.recordingMode = false
            self.state = .idle
            self.liveLevels = []; self.liveTrack = nil
            guard ok, FileManager.default.fileExists(atPath: outputFileURL.path) else { self.message = error?.localizedDescription ?? T("Запись не получилась"); return }
            let dur = CMTimeGetSeconds(AVURLAsset(url: outputFileURL).duration)
            guard dur.isFinite, dur > 0.1 else { try? FileManager.default.removeItem(at: outputFileURL); self.message = T("Запись получилась пустой"); return }
            self.place(outputFileURL, duration: dur, at: t0)
        }
    }

    private func place(_ url: URL, duration: Double, at t0: Double) {
        var med = MMedia(path: url.path, name: url.lastPathComponent)
        med.duration = duration; med.hasAudio = true; med.hasVideo = false; med.probed = true
        med.bookmark = try? url.bookmarkData()
        let before = Set(m.project.clips.map { $0.id })
        m.project.media.append(med)
        m.add(med, track: trackOrdinal >= 0 && trackOrdinal < MTracks.audio ? MTracks.video + trackOrdinal : nil, at: t0)
        if let i = m.project.clips.firstIndex(where: { !before.contains($0.id) && $0.path == url.path }) { m.project.clips[i].rec = true }
        m.playhead = t0
        m.closePreview()
    }
}


/// Растущий клип записи на монтажном столе: от места начала до маркера, с волной уровня в реальном времени
struct MRecLiveView: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var rec = MontageRecorder.shared
    let rowH: CGFloat

    var body: some View {
        if rec.state == .recording, let t = rec.liveTrack, let row = MTracks.order.firstIndex(of: t) {
            let x0 = CGFloat(rec.liveStart * m.pps)
            let w = max(4, CGFloat((m.estimatedPlayhead(Date()) - rec.liveStart) * m.pps))     // перерисовка — с каждым новым уровнем (≈30 раз в секунду)
            let h = rowH - 6
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5).fill(Color.red.opacity(0.55))
                Canvas { ctx, size in
                    let lv = rec.liveLevels
                    guard lv.count > 1 else { return }
                    let step = size.width / CGFloat(lv.count)
                    var p = Path()
                    for (i, v) in lv.enumerated() {
                        let bh = max(1, CGFloat(v) * size.height * 0.9)
                        p.addRect(CGRect(x: CGFloat(i) * step, y: (size.height - bh) / 2, width: max(1, step), height: bh))
                    }
                    ctx.fill(p, with: .color(.white.opacity(0.85)))
                }
                Text("● " + T("Запись")).font(.system(size: 10, weight: .bold)).foregroundColor(.white).padding(.leading, 6)
            }
            .frame(width: w, height: h)
            .offset(x: x0, y: CGFloat(row) * rowH + 3)
            .allowsHitTesting(false)
        }
    }
}
