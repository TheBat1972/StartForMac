import Foundation
import AppKit
import SwiftUI
import Vision

/// Скрытие области: размытие или мозаика на куске кадра (лицо, номер, экран). Рамка может двигаться по ключам
/// и может сама следить за предметом (Vision). Это корректирующий слой с рамкой: x, y — центр, w, h — размер, в долях кадра.
struct MHide: Codable, Equatable {
    var mode: Int = 0            // 0 — размытие, 1 — мозаика
    var ellipse: Bool = false    // овал вместо прямоугольника
    var power: Double = 0.5      // сила 0…1; у мозаики до 2 (крупнее вдвое)
    var feather: Double = 0.2    // мягкость края 0…1

    /// Размер квадрата мозаики для кадра шириной 1920: до силы 1 как было (8…64), дальше растёт до 128 при силе 2
    static func mosaicBlock(_ power: Double) -> Double {
        let k = max(0, min(2, power))
        return k <= 1 ? 8 + k * 56 : 64 + (k - 1) * 64
    }
}

extension MontageRender {
    /// Строки схемы ffmpeg: копия кадра размывается или дробится на квадраты, ложится обратно только внутри движущейся рамки
    static func hideGraph(_ c: MClip, _ h: MHide, step: Int, cur: String, next: String, a: Double, W: Int, H: Int, fps: Int, D: Double,
                          s: Double, e: Double, n: (Double) -> String) -> [String] {
        let ks = (c.keys ?? []).isEmpty ? [MKey(t: 0, x: 0.5, y: 0.5, w: 0.25, h: 0.25)] : (c.keys ?? [])
        let loc = "(T-\(n(c.start - a)))"
        // выражение — дерево: вычисляется за log N шагов, сколько бы ключей ни было (вложенные if на сотни ключей вешают geq)
        func lerp(_ val: (MKey) -> Double) -> String {
            let k = ks.sorted { $0.t < $1.t }
            if k.count == 1 { return "(\(n(val(k[0]))))" }
            func seg(_ i: Int) -> String {
                let a = k[i], b = k[i + 1]
                return "(\(n(val(a)))+(\(n(val(b) - val(a))))*clip((\(loc)-\(n(a.t)))/\(n(max(0.001, b.t - a.t))),0,1))"
            }
            func tree(_ lo: Int, _ hi: Int) -> String {
                if lo == hi { return seg(lo) }
                let mid = (lo + hi) / 2
                return "if(lt(\(loc),\(n(k[mid + 1].t))),\(tree(lo, mid)),\(tree(mid + 1, hi)))"
            }
            return tree(0, k.count - 2)
        }
        let cx = lerp { $0.x }, cy = lerp { $0.y }
        let hw = lerp { max(0.02, $0.w) / 2 }, hh = lerp { max(0.02, $0.h) / 2 }
        let mw = max(32, even(W / 4)), mh = max(32, even(H / 4))
        let dx = "(((X+0.5)/\(mw)-\(cx))/\(hw))", dy = "(((Y+0.5)/\(mh)-\(cy))/\(hh))"
        let d = h.ellipse ? "hypot(\(dx),\(dy))" : "max(abs(\(dx)),abs(\(dy)))"
        let soft = n(0.01 + max(0, min(1, h.feather)) * 0.5)
        let k = "\(step)"
        let k1 = max(0, min(1, h.power))
        var proc: String
        if h.mode == 1 {
            let b = max(4, Int((MHide.mosaicBlock(h.power) * Double(W) / 1920).rounded()))
            proc = "scale=\(max(2, W / b)):\(max(2, H / b)):flags=bilinear,scale=\(W):\(H):flags=neighbor"
        } else {
            proc = "gblur=sigma=\(n((8 + k1 * 80) * Double(W) / 1920))"
        }
        return [
            "[\(cur)]split[ha\(k)][hb\(k)]",
            "[hb\(k)]\(proc)[hp\(k)]",
            "color=c=black:s=\(mw)x\(mh):r=\(fps):d=\(n(D)),format=gray,geq=lum='255*clip((1-\(d))/\(soft),0,1)',scale=\(W):\(H):flags=bilinear,format=gray[hm\(k)]",
            "[hp\(k)][hm\(k)]alphamerge[hq\(k)]",
            "[ha\(k)][hq\(k)]overlay=eof_action=pass:enable='between(t,\(n(s)),\(n(e)))'[\(next)]"
        ]
    }
}

extension MontageModel {
    func addHideLayer() {
        addTitle(adjustment: true)
        guard let id = selection, let i = project.clips.firstIndex(where: { $0.id == id }), project.clips[i].adj == true else { return }
        project.clips[i].name = T("Скрытие области")
        project.clips[i].text = T("Скрытие области")
        project.clips[i].hide = MHide()
        project.clips[i].keys = [MKey(t: 0, x: 0.5, y: 0.5, w: 0.25, h: 0.25)]
    }

    /// Положение рамки в момент local (секунды от начала слоя)
    func hideRect(_ c: MClip, local: Double) -> (x: Double, y: Double, w: Double, h: Double) {
        let ks = (c.keys ?? []).isEmpty ? [MKey(t: 0, x: 0.5, y: 0.5, w: 0.25, h: 0.25)] : (c.keys ?? [])
        return (mkInterp(ks, local, ease: true) { $0.x }, mkInterp(ks, local, ease: true) { $0.y },
                mkInterp(ks, local, ease: true) { $0.w }, mkInterp(ks, local, ease: true) { $0.h })
    }

    /// Перемещение рамки: пока ключ один — рамка просто стоит на новом месте всё время слоя; если ключей несколько (движение),
    /// ставится ключ на указателе (ключ рядом заменяется)
    func setHideKey(_ id: UUID, x: Double, y: Double, w: Double, h: Double) {
        edit(id) { c in
            let t = keyLocal(c)
            var ks = c.keys ?? []
            let nk = MKey(t: t, x: min(1, max(0, x)), y: min(1, max(0, y)), w: min(1, max(0.02, w)), h: min(1, max(0.02, h)))
            if ks.count <= 1 { var k = nk; k.t = ks.first?.t ?? 0; c.keys = [k]; return }
            ks.removeAll { abs($0.t - t) < 0.05 }
            ks.append(nk)
            c.keys = ks.sorted { $0.t < $1.t }
        }
    }

    /// Размер рамки: меняется у всех ключей сразу (на сколько изменили на указателе), путь движения остаётся
    func setHideSize(_ id: UUID, w: Double, h: Double) {
        guard let c0 = clip(id) else { return }
        let cur = hideRect(c0, local: keyLocal(c0))
        let fw = w / max(0.02, cur.w), fh = h / max(0.02, cur.h)
        edit(id) { c in
            var ks = (c.keys ?? []).isEmpty ? [MKey(t: 0, x: 0.5, y: 0.5, w: 0.25, h: 0.25)] : (c.keys ?? [])
            for i in ks.indices {
                ks[i].w = min(1, max(0.02, ks[i].w * fw))
                ks[i].h = min(1, max(0.02, ks[i].h * fh))
            }
            c.keys = ks
        }
    }

    func clearHideKeys(_ id: UUID) {
        guard let c = clip(id) else { return }
        let r = hideRect(c, local: keyLocal(c))
        edit(id) { $0.keys = [MKey(t: 0, x: r.x, y: r.y, w: r.w, h: r.h)] }
    }

    // MARK: слежение

    /// Рамка следит за предметом от указателя до конца слоя: кадры берутся из ролика, лежащего под слоем (он должен занимать весь кадр)
    func trackHide(_ id: UUID) {
        guard let c = clip(id), c.hide != nil, let tools = ToolsManager.shared.tools else { return }
        let t0 = playhead
        guard t0 >= c.start, t0 < c.end - 0.2 else { message = T("Поставьте указатель внутри слоя"); return }
        let under = project.clips.filter { $0.kind == .video && $0.track < c.track && $0.start <= t0 && $0.end > t0 + 0.2 }.max { $0.track < $1.track }
        guard let v = under else { message = T("Под слоем в этом месте нет видео"); return }
        let r0 = hideRect(c, local: t0 - c.start)
        // рамка задана в долях кадра монтажа, а следит Vision по кадрам самого ролика: ролик может стоять в кадре не целиком
        // (вертикальное видео с полями, уменьшенное, обрезанное) — переводим через место ролика в кадре и обрезку
        let PW = Double(project.width), PH = Double(project.height)
        let fr = frameRect(v) ?? CGRect(x: 0, y: 0, width: PW, height: PH)
        let fx0 = Double(fr.minX) / PW, fy0 = Double(fr.minY) / PH, fw = max(0.001, Double(fr.width) / PW), fh = max(0.001, Double(fr.height) / PH)
        let cr = (v.crop?.isActive == true) ? v.crop! : MCrop()
        let cw = max(0.01, 1 - cr.l - cr.r), ch = max(0.01, 1 - cr.t - cr.b)
        /// доли кадра монтажа → доли кадра ролика (сверху вниз)
        let toSrc: ((x: Double, y: Double, w: Double, h: Double)) -> (x: Double, y: Double, w: Double, h: Double) = { r in
            (cr.l + (r.x - fx0) / fw * cw, cr.t + (r.y - fy0) / fh * ch, r.w / fw * cw, r.h / fh * ch)
        }
        /// доли кадра ролика → доли кадра монтажа
        let toProj: ((x: Double, y: Double, w: Double, h: Double)) -> (x: Double, y: Double, w: Double, h: Double) = { r in
            (fx0 + (r.x - cr.l) / cw * fw, fy0 + (r.y - cr.t) / ch * fh, r.w / cw * fw, r.h / ch * fh)
        }
        let span = min(c.end, v.end) - t0
        let srcStart = v.inPoint + (t0 - v.start) * v.speed
        let path = v.path, speed = v.speed, ffmpeg = tools.ffmpeg
        let step = 0.1
        let layerStart = c.start
        // в фоне: ход и отмена слева внизу, монтаж не останавливается
        guard !bgBusy(clip: id) else { message = T("Для этого слоя уже идёт работа — ход слева внизу"); return }
        let task = startBg(T("Слежу за предметом…"), clip: id)
        task.progress = 0
        Task.detached { [model = self] in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("montage-track-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let p = Process()
            p.executableURL = ffmpeg
            // кадры идут с шагом step секунд стола: в файле это step × speed
            p.arguments = ["-v", "error", "-ss", String(format: "%.3f", srcStart), "-t", String(format: "%.3f", span * speed), "-i", path,
                           "-vf", String(format: "fps=%.4f,scale=640:-2", 1 / (step * speed)), "-q:v", "3", dir.appendingPathComponent("%05d.jpg").path]
            p.standardInput = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".jpg") }.sorted()
            var keys: [MKey] = []
            if files.count >= 2 {
                let handler = VNSequenceRequestHandler()
                // рамка Vision: начало снизу слева
                let s0 = toSrc(r0)
                var obs = VNDetectedObjectObservation(boundingBox: CGRect(x: s0.x - s0.w / 2, y: 1 - s0.y - s0.h / 2, width: s0.w, height: s0.h))
                keys.append(MKey(t: t0 - layerStart, x: r0.x, y: r0.y, w: r0.w, h: r0.h))
                var found: [(Int, MFxTracker.R)] = []
                for (i, f) in files.enumerated() where i > 0 {
                    if task.cancelled { break }
                    guard let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(f) as CFURL, nil),
                          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { break }
                    let req = VNTrackObjectRequest(detectedObjectObservation: obs)
                    req.trackingLevel = .accurate
                    do { try handler.perform([req], on: img) } catch { break }
                    guard let res = req.results?.first as? VNDetectedObjectObservation, res.confidence > 0.25 else { break }
                    obs = res
                    let b = res.boundingBox
                    found.append((i, (Double(b.midX), Double(1 - b.midY), Double(b.width), Double(b.height))))
                    if i % 5 == 0 {
                        let pr = Double(i) / Double(files.count)
                        await MainActor.run { task.progress = pr; task.detail = String(format: T("кадр %d из %d"), i, files.count) }
                    }
                }
                // рамка только движется (и растёт вместе с предметом): заданные пропорции не меняются
                for (i, q) in MFxTracker.keepShape(found, start: (s0.x, s0.y, s0.w, s0.h)) {
                    let o = toProj((q.x, q.y, q.w, q.h))
                    keys.append(MKey(t: t0 - layerStart + Double(i) * step, x: o.x, y: o.y, w: o.w, h: o.h))
                }
            }
            // лишние ключи (рамка и так идёт по прямой между соседями) убираем: проще проект, быстрее просмотр
            func thin(_ k: [MKey]) -> [MKey] {
                guard k.count > 2 else { return k }
                func dev(_ a: MKey, _ b: MKey, _ m: MKey) -> Double {
                    let u = (m.t - a.t) / max(0.0001, b.t - a.t)
                    return max(abs(a.x + (b.x - a.x) * u - m.x), abs(a.y + (b.y - a.y) * u - m.y),
                               abs(a.w + (b.w - a.w) * u - m.w), abs(a.h + (b.h - a.h) * u - m.h))
                }
                var out = [k[0]]
                var anchor = 0
                for i in 1..<(k.count - 1) {
                    let ok = (anchor + 1...i).allSatisfy { dev(k[anchor], k[i + 1], k[$0]) < 0.004 }
                    if !ok { out.append(k[i]); anchor = i }
                }
                out.append(k[k.count - 1])
                return out
            }
            let result = thin(keys)
            await MainActor.run {
                model.finishBg(task)
                if task.cancelled { return }
                // слой могли удалить или сдвинуть, пока шло слежение
                guard let cur = model.clip(id), abs(cur.start - layerStart) < 0.001 else {
                    model.message = T("Слой изменился, пока шло слежение — результат не применён"); return
                }
                guard result.count >= 2 else { model.message = T("Не удалось проследить за предметом: поставьте рамку точно на предмет и попробуйте ещё раз"); return }
                model.edit(id) { c in
                    let from = t0 - c.start
                    var ks = (c.keys ?? []).filter { $0.t < from - 0.001 }
                    ks.append(contentsOf: result)
                    c.keys = ks
                }
                model.message = String(format: T("Рамка следит за предметом: ключей %d"), result.count)
            }
        }
    }
}

/// Рамка скрытия области в окне просмотра: тянется мышкой (ключ ставится на указателе); угловой квадратик меняет размер
struct MHideEditor: View {
    @ObservedObject var m: MontageModel
    let id: UUID
    @State private var live: (x: Double, y: Double, w: Double, h: Double)?
    private let space = "mhide"

    var body: some View {
        GeometryReader { g in
            let W = CGFloat(m.project.width), H = CGFloat(m.project.height)
            let s = min(g.size.width / W, g.size.height / H)
            let fw = W * s, fh = H * s
            let ox = (g.size.width - fw) / 2, oy = (g.size.height - fh) / 2
            if let c = m.clip(id), let h = c.hide {
                let base = m.hideRect(c, local: m.keyLocal(c))
                let r = live ?? base
                let rw = CGFloat(r.w) * fw, rh = CGFloat(r.h) * fh
                let rx = ox + CGFloat(r.x) * fw - rw / 2, ry = oy + CGFloat(r.y) * fh - rh / 2
                ZStack(alignment: .topLeading) {
                    Group {
                        if h.ellipse { Ellipse().stroke(Color.yellow, lineWidth: 2) } else { Rectangle().stroke(Color.yellow, lineWidth: 2) }
                    }
                    .background(Color.white.opacity(0.001))
                    .frame(width: rw, height: rh)
                    .offset(x: rx, y: ry)
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                        .onChanged { v in live = (base.x + Double(v.translation.width / fw), base.y + Double(v.translation.height / fh), base.w, base.h) }
                        .onEnded { _ in if let l = live { m.setHideKey(id, x: l.x, y: l.y, w: l.w, h: l.h) }; live = nil })
                    Rectangle().fill(Color.white).overlay(Rectangle().stroke(Color.black, lineWidth: 1))
                        .frame(width: 11, height: 11)
                        .offset(x: rx + rw - 5.5, y: ry + rh - 5.5)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                            .onChanged { v in live = (base.x, base.y, max(0.03, base.w + 2 * Double(v.translation.width / fw)), max(0.03, base.h + 2 * Double(v.translation.height / fh))) }
                            .onEnded { _ in if let l = live { m.setHideSize(id, w: l.w, h: l.h) }; live = nil })
                }
                .coordinateSpace(name: space)
            }
        }
        .help(T("Тяните рамку на то, что надо скрыть; квадратик в углу меняет размер (сразу на всё время слоя). Если рамка уже движется (несколько ключей), перенос на новом месте указателя ставит ключ, и рамка плавно идёт между ними."))
    }
}
