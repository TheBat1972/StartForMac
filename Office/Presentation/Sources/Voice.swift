// Громкость рассказа. Микрофоны Mac пишут тихо, поэтому после записи голос выравнивается: одинаково на всех слайдах, чтобы тише и громче не менялось.
// Видео при этом не пересжимается.
import Foundation
import AVFoundation

enum Voice {
    static let rate = 48000.0

    /// Выровнять файлы. quiet — в записи почти нет звука
    static func level(_ files: [URL], _ done: @escaping (_ new: [URL: URL], _ quiet: Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var sounds: [URL: [Float]] = [:], powers: [Float] = []
            for u in files { if let s = read(u) { sounds[u] = s; powers += blocks(s) } }
            guard !powers.isEmpty else { DispatchQueue.main.async { done([:], !files.isEmpty) }; return }
            let loud = loudness(powers), quiet = loud < -68, gain = quiet ? 0 : min(36, max(0, -19 - loud))
            var out: [URL: URL] = [:]
            for (u, s) in sounds { if let n = write(u, s, Float(pow(10, gain / 20))) { out[u] = n } }
            DispatchQueue.main.async { done(out, quiet) }
        }
    }

    /// Мощность кусочков по 50 мс
    private static func blocks(_ s: [Float]) -> [Float] {
        let n = 2400
        return s.withUnsafeBufferPointer { p in
            stride(from: 0, to: p.count - n + 1, by: n).map { i in
                var q: Float = 0
                for k in i..<(i + n) { q += p[k] * p[k] }
                return q / Float(n)
            }
        }
    }
    /// Громкость самой речи, в децибелах: паузы между словами не считаются
    private static func loudness(_ b: [Float]) -> Double {
        let top = b.sorted()[Int(Double(b.count - 1) * 0.95)], said = b.filter { $0 > top / 316 }
        guard top > 0, !said.isEmpty else { return -120 }
        return 10 * log10(Double(said.reduce(0, +)) / Double(said.count))
    }

    /// Звук файла целиком, с начала и без пропусков; гул ниже 80 Гц срезан
    private static func read(_ u: URL) -> [Float]? {
        let a = AVURLAsset(url: u)
        guard let t = a.tracks(withMediaType: .audio).first, let r = try? AVAssetReader(asset: a) else { return nil }
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                                                                    AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1])
        guard r.canAdd(o) else { return nil }
        r.add(o)
        guard r.startReading() else { return nil }
        var s: [Float] = []
        while let b = o.copyNextSampleBuffer() {
            guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
            let at = Int((CMSampleBufferGetPresentationTimeStamp(b).seconds * rate).rounded()), n = CMBlockBufferGetDataLength(d) / 4
            guard n > 0 else { continue }
            if at > s.count, at - s.count < Int(rate) * 600 { s += [Float](repeating: 0, count: at - s.count) }
            var part = [Float](repeating: 0, count: n)
            let ok = part.withUnsafeMutableBytes { p in CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: p.baseAddress!) }
            if ok == kCMBlockBufferNoErr { s += part }
        }
        guard r.status == .completed, !s.isEmpty else { return nil }
        let w = 2 * Double.pi * 80 / rate, c = cos(w), al = sin(w) / 1.4142, a0 = 1 + al
        let b0 = (1 + c) / 2 / a0, b1 = -(1 + c) / a0, a1 = -2 * c / a0, a2 = (1 - al) / a0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        s.withUnsafeMutableBufferPointer { p in
            for i in 0..<p.count {
                let x = Double(p[i]), y = b0 * (x + x2) + b1 * x1 - a1 * y1 - a2 * y2
                x2 = x1; x1 = x; y2 = y1; y1 = y
                p[i] = Float(y)
            }
        }
        return s
    }

    /// Тот же файл с новым звуком: стерео, с самого начала. Видео переносится как есть
    private static func write(_ u: URL, _ s: [Float], _ gain: Float) -> URL? {
        let a = AVURLAsset(url: u), film = a.tracks(withMediaType: .video).first
        let to = u.deletingLastPathComponent().appendingPathComponent("voice-" + u.lastPathComponent)
        try? FileManager.default.removeItem(at: to)
        guard let w = try? AVAssetWriter(outputURL: to, fileType: film == nil ? .m4a : .mp4) else { return nil }
        let ear = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000])
        guard w.canAdd(ear) else { return nil }
        var reader: AVAssetReader?, pull: AVAssetReaderTrackOutput?, eye: AVAssetWriterInput?
        if let t = film {
            guard let r = try? AVAssetReader(asset: a), let hint = t.formatDescriptions.first else { return nil }
            let o = AVAssetReaderTrackOutput(track: t, outputSettings: nil), i = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: (hint as! CMFormatDescription))
            guard r.canAdd(o), w.canAdd(i) else { return nil }
            r.add(o); w.add(i)
            guard r.startReading() else { return nil }
            reader = r; pull = o; eye = i
        }
        w.add(ear)
        guard w.startWriting() else { return nil }
        w.startSession(atSourceTime: .zero)

        var kind = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                               mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0), form: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &kind, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &form) == noErr, let f = form else { return nil }
        /// Кусок звука от сэмпла i. Громкие места мягко прижимаются, а не срезаются
        func piece(_ i: Int, _ n: Int) -> CMSampleBuffer? {
            var both = [Float](repeating: 0, count: n * 2)
            for k in 0..<n {
                var v = s[i + k] * gain
                let m = abs(v)
                if m > 0.7 { v = (v < 0 ? -1 : 1) * (0.7 + 0.28 * tanh((m - 0.7) / 0.28)) }
                both[k * 2] = v; both[k * 2 + 1] = v
            }
            var d: CMBlockBuffer?, b: CMSampleBuffer?
            let size = n * 8
            guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size,
                                                     flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &d) == kCMBlockBufferNoErr, let block = d else { return nil }
            let ok = both.withUnsafeBytes { p in CMBlockBufferReplaceDataBytes(with: p.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
            guard ok == kCMBlockBufferNoErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: f, sampleCount: n,
                presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(rate)), packetDescriptions: nil, sampleBufferOut: &b) == noErr else { return nil }
            return b
        }

        var at = 0, heard = false, seen = eye == nil
        while !(heard && seen), w.status == .writing {
            var idle = true
            if !heard, ear.isReadyForMoreMediaData {
                idle = false
                let n = min(4800, s.count - at)
                if n <= 0 { ear.markAsFinished(); heard = true } else {
                    guard let b = piece(at, n), ear.append(b) else { w.cancelWriting(); return nil }
                    at += n
                }
            }
            if !seen, let i = eye, let o = pull, i.isReadyForMoreMediaData {
                idle = false
                if let b = o.copyNextSampleBuffer() {
                    if CMSampleBufferGetNumSamples(b) > 0, !i.append(b) { w.cancelWriting(); return nil }
                } else { i.markAsFinished(); seen = true }
            }
            if idle { usleep(2000) }
        }
        guard w.status == .writing, reader == nil || reader?.status == .completed else { w.cancelWriting(); return nil }
        let wait = DispatchSemaphore(value: 0)
        w.finishWriting { wait.signal() }
        wait.wait()
        return w.status == .completed ? to : nil
    }
}
