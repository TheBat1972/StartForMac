// Камера и микрофон: один сеанс съёмки на всю программу. Кадр показывается всюду, где стоит камео, и при записи пишется в файл.
import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

final class Cam: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let shared = Cam()
    static let size = CGSize(width: 1280, height: 720)

    /// Фон за человеком. Названия — как в файле PowerPoint
    enum Back: String, CaseIterable {
        case plain = "Normal", blur = "Blur", none = "Removed"
        var title: String { self == .plain ? "Как есть" : (self == .blur ? "Размытый" : "Без фона") }
        var icon: String { self == .plain ? "person.crop.rectangle" : (self == .blur ? "camera.filters" : "person.fill") }
    }

    @Published private(set) var live = false            // кадры идут
    @Published private(set) var level = 0.0             // громкость микрофона, 0…1
    @Published private(set) var cameras: [AVCaptureDevice] = []
    @Published private(set) var mics: [AVCaptureDevice] = []
    @Published var camera = UserDefaults.standard.string(forKey: "camDevice") ?? "" { didSet { UserDefaults.standard.set(camera, forKey: "camDevice"); apply() } }
    @Published var mic = UserDefaults.standard.string(forKey: "micDevice") ?? "" { didSet { UserDefaults.standard.set(mic, forKey: "micDevice"); apply() } }

    private let session = AVCaptureSession(), queue = DispatchQueue(label: "presentation.camera", qos: .userInteractive)
    private let pictures = AVCaptureVideoDataOutput(), sounds = AVCaptureAudioDataOutput()
    private var asks: [String: (camera: Bool, mic: Bool)] = [:], wired = false
    private let layers = NSHashTable<CALayer>.weakObjects()
    private var shown: [CVPixelBuffer] = []             // последние кадры держатся, пока слой их показывает

    // Ниже — только в очереди съёмки
    private var back = Back.plain, scene: CIImage?, tape: Tape?, pool: CVPixelBufferPool?, heard = 0.0
    private let ci = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private let person: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .balanced
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let vision = VNSequenceRequestHandler()

    private override init() {
        super.init()
        find()
        for n in [NSNotification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.find(); self?.apply() }
        }
    }

    func find() {
        var kinds: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) { kinds += [.external, .continuityCamera] } else { kinds.append(.externalUnknown) }
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes: kinds, mediaType: .video, position: .unspecified).devices
        var ears: [AVCaptureDevice.DeviceType] = [.builtInMicrophone]
        if #available(macOS 14.0, *) { ears = [.microphone] } else { ears.append(.externalUnknown) }
        var seen = Set<String>()
        mics = AVCaptureDevice.DiscoverySession(deviceTypes: ears, mediaType: .audio, position: .unspecified).devices.filter { seen.insert($0.uniqueID).inserted }
    }
    var cameraNow: AVCaptureDevice? { cameras.first { $0.uniqueID == camera } ?? AVCaptureDevice.default(for: .video) ?? cameras.first }
    var micNow: AVCaptureDevice? { mics.first { $0.uniqueID == mic } ?? AVCaptureDevice.default(for: .audio) ?? mics.first }

    // MARK: Разрешения

    /// Спросить до начала показа: поверх полного экрана окно с вопросом не увидеть
    static func ready(camera: Bool, mic: Bool, _ done: @escaping (Bool) -> Void) {
        func one(_ t: AVMediaType, _ need: Bool, _ next: @escaping (Bool) -> Void) {
            guard need else { next(true); return }
            switch AVCaptureDevice.authorizationStatus(for: t) {
            case .authorized: next(true)
            case .notDetermined: AVCaptureDevice.requestAccess(for: t) { ok in DispatchQueue.main.async { next(ok) } }
            default: next(false)
            }
        }
        one(.video, camera) { a in one(.audio, mic) { b in done(a && b) } }
    }
    static func refused() {
        let a = NSAlert()
        a.messageText = T("Нет доступа к камере или микрофону")
        a.informativeText = T("Разрешите его для «Презентации» в Системных настройках: «Конфиденциальность и безопасность» → «Камера» и «Микрофон».")
        a.addButton(withTitle: T("Открыть настройки")); a.addButton(withTitle: T("Отмена"))
        if a.runModal() == .alertFirstButtonReturn, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") { NSWorkspace.shared.open(u) }
    }

    // MARK: Включение

    /// Камера работает, пока она кому-то нужна: редактору, показу или записи
    func want(_ who: String, camera: Bool, mic: Bool = false) {
        let old = asks[who]
        if old?.camera ?? false == camera, old?.mic ?? false == mic { return }
        if camera || mic { asks[who] = (camera: camera, mic: mic) } else { asks[who] = nil }
        apply()
    }
    private func apply() {
        let c = asks.values.contains { $0.camera } && AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        let m = asks.values.contains { $0.mic } && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let eye = c ? cameraNow : nil, ear = m ? micNow : nil
        queue.async { [weak self] in self?.wire(eye, ear) }
        if !c { live = false; shown = [] }
        if !m { level = 0 }
    }
    private func wire(_ eye: AVCaptureDevice?, _ ear: AVCaptureDevice?) {
        let want = [eye, ear].compactMap { $0?.uniqueID }, have = session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device.uniqueID }
        if Set(want) != Set(have) {
            session.beginConfiguration()
            session.inputs.forEach { session.removeInput($0) }
            if !wired {
                wired = true
                pictures.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                pictures.alwaysDiscardsLateVideoFrames = true
                pictures.setSampleBufferDelegate(self, queue: queue)
                sounds.setSampleBufferDelegate(self, queue: queue)
                if session.canAddOutput(pictures) { session.addOutput(pictures) }
                if session.canAddOutput(sounds) { session.addOutput(sounds) }
            }
            for d in [eye, ear].compactMap({ $0 }) { if let i = try? AVCaptureDeviceInput(device: d), session.canAddInput(i) { session.addInput(i) } }
            session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
            session.commitConfiguration()
        }
        if want.isEmpty { if session.isRunning { session.stopRunning() } } else if !session.isRunning { session.startRunning() }
    }

    func setBack(_ b: Back) { queue.async { self.back = b } }
    /// Что на слайде за камео: при записи без фона человек ложится прямо на слайд
    func setScene(_ i: CIImage?) { queue.async { self.scene = i } }
    /// Кадры и звук пойдут в этот файл. Прежний файл больше ничего не получит
    func record(_ t: Tape?) { queue.async { self.tape = t } }
    /// Выполнить после всего, что уже снято
    func after(_ f: @escaping () -> Void) { queue.async(execute: f) }

    func attach(_ l: CALayer) {
        layers.add(l)
        if let b = shown.last, let s = CVPixelBufferGetIOSurface(b)?.takeUnretainedValue() { l.contents = s }
    }

    // MARK: Кадры

    func captureOutput(_ o: AVCaptureOutput, didOutput sb: CMSampleBuffer, from c: AVCaptureConnection) {
        if o === sounds {
            tape?.sound(sb)
            let now = CACurrentMediaTime()
            if now - heard > 0.08 {
                heard = now
                let db = Double(c.audioChannels.map { $0.averagePowerLevel }.max() ?? -60), v = min(1, max(0, (db + 62) / 50))      // шкала под обычную речь: микрофоны Mac пишут тихо
                DispatchQueue.main.async { self.level = v }
            }
            return
        }
        guard let raw = CMSampleBufferGetImageBuffer(sb), let made = paint(raw) else { return }
        tape?.frame(made.file, CMSampleBufferGetPresentationTimeStamp(sb))
        let b = made.screen
        DispatchQueue.main.async { self.show(b) }
    }
    private func show(_ b: CVPixelBuffer) {
        guard asks.values.contains(where: { $0.camera }), let s = CVPixelBufferGetIOSurface(b)?.takeUnretainedValue() else { return }
        shown.append(b)
        if shown.count > 3 { shown.removeFirst() }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in layers.allObjects { l.contents = s }
        CATransaction.commit()
        if !live { live = true }
    }

    /// Кадр для экрана и кадр для файла: они разные, только когда фон убран
    private func paint(_ raw: CVPixelBuffer) -> (screen: CVPixelBuffer, file: CVPixelBuffer)? {
        let W = Cam.size.width, H = Cam.size.height, w = CGFloat(CVPixelBufferGetWidth(raw)), h = CGFloat(CVPixelBufferGetHeight(raw))
        if back == .plain, w == W, h == H, CVPixelBufferGetIOSurface(raw) != nil { return (raw, raw) }
        let k = max(W / w, H / h), full = CGRect(origin: .zero, size: Cam.size)
        let src = CIImage(cvPixelBuffer: raw).transformed(by: CGAffineTransform(scaleX: k, y: k)).transformed(by: CGAffineTransform(translationX: (W - w * k) / 2, y: (H - h * k) / 2)).cropped(to: full)
        guard back != .plain else { return draw(src).map { ($0, $0) } }
        try? vision.perform([person], on: raw)
        guard let m = person.results?.first?.pixelBuffer else { return draw(src).map { ($0, $0) } }
        let mw = CGFloat(CVPixelBufferGetWidth(m)), mh = CGFloat(CVPixelBufferGetHeight(m))
        let mask = CIImage(cvPixelBuffer: m).transformed(by: CGAffineTransform(scaleX: w * k / mw, y: h * k / mh)).transformed(by: CGAffineTransform(translationX: (W - w * k) / 2, y: (H - h * k) / 2)).cropped(to: full)
        func over(_ under: CIImage) -> CIImage {
            let f = CIFilter.blendWithRedMask()
            f.inputImage = src; f.backgroundImage = under; f.maskImage = mask
            return (f.outputImage ?? src).cropped(to: full)
        }
        func fog() -> CIImage { src.clampedToExtent().applyingGaussianBlur(sigma: 20).cropped(to: full) }
        if back == .blur { return draw(over(fog())).map { ($0, $0) } }
        guard let a = draw(over(CIImage(color: .clear).cropped(to: full))) else { return nil }
        guard tape != nil else { return (a, a) }
        return (a, draw(over(scene ?? fog())) ?? a)
    }
    private func draw(_ i: CIImage) -> CVPixelBuffer? {
        if pool == nil {
            let a: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(Cam.size.width),
                                    kCVPixelBufferHeightKey as String: Int(Cam.size.height), kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
            CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &pool)
        }
        var b: CVPixelBuffer?
        guard let p = pool, CVPixelBufferPoolCreatePixelBuffer(nil, p, &b) == kCVReturnSuccess, let out = b else { return nil }
        ci.render(i, to: out, bounds: CGRect(origin: .zero, size: Cam.size), colorSpace: nil)
        return out
    }
}

/// Файл записи одного слайда. Все вызовы, кроме создания, идут из очереди съёмки
final class Tape {
    let url: URL, film: Bool, ears: Bool
    private let w: AVAssetWriter
    private var v: AVAssetWriterInput?, a: AVAssetWriterInput?, glue: AVAssetWriterInputPixelBufferAdaptor?
    private var zero: CMTime?, gap = CMTime.zero, last = CMTime.zero, lastV = CMTime(value: -1, timescale: 1), lastA = CMTime(value: -1, timescale: 1)
    private var held = false, woke = false

    init?(film: Bool, sound: Bool) {
        self.film = film; ears = sound
        url = FileManager.default.temporaryDirectory.appendingPathComponent("presentation-take-" + UUID().uuidString + (film ? ".mp4" : ".m4a"))
        guard let x = try? AVAssetWriter(outputURL: url, fileType: film ? .mp4 : .m4a) else { return nil }
        w = x
        if film {
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(Cam.size.width), AVVideoHeightKey: Int(Cam.size.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000, AVVideoMaxKeyFrameIntervalKey: 60, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel] as [String: Any]])
            i.expectsMediaDataInRealTime = true
            glue = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil)
            if w.canAdd(i) { w.add(i) }
            v = i
        }
        if sound {
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
            i.expectsMediaDataInRealTime = true
            if w.canAdd(i) { w.add(i) }
            a = i
        }
        guard w.startWriting() else { return nil }
        w.startSession(atSourceTime: .zero)
    }

    /// Время внутри файла: паузы из него вырезаны
    private func place(_ t: CMTime) -> CMTime? {
        guard !held else { return nil }
        if woke { woke = false; gap = gap + (t - last) }
        guard let z = zero else { zero = t; last = t; return .zero }
        if t > last { last = t }
        return t - z - gap
    }
    func hold(_ on: Bool) { if held, !on { woke = true }; held = on }

    func frame(_ b: CVPixelBuffer, _ t: CMTime) {
        guard let i = v, let g = glue, let q = place(t), q > lastV, i.isReadyForMoreMediaData else { return }
        if g.append(b, withPresentationTime: q) { lastV = q }
    }
    func sound(_ s: CMSampleBuffer) {
        guard let i = a, !film || zero != nil else { return }        // с камерой запись начинается с первого кадра
        guard let q = place(CMSampleBufferGetPresentationTimeStamp(s)), q >= .zero, q > lastA, i.isReadyForMoreMediaData else { return }
        var t = CMSampleTimingInfo(), new: CMSampleBuffer?
        guard CMSampleBufferGetSampleTimingInfo(s, at: 0, timingInfoOut: &t) == noErr else { return }
        t.presentationTimeStamp = q
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &t, sampleBufferOut: &new) == noErr, let n = new else { return }
        if i.append(n) { lastA = q }
    }
    /// false — записать ничего не вышло
    func close(_ done: @escaping (Bool) -> Void) {
        guard zero != nil, w.status == .writing else { drop(); done(false); return }
        v?.markAsFinished(); a?.markAsFinished()
        w.finishWriting { done(self.w.status == .completed) }
    }
    func drop() { if w.status == .writing { w.cancelWriting() }; try? FileManager.default.removeItem(at: url) }
}
