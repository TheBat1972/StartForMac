// MontageRecorder.swift — запись голоса (или любого источника звука) на звуковую дорожку «Видео монтажа» под проигрывание монтажа
import Foundation
import AppKit
import AVFoundation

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
                state = .recording
                o.startRecording(to: url, outputFileType: .wav, recordingDelegate: self)
            }
        case .recording:
            elapsed = Date().timeIntervalSince(started)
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
