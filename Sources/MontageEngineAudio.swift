//
//  MontageEngineAudio.swift
//  «Монтаж»: звук нового движка на лету — эквалайзер, панорама и настоящие уровни
//  через MTAudioProcessingTap на каждой звуковой дорожке сборки (без подготовки файлов)
//

import Foundation
import AVFoundation
import MediaToolbox
import os

/// Кусок звуковой дорожки сборки: один клип
struct MTapSeg {
    var s: Double                 // начало в сборке, с
    var e: Double                 // конец
    var track: Int                // дорожка проекта
    var low = 0.0, mid = 0.0, high = 0.0
    var keys: [MKey] = []
    var aL = false, aM = false, aH = false
    var pan = 0.0
    var aP = false                // панорама по ключам
    var boost: Float = 1          // усиление выше 100 % (с ограничителем): всегда здесь, в том числе для заранее обработанного звука
    var live = true               // низкие, средние, высокие и панорама — всегда на лету (в заранее готовый файл они не входят)
    var fxBands: [(f: Double, q: Double, g: Double)] = []   // параметрический эквалайзер «Эффектов», если звук не готовился заранее

    init(_ c: MClip, at: Double, d: Double, prepped: Bool) {
        s = at; e = at + d; track = c.track
        if !prepped, let fx = c.fx {
            fxBands = fx.bands.filter { abs($0.g) > 0.05 }.prefix(6).map { (min(20000, max(20, $0.f)), min(10, max(0.1, $0.q)), min(18, max(-18, $0.g))) }
        }
        low = c.eqLow ?? 0; mid = c.eqMid ?? 0; high = c.eqHigh ?? 0
        aL = c.animEqL; aM = c.animEqM; aH = c.animEqH; aP = c.animPan
        if aL || aM || aH || aP { keys = (c.keys ?? []).sorted { $0.t < $1.t } }
        pan = min(1, max(-1, c.pan ?? 0))
        boost = Float(pow(10, min(12, max(0, c.gainDB ?? 0)) / 20))
    }

    /// Нужен ли обработчик звука на этом куске
    var needsTap: Bool { needsDSP || boost > 1.001 }

    var needsDSP: Bool {
        live && (aL || aM || aH || aP || abs(low) > 0.05 || abs(mid) > 0.05 || abs(high) > 0.05 || abs(pan) > 0.01 || !fxBands.isEmpty)
    }

    var sig: String {
        guard live else { return "\(s)p\(boost)" }
        var out = "\(s):\(e):\(low):\(mid):\(high):\(pan):\(boost):" + fxBands.map { "\($0.f)/\($0.q)/\($0.g)" }.joined(separator: ";")
        if aP { out += "P" + keys.map { "\($0.t)/\($0.pan ?? -99)" }.joined(separator: ";") }
        if aL || aM || aH { out += keys.map { "\($0.t)/\($0.eqL ?? -99)/\($0.eqM ?? -99)/\($0.eqH ?? -99)" }.joined(separator: ";") }
        return out
    }

    /// Панорама в момент x (секунды от начала клипа)
    func panAt(_ x: Double) -> Double {
        guard aP, !keys.isEmpty else { return pan }
        return min(1, max(-1, mkInterp(keys, x, ease: true) { $0.pan ?? pan }))
    }

    /// Усиления трёх полос в момент x (секунды от начала клипа)
    func gains(_ x: Double) -> (Double, Double, Double) {
        guard live else { return (0, 0, 0) }
        let l = aL && !keys.isEmpty ? mkInterp(keys, x, ease: true) { $0.eqL ?? low } : low
        let m = aM && !keys.isEmpty ? mkInterp(keys, x, ease: true) { $0.eqM ?? mid } : mid
        let h = aH && !keys.isEmpty ? mkInterp(keys, x, ease: true) { $0.eqH ?? high } : high
        return (l, m, h)
    }
}

/// Состояние одной дорожки внутри звукового потока
final class MTapCtx {
    let slot: Int
    let segs: [MTapSeg]
    let meter: Bool
    var sr = 48000.0
    var ok = false                 // формат — 32-битные числа с плавающей точкой
    var cur = -1
    var g = (Double.nan, Double.nan, Double.nan)
    // коэффициенты полос: b0 b1 b2 a1 a2 (делённые на a0)
    // полосы: 0–2 — низкие, средние, высокие; 3–8 — параметрический эквалайзер «Эффектов»
    static let nb = 9
    var co = [Double](repeating: 0, count: 9 * 5)
    var on = [Bool](repeating: false, count: 9)
    var fxFor = -1                 // для какого куска посчитаны полосы «Эффектов»
    // память фильтров: полоса × канал (до 8 каналов) × 2
    var z = [Double](repeating: 0, count: 9 * 8 * 2)

    init(slot: Int, segs: [MTapSeg], meter: Bool) { self.slot = slot; self.segs = segs; self.meter = meter }

    func seg(at t: Double) -> Int {
        if cur >= 0 && cur < segs.count && t >= segs[cur].s - 0.001 && t < segs[cur].e { return cur }
        return segs.firstIndex { t >= $0.s - 0.001 && t < $0.e } ?? -1
    }

    private func setBand(_ b: Int, _ gain: Double) {
        setBand(b, gain, f0: [120.0, 1200.0, 6000.0][b], q: b == 1 ? 0.7 : 0.707, kind: b)
    }

    /// kind: 0 — полка низких, 2 — полка высоких, иначе колокол
    private func setBand(_ b: Int, _ gain: Double, f0: Double, q: Double, kind: Int) {
        on[b] = abs(gain) > 0.05
        guard on[b] else { return }
        let A = pow(10, gain / 40), w = 2 * Double.pi * min(f0, sr * 0.45) / sr
        let cw = cos(w), al = sin(w) / (2 * q), sa = 2 * A.squareRoot() * al
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch kind {
        case 0:   // низкие: полка, как bass у ffmpeg
            b0 = A * ((A + 1) - (A - 1) * cw + sa); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sa)
            a0 = (A + 1) + (A - 1) * cw + sa; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sa
        case 2:   // высокие: полка, как treble
            b0 = A * ((A + 1) + (A - 1) * cw + sa); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sa)
            a0 = (A + 1) - (A - 1) * cw + sa; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sa
        default:  // средние: колокол, как equalizer
            b0 = 1 + al * A; b1 = -2 * cw; b2 = 1 - al * A
            a0 = 1 + al / A; a1 = -2 * cw; a2 = 1 - al / A
        }
        let o = b * 5
        co[o] = b0 / a0; co[o + 1] = b1 / a0; co[o + 2] = b2 / a0; co[o + 3] = a1 / a0; co[o + 4] = a2 / a0
    }

    var lim: Float = 1             // текущее ослабление ограничителя
    private var chans: [(UnsafeMutablePointer<Float>, Int)] = []

    func process(_ abl: UnsafeMutablePointer<AudioBufferList>, frames: Int, at t: Double) {
        let bufs = UnsafeMutableAudioBufferListPointer(abl)
        let i = seg(at: t)
        if i != cur { cur = i; for k in 0..<z.count { z[k] = 0 }; g = (.nan, .nan, .nan); lim = 1; fxFor = -1 }
        guard ok, frames > 0 else { return }
        let s = i >= 0 ? segs[i] : nil
        let dsp = s?.needsDSP == true
        if dsp, let s = s {
            let ng = s.gains(t - s.s)
            if !(abs(ng.0 - g.0) < 0.01 && abs(ng.1 - g.1) < 0.01 && abs(ng.2 - g.2) < 0.01) {
                g = ng; setBand(0, ng.0); setBand(1, ng.1); setBand(2, ng.2)
            }
            if fxFor != i {
                fxFor = i
                for k in 0..<6 {
                    if k < s.fxBands.count { let b = s.fxBands[k]; setBand(3 + k, b.g, f0: b.f, q: b.q, kind: 1) } else { on[3 + k] = false }
                }
            }
        }
        // каналы: и раздельные буферы, и чередование в одном
        chans.removeAll(keepingCapacity: true)
        var n = frames
        for b in bufs {
            guard let raw = b.mData else { continue }
            let nch = max(1, Int(b.mNumberChannels))
            let p = raw.assumingMemoryBound(to: Float.self)
            n = min(n, Int(b.mDataByteSize) / (4 * nch))
            for c in 0..<nch { chans.append((p + c, nch)) }
        }
        guard n > 0, !chans.isEmpty else { return }
        // эквалайзер и панорама
        if dsp, let s = s {
            let pn = s.panAt(t - s.s)
            for (ch, (p, st)) in chans.enumerated() {
                var pg: Float = 1
                if abs(pn) > 0.01 {
                    if ch == 0 { pg = Float(min(1, 1 - pn)) } else if ch == 1 { pg = Float(min(1, 1 + pn)) }
                }
                let zi = min(ch, 7) * 2
                for j in 0..<n {
                    var x = Double(p[j * st])
                    for band in 0..<Self.nb where on[band] {
                        let o = band * 5, zo = band * 16 + zi
                        let y = co[o] * x + z[zo]
                        z[zo] = co[o + 1] * x - co[o + 3] * y + z[zo + 1]
                        z[zo + 1] = co[o + 2] * x - co[o + 4] * y
                        x = y
                    }
                    p[j * st] = Float(x) * pg
                }
            }
        }
        // усиление выше 100 % и ограничитель на −1 дБ (общий для всех каналов): громкое не хрипит
        let boost = s?.boost ?? 1
        if boost > 1.001 {
            let ceil: Float = 0.891
            let rel = Float(1 - exp(-1 / (0.08 * sr)))
            for j in 0..<n {
                var pk: Float = 0
                for (p, st) in chans { let v = p[j * st] * boost; p[j * st] = v; pk = max(pk, abs(v)) }
                let target: Float = pk > ceil ? ceil / pk : 1
                if target < lim { lim = target } else { lim += (target - lim) * rel }
                if lim < 0.9999 { for (p, st) in chans { p[j * st] *= lim } }
            }
        } else { lim = 1 }
        if meter {
            var peak: Float = 0
            for (p, st) in chans { for j in 0..<n { let a = abs(p[j * st]); if a > peak { peak = a } } }
            MEngineMeter.push(slot: slot, t: t, v: min(1, peak))
        }
    }
}

enum MEngineTap {
    static func make(slot: Int, segs: [MTapSeg], meter: Bool) -> MTAudioProcessingTap? {
        let ctx = MTapCtx(slot: slot, segs: segs, meter: meter)
        var cb = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(ctx).toOpaque()),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in
                Unmanaged<MTapCtx>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, fmt in
                let c = Unmanaged<MTapCtx>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let f = fmt.pointee
                c.sr = f.mSampleRate > 0 ? f.mSampleRate : 48000
                c.ok = f.mFormatID == kAudioFormatLinearPCM && (f.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && f.mBitsPerChannel == 32
                c.g = (.nan, .nan, .nan)
                c.fxFor = -1
            },
            unprepare: nil,
            process: { tap, frames, _, abl, framesOut, flagsOut in
                var tr = CMTimeRange()
                let st = MTAudioProcessingTapGetSourceAudio(tap, frames, abl, flagsOut, &tr, framesOut)
                guard st == noErr else {
                    // звука нет (конец потока, ошибка чтения): отдаём тишину нужной длины — поток не встаёт, время плеера идёт дальше
                    for b in UnsafeMutableAudioBufferListPointer(abl) { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
                    framesOut.pointee = frames
                    return
                }
                let c = Unmanaged<MTapCtx>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let t = tr.start.isValid ? CMTimeGetSeconds(tr.start) : -1
                c.process(abl, frames: Int(framesOut.pointee), at: t)
            })
        var tap: MTAudioProcessingTap?
        let err = MTAudioProcessingTapCreate(kCFAllocatorDefault, &cb, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        if err != noErr {
            Unmanaged<MTapCtx>.fromOpaque(cb.clientInfo!).release()
            return nil
        }
        return tap
    }
}

/// Настоящие уровни звука из плеера нового движка: по дорожкам сборки, с отметкой времени
enum MEngineMeter {
    private static let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    // плеер готовит звук заранее (до секунды и больше) мелкими порциями: запас должен покрывать это опережение,
    // иначе к моменту, когда звук слышен, его уровень уже затёрт новыми порциями и индикатор недобирает
    private static let N = 1024
    private static var layout: [[(s: Double, e: Double, track: Int)]] = []
    private static var times: [[Double]] = []
    private static var vals: [[Float]] = []
    private static var pos: [Int] = []
    private static var lastWrite: CFAbsoluteTime = 0

    static func setLayout(_ l: [[(s: Double, e: Double, track: Int)]]) {
        os_unfair_lock_lock(lock)
        if l.count != layout.count {
            times = Array(repeating: Array(repeating: -10, count: N), count: l.count)
            vals = Array(repeating: Array(repeating: 0, count: N), count: l.count)
            pos = Array(repeating: 0, count: l.count)
        }
        layout = l
        os_unfair_lock_unlock(lock)
    }

    static func push(slot: Int, t: Double, v: Float) {
        os_unfair_lock_lock(lock)
        if slot < pos.count {
            let k = pos[slot]
            times[slot][k] = t; vals[slot][k] = v
            pos[slot] = (k + 1) % N
            lastWrite = CFAbsoluteTimeGetCurrent()
        }
        os_unfair_lock_unlock(lock)
    }

    /// Уровни идут из звука, который играет сейчас (а не из нарисованной формы волны)
    static var live: Bool {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        return CFAbsoluteTimeGetCurrent() - lastWrite < 0.6
    }

    private static func slotLevel(_ i: Int, _ t: Double) -> Float {
        var best: Float = 0
        var near = Double.infinity, nearV: Float = 0
        for k in 0..<N {
            let dt = times[i][k] - t
            if dt > -0.12 && dt < 0.04 { best = max(best, vals[i][k]) }
            if abs(dt) < near { near = abs(dt); nearV = vals[i][k] }
        }
        if best == 0 && near < 0.25 { best = nearV }
        return best
    }

    static func trackLevel(_ track: Int, at t: Double) -> Float {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        var best: Float = 0
        for (i, segs) in layout.enumerated() where i < times.count {
            guard segs.contains(where: { $0.track == track && t >= $0.s && t < $0.e }) else { continue }
            best = max(best, slotLevel(i, t))
        }
        return best
    }

    static func master(at t: Double) -> Float {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        var sum: Float = 0
        for i in 0..<min(layout.count, times.count) { let l = slotLevel(i, t); sum += l * l }
        return min(1, sum.squareRoot())
    }
}
