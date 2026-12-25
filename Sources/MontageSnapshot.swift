import AppKit
import UniformTypeIdentifiers
import AVFoundation
import CoreImage
import ImageIO

// Снимок кадра: то, что сейчас под маркером (все слои, титры, цвет), в размере проекта.
// Либо сохраняется в PNG, либо ложится на дорожку как картинка. Файл — рядом с файлом проекта; если проекта нет, спрашиваем куда.

extension MontageModel {
    /// Цвет кадра видео (BT.709, как его показывает просмотр). Снимок хранит те же числа, что и видео, и помечен этим цветом:
    /// в просмотре он не темнее ролика, а вывод берёт числа как есть. Без пометки картинка считается sRGB и выглядит темнее
    static let videoSpace: CGColorSpace = CVImageBufferCreateColorSpaceFromAttachments([
        kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
        kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
        kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2] as CFDictionary)?.takeRetainedValue()
        ?? CGColorSpace(name: CGColorSpace.itur_709)!

    /// PNG с пометкой цвета видео (числа не пересчитываются)
    static func writeVideoPNG(_ cg: CGImage, to url: URL) -> Bool {
        guard let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dst, cg.copy(colorSpace: videoSpace) ?? cg, nil)
        return CGImageDestinationFinalize(dst)
    }

    func snapshotFrame(toTimeline: Bool) {
        guard busyText == nil, let t = ToolsManager.shared.tools else { return }
        if let sp = sourcePath { snapshotSource(sp, toTimeline: toTimeline, tools: t); return }
        let time = playhead
        // куда писать — спрашиваем до сборки, пока пользователь у окна
        let url: URL
        let stamp = Self.snapshotStamp(time)
        let base = (projectURL?.deletingPathExtension().lastPathComponent ?? T("Проект")) + " " + stamp + ".png"
        if toTimeline, let pu = projectURL {
            var u = pu.deletingLastPathComponent().appendingPathComponent(base)
            var i = 2
            while FileManager.default.fileExists(atPath: u.path) {
                u = pu.deletingLastPathComponent().appendingPathComponent((base as NSString).deletingPathExtension + " \(i).png"); i += 1
            }
            url = u
        } else {
            let p = NSSavePanel()
            p.allowedContentTypes = [.png]
            p.nameFieldStringValue = base
            p.message = toTimeline ? T("Куда положить снимок кадра?") : T("Сохранить кадр в PNG")
            if let d = projectURL?.deletingLastPathComponent() { p.directoryURL = d }
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        let proj = viewProjectFull, dir = Self.projectDir
        // новым движком — сразу, в размере проекта: тот же кадр, что на мониторе (с титрами). Клипы, которые движок показывает «запечёнными»
        // (эффекты), в запечённом куске меньше кадра — тогда снимок, как раньше, собирает ffmpeg в полном размере
        if engineActive, !proj.clips.contains(where: { MEnginePrep.needsBake($0) }),
           let b = MEngine.build(proj, maxSide: CGFloat(max(proj.width, proj.height)), split: false) {
            let fps = Double(max(1, proj.fps))
            let at = (time * fps).rounded(.down) / fps
            DispatchQueue.global(qos: .userInitiated).async {
                let gen = AVAssetImageGenerator(asset: b.comp)
                gen.videoComposition = b.video
                gen.requestedTimeToleranceBefore = .zero
                gen.requestedTimeToleranceAfter = .zero
                var ok = false
                // кадр снимается тем же путём, что и на мониторе (выход сборки → обычный цвет), а не генератором картинок:
                // тот переводил ролики HDR по-своему, и снимок выходил светлее и тусклее; генератор — запасной путь
                if let cg = Self.engineStill(b, at: at) {
                    ok = Self.writeVideoPNG(cg, to: url)
                } else if let cg = try? gen.copyCGImage(at: CMTime(seconds: at, preferredTimescale: 600), actualTime: nil),
                          let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dst, cg, nil)          // генератор отдаёт уже помеченную картинку — не перемечаем
                    ok = CGImageDestinationFinalize(dst)
                }
                DispatchQueue.main.async {
                    guard ok else { self.message = T("Снимок не получился"); return }
                    if toTimeline { self.placeSnapshot(url, at: time) }
                    else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            return
        }
        busyText = T("Снимок кадра…"); busyProgress = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = false
            if let plan = try? MontageRender.plan(proj, tools: t, from: time, to: time + 0.3, mode: .still(width: proj.width), tempDir: dir) {
                if let img = MontageRender.runStill(t, plan), let tiff = img.tiffRepresentation,
                   let cg = NSBitmapImageRep(data: tiff)?.cgImage {
                    ok = Self.writeVideoPNG(cg, to: url)
                }
                plan.cleanup()
            }
            DispatchQueue.main.async {
                self.busyText = nil
                guard ok else { self.message = T("Снимок не получился"); return }
                if toTimeline { self.placeSnapshot(url, at: time) }
                else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    /// Снимок кадра открытого исходного файла (в его полном размере, HDR — в обычный цвет той же формулой, что у вывода)
    private func snapshotSource(_ path: String, toTimeline: Bool, tools t: FFTools) {
        guard !sourceIsImage else { return }
        let at = sourceTime
        let base = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent + " " + Self.snapshotStamp(at) + ".png"
        let url: URL
        if toTimeline, let pu = projectURL {
            var u = pu.deletingLastPathComponent().appendingPathComponent(base)
            var i = 2
            while FileManager.default.fileExists(atPath: u.path) {
                u = pu.deletingLastPathComponent().appendingPathComponent((base as NSString).deletingPathExtension + " \(i).png"); i += 1
            }
            url = u
        } else {
            let p = NSSavePanel()
            p.allowedContentTypes = [.png]
            p.nameFieldStringValue = base
            p.message = toTimeline ? T("Куда положить снимок кадра?") : T("Сохранить кадр в PNG")
            if let d = projectURL?.deletingLastPathComponent() { p.directoryURL = d }
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        let hdr = media(path: path)?.hdr == true && t.hasToneMapping
        let tone = MEngineHDR.ffmpegToSDR(pq: media(path: path)?.hdrPQ == true, rgb: true) + ",format=rgb24"       // та же таблица, что у вывода и окна просмотра
        var args = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-ss", String(format: "%.3f", max(0, at)), "-i", path, "-frames:v", "1"]
        if hdr { args += ["-vf", tone] }
        args += ["-f", "image2", "-c:v", "png", url.path]
        let time = playhead
        busyText = T("Снимок кадра…"); busyProgress = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = t.ffmpeg
            p.arguments = args
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            var ok = false
            if (try? p.run()) != nil { p.waitUntilExit(); ok = p.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path) }
            // та же пометка цвета, что у снимка монтажа (картинка читается в память целиком и перезаписывается)
            if ok, let data = try? Data(contentsOf: url), let src = CGImageSourceCreateWithData(data as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) { ok = Self.writeVideoPNG(cg, to: url) }
            DispatchQueue.main.async {
                self.busyText = nil
                guard ok else { self.message = T("Снимок не получился"); return }
                if toTimeline { self.placeSnapshot(url, at: time) }
                else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    /// Кадр сборки движка на время at в полном размере — как его получает монитор
    static func engineStill(_ b: MEngine.Build, at: Double) -> CGImage? {
        guard let r = try? AVAssetReader(asset: b.comp) else { return nil }
        let tracks = b.comp.tracks(withMediaType: .video)
        guard !tracks.isEmpty else { return nil }
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = b.video
        out.alwaysCopiesSampleData = false
        guard r.canAdd(out) else { return nil }
        r.add(out)
        let fd = b.video.frameDuration
        r.timeRange = CMTimeRange(start: CMTime(seconds: max(0, at), preferredTimescale: 600), duration: CMTimeMultiply(fd, multiplier: 2))
        guard r.startReading() else { return nil }
        defer { r.cancelReading() }
        while let sb = out.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            // числа кадра берутся как есть, без пересчёта цвета, и помечаются цветом видео
            let ci = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
            let raw = CIContext(options: [.workingColorSpace: NSNull()]).createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return raw.map { $0.copy(colorSpace: Self.videoSpace) ?? $0 }
        }
        return nil
    }

    private func placeSnapshot(_ url: URL, at time: Double) {
        var med = MMedia(path: url.path, name: url.lastPathComponent)
        med.bookmark = try? url.bookmarkData()
        med.isImage = true; med.hasVideo = true
        project.media.append(med)
        probeMissing()
        // на верхнюю свободную видеодорожку: снимок обычно кладут поверх монтажа
        let tr = MTracks.videoTracks.reversed().first(where: { tr in
            !project.clips.contains(where: { $0.track == tr && $0.start < time + 5 - 0.01 && $0.end > time + 0.01 })
        })
        add(med, track: tr, at: nil)
        if let i = project.clips.lastIndex(where: { $0.path == url.path }) { project.clips[i].start = time }
    }

    private static func snapshotStamp(_ t: Double) -> String {
        let s = Int(t), ms = Int((t - Double(s)) * 1000)
        return String(format: "%02d-%02d-%02d.%03d", s / 3600, s / 60 % 60, s % 60, ms)
    }
}
