// Скос объёмной фигуры. Рисует видеокарта (Metal), отдельно для каждой точки экрана, в два прохода:
//  1) поле расстояний: как далеко от точки фигуры до ближайшего края и куда этот край смотрит;
//  2) луч зрения находит поверхность, высота которой зависит только от этого расстояния.
// Поэтому скосы соседних краёв нигде не налезают друг на друга: ни на острых кончиках, ни в узких местах.
import AppKit
import Metal

/// Свет на поверхности: цвет × d + (1 − цвет × d) × x + s
struct SolidLight {
    /// Направления света и числа одним списком: им же пользуется видеокарта (порядок описан в SolidMesh.source)
    let v: [Float]

    init(_ s: Solid) {
        let turns: [String: Double] = ["t": 0, "tl": 45, "l": 90, "bl": 135, "b": 180, "br": -135, "r": -90, "tr": -45]
        let a = (turns[s.light] ?? 0) * Double.pi / 180, c = cos(a), n = sin(a)
        /// «Откуда свет» поворачивает все источники вместе
        func ray(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> [Float] { [Float(x * c - y * n), Float(x * n + y * c), Float(z), Float(w)] }
        var o: [Float] = []
        func add(_ x: Double, _ y: Double, _ z: Double, _ w: Double) { for q in [x, y, z, w] { o.append(Float(q)) } }
        if ["metal", "legacyMetal"].contains(s.material) {
            // Металл измерен по снимку PowerPoint: фигура с толщиной и круглым скосом, все направления граней
            o += ray(-0.514, 0.250, 0.821, 0.870)
            o += ray(0.459, -0.748, -0.479, 0.758)
            add(0.024, 9, 0, 1)
            add(0, 0, 0.139, 0)
            o += ray(-0.256, 0.440, 0.861, 0.996)
            o += ray(-0.094, -0.733, -0.673, 1.898)
            o += ray(0.183, 0.719, -0.670, 1.080)
            add(27.9, 1.31, 1.48, 0)
        } else {
            // Остальные материалы: два источника и рассеянный свет (набор «три точки»)
            var contrast = 1.0, spark = 0.0
            switch s.material {
            case "flat": contrast = 0.35
            case "plastic", "legacyPlastic", "dkEdge", "clear": spark = 0.35
            default: break
            }
            o += ray(-0.61, 0.69, 0.38, 1.124 / 1.041)
            o += ray(-0.15, -0.93, 0.32, 0.553 / 1.041)
            add(0.214 / 1.041, 1, 1 - contrast, contrast)
            add(0.1, spark, 0, 0)
            for _ in 0..<3 { add(0, 0, 1, 0) }
            add(1, 1, 1, 0)
        }
        v = o
    }

    /// n — нормаль: x вправо, y вверх, z к зрителю
    func at(_ n: (Double, Double, Double)) -> (d: Double, x: Double, s: Double) {
        func f(_ i: Int) -> Double { Double(v[i]) }
        func dot(_ i: Int) -> Double { max(0, n.0 * f(i) + n.1 * f(i + 1) + n.2 * f(i + 2)) }
        let key = dot(0)
        let raw = min(f(9), f(8) + f(3) * key + f(7) * dot(4))
        let d = max(f(12), f(10) + f(11) * raw)
        var s = f(14)
        for j in 0..<3 { s += f(19 + 4 * j) * pow(dot(16 + 4 * j), f(28 + j)) }
        return (d, f(13) * pow(key, 12), s)
    }
    func paint(_ c: RGBA, _ n: (Double, Double, Double)) -> RGBA {
        let l = at(n)
        func one(_ v: Double) -> Double { let a = min(1, v * l.d); return min(1, a + (1 - a) * l.x + l.s) }
        return RGBA(r: one(c.r), g: one(c.g), b: one(c.b), a: c.a)
    }
}

final class SolidMesh {
    enum Part: Float { case bevel = 0, mask = 1, whole = 2 }      // только скос; место лицевой стороны; всё вместе
    static let shared = SolidMesh()

    private let device: MTLDevice, queue: MTLCommandQueue, field: MTLRenderPipelineState, solid: MTLRenderPipelineState
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float4 pos [[position]]; };
    vertex V full_v(uint i [[vertex_id]]) {
        float2 p = float2(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0);
        V o; o.pos = float4(p, 0.0, 1.0);
        return o;
    }

    // Отрезок контура: концы, сглаженные нормали на концах, своя нормаль
    struct Seg { float ax, ay, bx, by, n0x, n0y, n1x, n1y, nx, ny; };

    // c: 0-3 участок (x, y, ширина, высота), 4-5 размер картинки, 6 число отрезков
    fragment float4 field_f(V in [[stage_in]], constant float *c [[buffer(0)]], const device Seg *g [[buffer(1)]]) {
        float2 p = float2(c[0] + in.pos.x / c[4] * c[2], c[1] + in.pos.y / c[5] * c[3]);
        float best = 1e9, own = 0.0;
        float2 n = float2(0.0, 0.0);
        bool inside = false;
        int count = int(c[6]);
        for (int i = 0; i < count; i++) {
            float2 a = float2(g[i].ax, g[i].ay), b = float2(g[i].bx, g[i].by), e = b - a;
            float t = dot(p - a, e) / max(dot(e, e), 1e-12), u = clamp(t, 0.0, 1.0);
            float d = distance(a + e * u, p);
            float l = d;
            // Во внутреннем углу скосы не скругляются, а продолжаются до встречи
            if (t < 0.0 || t > 1.0) { l = max(dot(a - p, float2(g[i].nx, g[i].ny)), 0.3 * d); }
            if (d < best - 1e-4 || (d < best + 1e-4 && l > own)) {
                best = d; own = l;
                n = mix(float2(g[i].n0x, g[i].n0y), float2(g[i].n1x, g[i].n1y), u);
            }
            if ((a.y > p.y) != (b.y > p.y)) {
                if (p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) { inside = !inside; }
            }
        }
        n = n / max(length(n), 1e-6);
        return float4(inside ? own : -best, n.x, n.y, 1.0);
    }

    // c: 0-8 матрица камеры, 9-17 поворот нормалей, 18 1/удаление, 19-20 середина, 21-24 участок, 25-28 место на слайде, 29-30 размер картинки,
    //    31 ширина скоса, 32 верх, 33 низ, 34 что рисовать, 35 запас лицевой стороны
    // k: 0-2 главный свет, 3 его сила; 4-6 второй, 7 сила; 8 рассеянный, 9 предел, 10-11 сдвиг и контраст; 12 наименьшая яркость, 13 искра, 14 ровный блеск;
    //    16-27 три блика (направление, сила); 28-30 их резкость
    // h: 0-256 высота профиля, 257-513 его наклон
    static float lift(const device float *h, float t) {
        float x = clamp(t, 0.0, 1.0) * 256.0;
        int i = min(int(x), 255);
        return mix(h[i], h[i + 1], x - float(i));
    }
    fragment float4 solid_f(V in [[stage_in]], constant float *c [[buffer(0)]], constant float *k [[buffer(1)]], const device float *h [[buffer(2)]],
                            texture2d<float> tex [[texture(0)]], texture2d<float> map [[texture(1)]]) {
        constexpr sampler near(filter::linear, address::clamp_to_edge);
        constexpr sampler fine(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
        const float2 grid[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
        float4 sum = float4(0.0);
        float2 cell = float2(c[27] / c[29], c[28] / c[30]);
        for (int q = 0; q < 4; q++) {
            float2 p = float2(c[25], c[26]) + (in.pos.xy + grid[q]) * cell;
            float U = p.x - c[19], W = c[20] - p.y, r = c[18];
            float a = c[0] + U * r * c[6], b = c[1] + U * r * c[7], ez = c[2] + U * r * c[8];
            float d = c[3] + W * r * c[6], e = c[4] + W * r * c[7], fz = c[5] + W * r * c[8];
            float det = a * e - b * d;
            if (fabs(det) < 1e-5) { continue; }
            // Точка фигуры под лучом на глубине z: at = o + s * z
            float2 o = float2((U * e - b * W) / det, (a * W - d * U) / det);
            float2 s = float2((b * fz - ez * e) / det, (d * ez - a * fz) / det);
            float2 uvo = float2((c[19] + o.x - c[21]) / c[23], (c[20] - o.y - c[22]) / c[24]);
            float2 uvs = float2(s.x / c[23], -s.y / c[24]);

            float top = c[32], low = c[33], hit = 0.0, last = top;
            bool found = false;
            for (int i = 0; i <= 32; i++) {
                float z = mix(top, low, float(i) / 32.0);
                float dist = map.sample(near, uvo + uvs * z, level(0.0)).x;
                if (dist > 0.0 && z <= lift(h, dist / c[31]) + 1e-4) { hit = z; found = true; break; }
                last = z;
            }
            if (!found) { continue; }
            if (hit < top) {
                for (int i = 0; i < 6; i++) {
                    float z = 0.5 * (hit + last);
                    float dist = map.sample(near, uvo + uvs * z, level(0.0)).x;
                    if (dist > 0.0 && z <= lift(h, dist / c[31])) { hit = z; } else { last = z; }
                }
            }
            float2 uv = uvo + uvs * hit;
            float4 m = map.sample(near, uv, level(0.0));
            float t = m.x / c[31];
            if (c[34] == 1.0) { if (t >= 1.0 - c[35]) { sum += float4(1.0); } continue; }
            if (c[34] == 0.0 && t >= 1.0) { continue; }

            float slope = t >= 1.0 ? 0.0 : lift(h + 257, t);
            float2 dir = m.yz / max(length(m.yz), 1e-6);
            float len = sqrt(1.0 + slope * slope);
            float3 f = float3(dir.x * slope, dir.y * slope, 1.0) / len;
            float3 n = float3(c[9] * f.x - c[10] * f.y + c[11] * f.z, c[12] * f.x - c[13] * f.y + c[14] * f.z, c[15] * f.x - c[16] * f.y + c[17] * f.z);

            float key = max(dot(n, float3(k[0], k[1], k[2])), 0.0), fill = max(dot(n, float3(k[4], k[5], k[6])), 0.0);
            float lum = max(k[12], k[10] + k[11] * min(k[9], k[8] + k[3] * key + k[7] * fill));
            float shine = k[14];
            for (int j = 0; j < 3; j++) {
                float v = max(dot(n, float3(k[16 + 4 * j], k[17 + 4 * j], k[18 + 4 * j])), 0.0);
                if (v > 0.0) { shine += k[19 + 4 * j] * pow(v, k[28 + j]); }
            }
            float2 dx = float2(e / det * cell.x / c[23], d / det * cell.x / c[24]), dy = float2(b / det * cell.y / c[23], a / det * cell.y / c[24]);
            float4 color = tex.sample(fine, uv, gradient2d(dx, dy));
            float3 rgb = min(color.rgb * lum, float3(color.a));
            rgb += (float3(color.a) - rgb) * (k[13] * pow(key, 12.0));
            rgb = min(rgb + color.a * shine, float3(color.a));
            sum += float4(rgb, color.a);
        }
        return sum * 0.25;
    }
    """

    private init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        let lib: MTLLibrary
        do { lib = try d.makeLibrary(source: SolidMesh.source, options: nil) } catch { NSLog("Presentation: скос не собрался: %@", "\(error)"); return nil }
        func pipe(_ f: String, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let r = MTLRenderPipelineDescriptor()
            r.vertexFunction = lib.makeFunction(name: "full_v")
            r.fragmentFunction = lib.makeFunction(name: f)
            r.colorAttachments[0]?.pixelFormat = format
            do { return try d.makeRenderPipelineState(descriptor: r) } catch { NSLog("Presentation: скос: %@", "\(error)"); return nil }
        }
        guard let a = pipe("field_f", .rgba16Float), let b = pipe("solid_f", .rgba8Unorm) else { return nil }
        device = d; queue = q; field = a; solid = b
    }

    struct Job {
        var segments: [Float], area: CGRect, map: (w: Int, h: Int)
        var shape: [Float], light: [Float], heights: [Float], width: Int, height: Int
    }

    func draw(_ j: Job, texture image: CGImage) -> CGImage? {
        guard j.width > 0, j.height > 0, !j.segments.isEmpty, let raw = image.dataProvider?.data, let bytes = CFDataGetBytePtr(raw) else { return nil }
        let store: MTLStorageMode = device.hasUnifiedMemory ? .shared : .managed
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width, height: image.height, mipmapped: true)
        td.storageMode = store; td.usage = .shaderRead
        let fd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: j.map.w, height: j.map.h, mipmapped: false)
        fd.storageMode = .private; fd.usage = [.renderTarget, .shaderRead]
        let od = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: j.width, height: j.height, mipmapped: false)
        od.storageMode = store; od.usage = .renderTarget
        func buffer(_ a: [Float]) -> MTLBuffer? { device.makeBuffer(bytes: a, length: a.count * MemoryLayout<Float>.stride, options: []) }
        let place: [Float] = [Float(j.area.minX), Float(j.area.minY), Float(j.area.width), Float(j.area.height), Float(j.map.w), Float(j.map.h), Float(j.segments.count / 10)]
        guard let tex = device.makeTexture(descriptor: td), let map = device.makeTexture(descriptor: fd), let out = device.makeTexture(descriptor: od),
              let b0 = buffer(place), let b1 = buffer(j.segments), let c0 = buffer(j.shape), let c1 = buffer(j.light), let c2 = buffer(j.heights), let cmd = queue.makeCommandBuffer() else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: image.bytesPerRow)
        if tex.mipmapLevelCount > 1, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: tex); b.endEncoding() }

        func pass(_ target: MTLTexture, _ pipe: MTLRenderPipelineState, _ setup: (MTLRenderCommandEncoder) -> Void) -> Bool {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0]?.texture = target
            p.colorAttachments[0]?.loadAction = .clear
            p.colorAttachments[0]?.storeAction = .store
            p.colorAttachments[0]?.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            guard let e = cmd.makeRenderCommandEncoder(descriptor: p) else { return false }
            e.setRenderPipelineState(pipe)
            setup(e)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            return true
        }
        guard pass(map, field, { e in e.setFragmentBuffer(b0, offset: 0, index: 0); e.setFragmentBuffer(b1, offset: 0, index: 1) }),
              pass(out, solid, { e in
                  e.setFragmentBuffer(c0, offset: 0, index: 0); e.setFragmentBuffer(c1, offset: 0, index: 1); e.setFragmentBuffer(c2, offset: 0, index: 2)
                  e.setFragmentTexture(tex, index: 0); e.setFragmentTexture(map, index: 1)
              }) else { return nil }
        if store == .managed, let b = cmd.makeBlitCommandEncoder() { b.synchronize(resource: out); b.endEncoding() }
        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed else { return nil }

        let row = j.width * 4
        var data = Data(count: row * j.height)
        data.withUnsafeMutableBytes { p in
            if let a = p.baseAddress { out.getBytes(a, bytesPerRow: row, from: MTLRegionMake2D(0, 0, j.width, j.height), mipmapLevel: 0) }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: j.width, height: j.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension Renderer {
    /// Поверхность скоса. texture — объект в плоском виде на участке area
    static func bevelMesh(_ s: Solid, _ cam: SolidCamera, _ loops: [SolidLoop], width: Double, texture: CGImage, area: CGRect, _ k: Double, part: SolidMesh.Part) -> (CGImage, CGRect)? {
        guard let gpu = SolidMesh.shared, width > 0 else { return nil }
        // Профиль таблицей: высота над лицевой стороной и наклон
        let end = s.profile(1)
        var lift: [Float] = [], slope: [Float] = []
        for i in 0...256 {
            let t = Double(i) / 256, a = max(0, t - 0.004), b = min(1, t + 0.004)
            lift.append(Float(s.bevelH * (s.profile(t) - end)))
            slope.append(Float((s.profile(b) - s.profile(a)) / (b - a) * s.bevelH / width))
        }
        let top = Double(lift.max() ?? 0), low = Double(lift.min() ?? 0)

        var seg: [Float] = []
        for l in loops {
            let n = l.pts.count
            /// На плавной дуге нормаль меняется непрерывно, на углу — скачком
            func soft(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
                guard a.x * b.x + a.y * b.y > 0.8 else { return a }
                let x = a.x + b.x, y = a.y + b.y, d = max(hypot(x, y), 1e-6)
                return CGPoint(x: x / d, y: y / d)
            }
            for i in 0..<n {
                let a = l.pts[i], b = l.pts[(i + 1) % n], o = l.out[i], p = soft(o, l.out[(i + n - 1) % n]), q = soft(o, l.out[(i + 1) % n])
                for v in [a.x, a.y, b.x, b.y, p.x, p.y, q.x, q.y, o.x, o.y] { seg.append(Float(v)) }
            }
        }
        guard !seg.isEmpty else { return nil }

        var x0 = CGFloat.infinity, y0 = CGFloat.infinity, x1 = -CGFloat.infinity, y1 = -CGFloat.infinity
        for l in loops {
            for p in l.pts { for z in [0, top, low] { let q = cam.project(p, z).p; x0 = min(x0, q.x); x1 = max(x1, q.x); y0 = min(y0, q.y); y1 = max(y1, q.y) } }
        }
        let g = CGFloat(k)
        x0 = (x0 * g).rounded(.down) / g - 1 / g; y0 = (y0 * g).rounded(.down) / g - 1 / g; x1 += 1 / g; y1 += 1 / g
        let zoom = min(k, 4000 / Double(max(x1 - x0, y1 - y0)))
        let w = Int((Double(x1 - x0) * zoom).rounded(.up)), h = Int((Double(y1 - y0) * zoom).rounded(.up))
        guard w > 1, h > 1 else { return nil }
        let bw = Double(w) / zoom, bh = Double(h) / zoom

        // Поле расстояний: на узкий скос хватает не меньше восьми точек, а работы — не больше, чем видеокарта сделает мгновенно
        let aw = Double(area.width), ah = Double(area.height)
        var fine = min(max(k, 8 / width), 2400 / max(aw, ah))
        let work = aw * ah * fine * fine * Double(seg.count / 10)
        if work > 1.2e9 { fine *= (1.2e9 / work).squareRoot() }
        let map = (w: max(8, Int((aw * fine).rounded())), h: max(8, Int((ah * fine).rounded())))

        var c: [Float] = cam.matrix.map { Float($0) } + cam.turn.map { Float($0) }
        c.append(Float(cam.dist > 0 ? 1 / cam.dist : 0))
        for v in [cam.cx, cam.cy, Double(area.minX), Double(area.minY), aw, ah, Double(x0), Double(y0), bw, bh, Double(w), Double(h), width, top, low] { c.append(Float(v)) }
        c.append(part.rawValue)
        c.append(Float(min(0.5, 1.5 / k / width)))
        guard let i = gpu.draw(SolidMesh.Job(segments: seg, area: area, map: map, shape: c, light: SolidLight(s).v, heights: lift + slope, width: w, height: h), texture: texture) else { return nil }
        return (i, CGRect(x: Double(x0), y: Double(y0), width: bw, height: bh))
    }
}
