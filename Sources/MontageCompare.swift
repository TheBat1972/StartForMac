// MontageCompare.swift — «Сравнить кадр с выводом»: кадр под маркером, собранный новым движком просмотра, рядом с тем же кадром,
// собранным ffmpeg по правилам вывода, и их разность (усиленная в 4 раза, чтобы были видны мелкие расхождения).
import Foundation
import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import Combine

extension MontageModel {
    func compareFrame() {
        guard let t = ToolsManager.shared.tools else { message = T("Не найден ffmpeg"); return }
        guard busyText == nil else { return }
        let proj = viewProjectFull                      // со всеми титрами: движок рисует их сам, как ffmpeg
        // ровно на кадр проекта: иначе ffmpeg и движок берут соседние кадры исходника, и на движении разница огромная
        let fps = Double(max(1, proj.fps))
        let time = (frameTime * fps).rounded() / fps
        guard let b = MEngine.build(proj) else { message = T("На дорожках пока ничего нет"); return }
        let w = min(1280, proj.width), dir = Self.projectDir
        let note = engineReason.map { Tf("Внимание: просмотр сейчас идёт старым путём (%@). Кадр движка ниже — без этой части.", $0) }
        busyText = T("Сравниваю кадр с выводом…"); busyProgress = nil
        let info = compareInfo(proj, time: time)
        // сначала кадр самого окна просмотра (плеер на экране), потом кадры движка и ffmpeg в фоне
        if engineActive, let grab = engineGrab {
            grab(time) { mon in self.compareRest(proj, tools: t, b: b, time: time, w: w, dir: dir, note: note, monitor: mon, info: info) }
        } else {
            compareRest(proj, tools: t, b: b, time: time, w: w, dir: dir, note: note, monitor: nil, info: info)
        }
    }

    /// Подробности для разбора расхождений: размер кадра, время и клипы под маркером со всеми настройками
    private func compareInfo(_ proj: MProject, time: Double) -> String {
        var s = "frame \(proj.width)x\(proj.height) @\(proj.fps) · time \(String(format: "%.3f", time)) · playhead \(String(format: "%.3f", playhead))"
        s += scrubTime.map { String(format: " · scrub %.3f", $0) } ?? ""
        s += " · engine " + (engineReason ?? "on") + "\n"
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        for c in proj.clips.filter({ $0.start <= time + 0.001 && $0.end > time && $0.kind != .audio }).sorted(by: { $0.track < $1.track }) {
            if let m = proj.media.first(where: { $0.path == c.path }), let d = try? enc.encode(m), let js = String(data: d, encoding: .utf8) { s += "media: " + js + "\n" }
            if let d = try? enc.encode(c), let js = String(data: d, encoding: .utf8) { s += "clip: " + js + "\n" }
        }
        return s
    }

    private func compareRest(_ proj: MProject, tools t: FFTools, b: MEngine.Build, time: Double, w: Int, dir: URL, note: String?, monitor: CGImage?, info: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var ff: CGImage?
            if let plan = try? MontageRender.plan(proj, tools: t, from: time, to: time + 0.3, mode: .still(width: w), tempDir: dir) {
                ff = MontageRender.runStill(t, plan)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                plan.cleanup()
            }
            let gen = AVAssetImageGenerator(asset: b.comp)
            gen.videoComposition = b.video
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            let eng = try? gen.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)
            let res = MCompareResult.make(engine: eng, ffmpeg: ff, monitor: monitor, time: time, note: note, info: info)
            DispatchQueue.main.async {
                self.busyText = nil
                guard let r = res else { self.message = T("Не удалось собрать кадр для сравнения"); return }
                MCompareController.shared.show(r)
            }
        }
    }
}

struct MCompareResult {
    let engine: NSImage
    let ffmpeg: NSImage
    let diff: NSImage
    let monitor: NSImage?     // то, что на самом деле показывает окно просмотра
    let info: String
    let mean: Double          // средняя разница цвета (по сильно уменьшенным кадрам — мелкие сдвиги не влияют), %
    let detail: Double        // средняя разница деталей (кадры чуть смягчены), %
    let time: Double
    let note: String?

    static func make(engine: CGImage?, ffmpeg: CGImage?, monitor: CGImage?, time: Double, note: String?, info: String) -> MCompareResult? {
        guard let e = monitor ?? engine, let f = ffmpeg else { return nil }
        let ctx = CIContext()
        let fi = CIImage(cgImage: f)
        var ei = CIImage(cgImage: e)
        ei = ei.transformed(by: CGAffineTransform(scaleX: fi.extent.width / max(1, ei.extent.width), y: fi.extent.height / max(1, ei.extent.height)))
        let full = fi.extent
        let d = ei.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: fi]).cropped(to: full)
        let amp = d.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 4, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 4, z: 0, w: 0),
                                                                 "inputBVector": CIVector(x: 0, y: 0, z: 4, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                                 "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        func avg(_ im: CIImage) -> Double {
            var px = [UInt8](repeating: 0, count: 4)
            let a = im.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: full)])
            ctx.render(a, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3 / 255 * 100
        }
        func soft(_ im: CIImage, _ r: CGFloat) -> CIImage { im.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: r]).cropped(to: full) }
        // цвет: оба кадра сильно размыты — остаётся только цвет и яркость областей
        let rc = max(4, full.width / 40)
        let mean = avg(soft(ei, rc).applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: soft(fi, rc)]).cropped(to: full))
        // детали: лёгкое смягчение снимает сглаживание краёв и сдвиги меньше точки
        let detail = avg(soft(ei, 1.5).applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: soft(fi, 1.5)]).cropped(to: full))
        guard let ecg = ctx.createCGImage(ei.cropped(to: full), from: full), let dcg = ctx.createCGImage(amp.cropped(to: full), from: full) else { return nil }
        let size = NSSize(width: full.width, height: full.height)
        // кадр движка, собранный отдельно (не с экрана) — для проверки, что окно просмотра показывает то же
        var sep: NSImage?
        if monitor != nil, let eg = engine {
            let si = CIImage(cgImage: eg).transformed(by: CGAffineTransform(scaleX: full.width / CGFloat(max(1, eg.width)), y: full.height / CGFloat(max(1, eg.height))))
            if let c = ctx.createCGImage(si.cropped(to: full), from: full) { sep = NSImage(cgImage: c, size: size) }
        }
        return MCompareResult(engine: NSImage(cgImage: ecg, size: size), ffmpeg: NSImage(cgImage: f, size: size), diff: NSImage(cgImage: dcg, size: size),
                              monitor: sep, info: info, mean: mean, detail: detail, time: time, note: note)
    }
}

struct MCompareView: View {
    let r: MCompareResult
    @State private var mode = 3
    @State private var flip = false
    private let timer = Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("", selection: $mode) {
                    Text(T("Просмотр")).tag(0)
                    Text(T("Вывод")).tag(1)
                    Text(T("Разница ×4")).tag(2)
                    Text(T("Попеременно")).tag(3)
                    if r.monitor != nil { Text(T("Движок отдельно")).tag(4) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Text(Tf("Кадр %@ · разница цвета %@ % · деталей %@ %", mtTime(r.time), String(format: "%.1f", r.mean), String(format: "%.1f", r.detail)))
                    .font(.callout).monospacedDigit()
                    .help(T("Цвет — по сильно размытым кадрам: показывает только разницу цвета и яркости. Детали — по почти целым кадрам: на движении растёт и от сдвига на долю кадра"))
            }
            if let n = r.note { Text(n).font(.caption).foregroundColor(.orange) }
            ZStack(alignment: .topLeading) {
                Image(nsImage: current).resizable().aspectRatio(contentMode: .fit)
                if mode == 3 {
                    Text(flip ? T("Вывод") : T("Просмотр")).font(.caption.weight(.semibold)).foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Color.black.opacity(0.65))).padding(8)
                }
            }
            Text(T("«Попеременно» меняет кадры дважды в секунду: так сдвиг, размер и цвет видно лучше всего. В «Разнице» чёрное — совпадает, светлое — расходится. Разница цвета до 2 % и деталей до 4 % глазом не заметна; на движении камеры детали расходятся сильнее."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(T("Скопировать подробности")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(r.info, forType: .string)
                }
                .help(T("Размер кадра, время и все настройки клипов под маркером — чтобы разобрать расхождение"))
                Spacer(); Button(T("Закрыть")) { MCompareController.shared.close() }.keyboardShortcut(.cancelAction) }
        }
        .padding(14)
        .frame(minWidth: 640, minHeight: 460)
        .onReceive(timer) { _ in if mode == 3 { flip.toggle() } }
    }

    private var current: NSImage {
        switch mode {
        case 0: return r.engine
        case 1: return r.ffmpeg
        case 2: return r.diff
        case 4: return r.monitor ?? r.engine
        default: return flip ? r.ffmpeg : r.engine
        }
    }
}

final class MCompareController {
    static let shared = MCompareController()
    private var window: NSWindow?

    func show(_ r: MCompareResult) {
        let v = NSHostingView(rootView: MCompareView(r: r))
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = T("Сравнение кадра с выводом")
            w.center()
            window = w
        }
        window?.contentView = v
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.orderOut(nil) }
}
