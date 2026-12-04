import Foundation
import AppKit

/// Автоцвет и автобаланс белого: по кадру клипа (без его цвета) на маркере или в середине подбираются
/// контраст, яркость, цветность, теплота и тон. Баланс белого считается по почти нейтральным пикселям кадра
enum MAutoColor {
    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }

    /// Теплота и тон, при которых нейтральные места кадра становятся серыми. nil — кадр пустой
    static func balance(_ image: NSImage) -> (warmth: Double, tint: Double)? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let cg = rep.cgImage else { return nil }
        let w = min(cg.width, 320), h = max(1, cg.height * w / max(1, cg.width))
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var nr = 0.0, ng = 0.0, nb = 0.0, nn = 0.0          // почти нейтральные пиксели
        var ar = 0.0, ag = 0.0, ab = 0.0, an = 0.0          // все пиксели, кроме совсем тёмных и пересвеченных
        for i in stride(from: 0, to: buf.count, by: 4) {
            let r = Double(buf[i]) / 255, g = Double(buf[i + 1]) / 255, b = Double(buf[i + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if y < 0.08 || y > 0.95 { continue }
            ar += r; ag += g; ab += b; an += 1
            if (mx - mn) / max(mx, 0.01) < 0.45 { nr += r; ng += g; nb += b; nn += 1 }
        }
        guard an > 100 else { return nil }
        var r = ar / an, g = ag / an, b = ab / an
        if nn > an * 0.04 { r = nr / nn; g = ng / nn; b = nb / nn }      // нейтральных мест достаточно — по ним, иначе по всему кадру
        let damp = 0.8                                                    // не доводим до конца: сцена может быть тёплой по замыслу
        return (clamp((b - r) / 0.3 * damp, -1, 1), clamp((g - (r + b) / 2) / 0.225 * damp, -1, 1))
    }

    /// Контраст, яркость и цветность: кадр приводится к средней яркости и ровному размаху
    static func tone(_ st: MColorStats) -> (contrast: Double, brightness: Double, saturation: Double) {
        let c = clamp(0.22 / st.lumaStd, 0.85, 1.5)
        return (c, clamp(0.46 - ((st.luma - 0.5) * c + 0.5), -0.4, 0.4), clamp(0.2 / st.chroma, 0.85, 1.5))
    }
}

extension MontageModel {
    /// Кнопки «Автоцвет» (весь подбор) и «Баланс белого» (только теплота и тон) для выбранных клипов
    func autoColor(whiteBalanceOnly wb: Bool) {
        guard busyText == nil, let tools = ToolsManager.shared.tools else { return }
        let targets = selectedClips.filter { $0.kind == .video || $0.kind == .image }
        guard !targets.isEmpty else { message = T("Выберите клипы, которые нужно подогнать"); return }
        if targets.contains(where: { isLocked($0) }) { warnLocked(); return }
        let head = playhead
        busyText = wb ? T("Подбираю баланс белого…") : T("Подбираю цвет…"); busyProgress = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var res: [(id: UUID, warm: Double, tint: Double, tone: (contrast: Double, brightness: Double, saturation: Double)?)] = []
            for c in targets {
                guard let raw = Self.rawFrame(c, at: head, ffmpeg: tools.ffmpeg), let bal = MAutoColor.balance(raw) else { continue }
                var tone: (contrast: Double, brightness: Double, saturation: Double)?
                if !wb, let st = MColorStats(raw) { tone = MAutoColor.tone(st) }
                res.append((c.id, bal.warmth, bal.tint, tone))
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busyText = nil
                guard !res.isEmpty else { self.message = T("Не удалось подобрать цвет"); return }
                self.checkpoint()
                for r in res {
                    self.editClip(r.id) { c in
                        var k = c.color ?? MColorAdj()
                        k.warmth = r.warm; k.tint = r.tint
                        if let t = r.tone { k.contrast = t.contrast; k.brightness = t.brightness; k.saturation = t.saturation }
                        c.color = k.isActive ? k : nil
                    }
                }
            }
        }
    }
}
