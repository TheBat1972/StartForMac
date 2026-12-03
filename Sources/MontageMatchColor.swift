import Foundation
import AppKit

/// Подбор цвета по эталонному кадру: кадр под маркером (как он виден в просмотре) — образец,
/// выбранные клипы подгоняются под него яркостью, контрастом, цветностью, теплотой и тоном
struct MColorStats {
    var luma = 0.0, lumaStd = 0.0, r = 0.0, g = 0.0, b = 0.0, chroma = 0.0

    init?(_ image: NSImage) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let cg = rep.cgImage else { return nil }
        let w = min(cg.width, 480), h = max(1, cg.height * w / max(1, cg.width))
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var n = 0.0, sy = 0.0, syy = 0.0, sr = 0.0, sg = 0.0, sb = 0.0, sc = 0.0
        for i in stride(from: 0, to: buf.count, by: 4) {
            let r = Double(buf[i]) / 255, g = Double(buf[i + 1]) / 255, b = Double(buf[i + 2]) / 255
            if max(r, g, b) < 0.012 { continue }                     // чёрные поля не считаем
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            n += 1; sy += y; syy += y * y; sr += r; sg += g; sb += b
            sc += max(r, g, b) - min(r, g, b)
        }
        guard n > 100 else { return nil }
        luma = sy / n
        lumaStd = max(0.01, sqrt(max(0, syy / n - luma * luma)))
        r = sr / n; g = sg / n; b = sb / n
        chroma = max(0.005, sc / n)
    }

    /// Настройки цвета, которые подгоняют кадр со статистикой self под кадр ref
    func match(to ref: MColorStats) -> MColorAdj {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }
        var k = MColorAdj()
        let c = clamp(ref.lumaStd / lumaStd, 0.5, 2)
        k.contrast = c
        k.brightness = clamp(ref.luma - ((luma - 0.5) * c + 0.5), -0.5, 0.5)
        k.saturation = clamp(ref.chroma / chroma, 0.3, 2.5)
        k.warmth = clamp(((ref.r - ref.b) - (r - b)) / 0.3, -1, 1)
        let gRef = ref.g - (ref.r + ref.b) / 2, gSelf = g - (self.r + self.b) / 2
        k.tint = clamp(-(gRef - gSelf) / 0.225, -1, 1)
        return k
    }
}

extension MontageModel {
    var canMatchColor: Bool { selectedClips.contains { $0.kind == .video || $0.kind == .image } }

    /// Кадр клипа без цвета: в момент маркера, если он внутри клипа, иначе из середины
    static func rawFrame(_ c: MClip, at t: Double, ffmpeg: URL, width: Int = 480) -> NSImage? {
        let u = (t > c.start && t < c.end) ? t - c.start : c.duration / 2
        let src = c.freeze == true ? (c.freezeAt ?? c.inPoint) : c.srcTime(at: u)
        let p = Process()
        p.executableURL = ffmpeg
        var args = ["-hide_banner", "-loglevel", "error"]
        if c.kind == .video { args += ["-ss", String(format: "%.3f", max(0, src))] }
        args += ["-i", c.path, "-an", "-frames:v", "1", "-vf", "scale=\(width):-2", "-f", "image2pipe", "-vcodec", "png", "pipe:1"]
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? NSImage(data: data) : nil
    }

    /// Кнопка «Подобрать по образцу»: запоминаем выбранные клипы и ждём щелчка по клипу-образцу
    func startMatchColorPick() {
        let ids = selectedClips.filter { $0.kind == .video || $0.kind == .image }.map { $0.id }
        guard !ids.isEmpty else { message = T("Выберите клипы, которые нужно подогнать"); return }
        if ids.contains(where: { clip($0).map { isLocked($0) } ?? false }) { warnLocked(); return }
        matchTargets = ids
        matchPicking = true
    }

    func cancelMatchColorPick() { matchPicking = false; matchTargets = [] }

    /// Щелчок по клипу-образцу: его кадр (на маркере, если маркер внутри клипа, иначе из середины) с его цветом — образец
    func finishMatchColor(reference ref: MClip) {
        guard busyText == nil, let tools = ToolsManager.shared.tools else { return }
        let targets = matchTargets.compactMap { clip($0) }.filter { $0.id != ref.id }
        matchPicking = false
        matchTargets = []
        guard !targets.isEmpty else { message = T("Образцом должен быть другой клип"); return }
        let time = min(ref.end - 0.02, max(ref.start + 0.02, matchClickTime ?? (ref.start + ref.duration / 2)))     // кадр образца — там, куда щёлкнули
        matchClickTime = nil
        var proj = viewProject
        proj.clips = proj.clips.filter { $0.id == ref.id }
        let dir = Self.projectDir
        let head = playhead
        let tid = targets.map { $0.id }
        selection = tid.first
        extra = Set(tid.dropFirst())
        busyText = T("Подбираю цвет…"); busyProgress = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var result: [(UUID, MColorAdj)] = []
            var refOK = false
            if let plan = try? MontageRender.plan(proj, tools: tools, from: time, to: time + 0.3, mode: .still(width: 480), tempDir: dir) {
                if let img = MontageRender.runStill(tools, plan), let st0 = MColorStats(img) {
                    refOK = true
                    for c in targets {
                        guard let raw = Self.rawFrame(c, at: head, ffmpeg: tools.ffmpeg), let st = MColorStats(raw) else { continue }
                        result.append((c.id, st.match(to: st0)))
                    }
                }
                plan.cleanup()
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busyText = nil
                guard refOK else { self.message = T("В образце нет кадра"); return }
                guard !result.isEmpty else { self.message = T("Не удалось подобрать цвет"); return }
                self.checkpoint()
                for (id, k) in result {
                    self.editClip(id) { c in
                        var n = k
                        n.sharpness = c.color?.sharpness ?? 0
                        n.blur = c.color?.blur ?? 0
                        c.color = n
                    }
                }
                self.message = String(format: T("Цвет подобран: клипов %d"), result.count)
            }
        }
    }
}

