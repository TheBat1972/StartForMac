import Foundation
import AppKit

/// Подгонка субтитров под кадр: размер и жирность подбираются так, чтобы реплика помещалась в ширину видео,
/// а длинная собирается в две строки (особенно важно для вертикального 9:16)
extension MontageModel {
    /// Текст, размер (доля высоты кадра) и жирность для реплики клипа c
    func subtitleFit(_ c0: MClip) -> (text: String, size: Double, bold: Bool) {
        let W = Double(project.width), H = Double(project.height)
        let maxW = W * 0.88
        // привычный размер для горизонтального кадра считается от меньшей стороны, чтобы в вертикальном буквы не были огромными
        let base = 0.055 * min(W, H) / H
        let flat = c0.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let words = flat.split(separator: " ").map(String.init)
        // шрифт создаётся один раз на каждую жирность (тот же файл, которым рисует ffmpeg), ширина пересчитывается по размеру
        var fonts: [Bool: NSFont] = [:]
        func font(_ bold: Bool) -> NSFont {
            if let f = fonts[bold] { return f }
            var f: NSFont? = nil
            if let path = MFonts.file(family: c0.fontName, bold: bold, italic: c0.italic == true) ?? MontageRender.fontPath(),
               let ds = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor], let d = ds.first {
                f = CTFontCreateWithFontDescriptor(d, 100, nil) as NSFont
            }
            if f == nil {
                var tr: NSFontTraitMask = []
                if bold { tr.insert(.boldFontMask) }
                if c0.italic == true { tr.insert(.italicFontMask) }
                f = NSFontManager.shared.font(withFamily: (c0.fontName?.isEmpty == false) ? c0.fontName! : "Arial", traits: tr, weight: 5, size: 100)
            }
            let r = f ?? NSFont.systemFont(ofSize: 100)
            fonts[bold] = r
            return r
        }
        func width(_ t: String, _ s: Double, _ bold: Bool) -> Double {
            let px = max(8, (H * s).rounded(.down))
            let w = t.components(separatedBy: "\n").map { ($0 as NSString).size(withAttributes: [.font: font(bold)]).width }.max() ?? 0
            return Double(w) * px / 100
        }
        func twoLines(_ s: Double, _ bold: Bool) -> (String, Double)? {
            guard words.count >= 2 else { return nil }
            var best: String? = nil, bw = Double.infinity
            for i in 1..<words.count {
                let t = words[..<i].joined(separator: " ") + "\n" + words[i...].joined(separator: " ")
                let w = width(t, s, bold)
                if w < bw { bw = w; best = t }
            }
            return best.map { ($0, bw) }
        }
        for bold in [true, false] {
            for f in [1.0, 0.94, 0.88, 0.82, 0.76, 0.7, 0.65] {
                let s = base * f
                if f >= 0.82, width(flat, s, bold) <= maxW { return (flat, s, bold) }
                if let (t, w) = twoLines(s, bold), w <= maxW { return (t, s, bold) }
            }
        }
        // всё равно не помещается: переносим по ширине на самом мелком размере
        let s = base * 0.65
        var lines: [String] = [], cur = ""
        for w in words {
            let t = cur.isEmpty ? w : cur + " " + w
            if width(t, s, false) > maxW, !cur.isEmpty { lines.append(cur); cur = w } else { cur = t }
        }
        if !cur.isEmpty { lines.append(cur) }
        return (lines.joined(separator: "\n"), s, false)
    }

    /// Подогнать все субтитры стола под текущий кадр
    func fitSubtitlesToFrame() {
        let ids = subtitleClips.map { $0.id }
        guard !ids.isEmpty else { message = T("На столе нет субтитров"); return }
        checkpoint()
        for id in ids {
            guard let i = project.clips.firstIndex(where: { $0.id == id }) else { continue }
            let r = subtitleFit(project.clips[i])
            project.clips[i].text = r.text
            project.clips[i].textSize = r.size
            project.clips[i].bold = r.bold
            project.clips[i].textAlign = 1
        }
        message = String(format: T("Субтитры подогнаны под кадр: %d"), ids.count)
    }
}
