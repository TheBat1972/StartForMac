// Картинка перехода: видеокарта считает каждую точку экрана по двум слайдам, прежнему и новому.
// Текст написан так, что годится и для Metal, и для WebGL: по нему же кадры проверялись вне программы.
enum TransitShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    #define TEX texture2d<float>
    #define TAP(x, u) x.sample(smp, u)
    #define ATAN(a, b) atan2(a, b)
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);
    struct V { float4 pos [[position]]; };
    vertex V transit_v(uint i [[vertex_id]]) {
        V o;
        o.pos = float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0.0, 1.0);
        return o;
    }

    float hash1(float n) { return fract(sin(n * 127.1 + 3.7) * 43758.5453); }
    float hash2(float2 q) { return fract(sin(dot(q, float2(127.1, 311.7))) * 43758.5453); }
    float2 turn(float2 q, float a) { float c = cos(a), s = sin(a); return float2(q.x * c - q.y * s, q.x * s + q.y * c); }
    // Покрытие листа с ровным краем
    float4 tap(TEX x, float2 uv, float2 w) {
        float2 a = smoothstep(-w, w, uv) * smoothstep(-w, w, 1.0 - uv);
        return TAP(x, uv) * (a.x * a.y);
    }
    float4 over(float4 a, float4 b) { return a + b * (1.0 - a.a); }
    // Новый слайд идёт вплотную за прежним, без щели между ними
    float4 pair(TEX A, TEX B, float2 ua, float2 ub) { return max(abs(ub.x - 0.5), abs(ub.y - 0.5)) <= 0.5 ? TAP(B, ub) : TAP(A, ua); }
    float4 dim(float4 c, float k) { return float4(c.rgb * k, c.a); }
    // Доля нового слайда за бегущей границей: s — место от 0 до 1, e — ход, w — ширина границы
    float gone(float s, float e, float w) { return 1.0 - smoothstep(e * (1.0 + w) - w, e * (1.0 + w), s); }

    // Лист в пространстве: C — середина, U и V — половины ширины и высоты. x, y — место на листе, z — удаление, w — какой стороной повёрнут
    float4 sheet(float2 p, float3 C, float3 U, float3 V) {
        float3 E = float3(0.0, 0.0, 3.2), r = float3(p, 0.0) - E, N = cross(U, V);
        float k = dot(r, N);
        if (abs(k) < 0.00001) { k = 0.00001; }
        float s = dot(C - E, N) / k;
        if (s <= 0.0) { return float4(-9.0, -9.0, 1000000.0, k); }
        float3 q = E + r * s - C;
        return float4(dot(q, U) / dot(U, U) * 0.5 + 0.5, dot(q, V) / dot(V, V) * 0.5 + 0.5, s, k);
    }
    float4 tap3(TEX x, float4 h) { return tap(x, h.xy, clamp(fwidth(h.xy) * 0.5, float2(0.00005), float2(0.02))); }
    // Ближний лист закрывает дальний
    float4 both(float4 a, float za, float4 b, float zb) { if (za < zb) { return over(a, b); } return over(b, a); }

    // Шестиугольная сетка: место внутри ячейки и её номер
    float4 hexes(float2 q) {
        float2 s = float2(1.0, 1.7320508);
        float4 c = floor(float4(q, q - float2(0.5, 1.0)) / float4(s, s)) + 0.5;
        float2 a = q - c.xy * s, b = q - (c.zw + 0.5) * s;
        if (dot(a, a) < dot(b, b)) { return float4(a, c.xy); }
        return float4(b, c.zw + 0.5);
    }
    float hexr(float2 q) { q = abs(q); return max(dot(q, float2(0.5, 0.8660254)), q.x); }

    // Слайд из сот. q — место на слайде, line — видимость щелей, see — доли видимости: у каждой соты свой час
    float4 comb(TEX x, float2 q, float2 size, float aa, float line, float from, float span, float t, float2 w) {
        float n = 2.6;
        float4 g = hexes(q * n);
        float2 m = abs(q - g.xy / n);
        float h = hash2(floor(g.zw * 2.0 + 0.5) + 5.0);
        float see = span > 0.0 ? smoothstep(0.0, 0.05, t - from - span * sqrt(h)) : 1.0 - smoothstep(0.0, 0.05, t - from + span * h);
        if (m.x + 0.17 > size.x || m.y + 0.20 > size.y) { see = 1.0 - line; }      // неполные соты по краям уходят и приходят вместе со щелями
        float k = 1.0 - smoothstep(0.455 - aa, 0.455 + aa, hexr(g.xy));
        return tap(x, q / size * 0.5 + 0.5, w) * mix(1.0 - line, min(see, 1.0), k);
    }

    // Куски слайда, раздвинутые от середины: k = 0 — слайд целый
    float4 pieces(TEX x, float2 uv, float2 n, float k, float2 w, float asp) {
        float2 q = (uv - 0.5) * n, id = floor(q / (1.0 + k) + n * 0.5), c = id + 0.5 - n * 0.5, l = q - c * (1.0 + k), m = float2(asp, 1.0) / n;
        float h = hash2(id + 1.0), f = step(0.0001, abs(k));
        bool strip = n.y < 1.5;
        l.y += (h - 0.5) * k * (strip ? 0.55 : 0.25);
        l = turn(l * m, (h - 0.5) * k * (strip ? 0.22 : 1.6)) / m;
        float2 a = f > 0.5 ? smoothstep(0.5 + w * n, 0.5 - w * n, abs(l)) : float2(1.0);
        return tap(x, (c + l) / n + 0.5, w) * (a.x * a.y);
    }

    // Угол или край листа, завёрнутый в трубку. n — откуда тянут, e — ход
    float4 curl(TEX x, float4 under, float2 p, float asp, float2 n, float e, float2 w) {
        float r = 0.22, m = abs(n.x) * asp + abs(n.y), L = m - e * (2.0 * m + r), s = dot(p, n) - L;
        float2 size = float2(asp, 1.0);
        float pi = 3.1415927;
        if (s > r) { float k = 1.0 - 0.45 * exp(-(s - r) * 7.0) * smoothstep(0.0, 0.08, e) * (1.0 - smoothstep(0.8, 1.0, e)); return dim(under, k); }
        float4 low;
        if (s > 0.0) {
            float a = asin(clamp(s / r, 0.0, 1.0));
            float4 f = tap(x, (p + n * (r * a - s)) / size * 0.5 + 0.5, w);
            low = over(dim(f, 0.55 + 0.45 * cos(a)), dim(under, 0.6));
            float2 q = p + n * (r * (pi - a) - s);
            float4 g = tap(x, q / size * 0.5 + 0.5, w);
            float k = 0.72 + 0.28 * sin(a * 0.9 + 0.55);
            return over(float4(mix(float3(0.96) * g.a, g.rgb, 0.12) * k, g.a), low);
        }
        low = dim(tap(x, p / size * 0.5 + 0.5, w), 1.0);
        float2 q = p + n * (pi * r - 2.0 * s);
        float4 g = tap(x, q / size * 0.5 + 0.5, w);
        float shade = 1.0 - 0.35 * exp(-max(0.0, -s) * 3.0) * g.a;
        low = dim(low, mix(1.0, shade, g.a));
        return over(float4(mix(float3(0.96) * g.a, g.rgb, 0.12) * (0.93 + 0.07 * exp(s * 4.0)), g.a), low);
    }

    float2 seedAt(float2 id, float2 n) { return (id + float2(0.18 + 0.64 * hash2(id + 7.0), 0.18 + 0.64 * hash2(id + 23.0))) / n; }

    // t — ход времени, e — плавный ход, d — направление, o — вариант, z — размер картинки в точках
    float4 transit(TEX A, TEX B, TEX GA, TEX GB, float2 uv, float t, float e, int kind, float2 d, float o, float asp, float2 z, float live) {
        float2 w = 0.5 / z, size = float2(asp, 1.0), p = (uv * 2.0 - 1.0) * size;
        float pi = 3.1415927, bump = sin(pi * t), len = abs(d.x) + abs(d.y);
        float s = dot(uv - 0.5, d) / max(len, 1.0) + 0.5;
        float4 a = TAP(A, uv), b = TAP(B, uv), c = float4(0.0);
        float3 X = float3(asp, 0.0, 0.0), Y = float3(0.0, 1.0, 0.0);
        if (kind == 0) {                    // затухание
            if (o < 0.5) { c = mix(a, b, e); } else { c = t < 0.5 ? dim(a, 1.0 - smoothstep(0.0, 0.5, t)) : dim(b, smoothstep(0.5, 1.0, t)); }
        } else if (kind == 1) {             // сдвиг
            c = pair(A, B, uv - d * e, uv - d * (e - 1.0));
        } else if (kind == 2) {             // появление
            c = mix(a, b, gone(s, e, 0.12));
        } else if (kind == 3) {             // панорама
            float q = abs((d.x != 0.0 ? uv.x : uv.y) - 0.5) * 2.0;
            c = mix(a, b, gone(o < 0.5 ? q : 1.0 - q, e, 0.05));
        } else if (kind == 4) {             // наплыв
            float2 q = uv - d * (e - 1.0);
            float2 far = max(max(-q, q - 1.0), 0.0);
            c = over(tap(B, q, w), dim(a, 1.0 - 0.45 * bump * exp(-length(far * size) * 9.0)));
        } else if (kind == 5) {             // открывание
            float2 q = uv - d * e;
            float2 far = max(max(-q, q - 1.0), 0.0);
            c = over(tap(A, q, w), dim(b, 1.0 - 0.45 * bump * exp(-length(far * size) * 9.0)));
        } else if (kind == 6) {             // проявление
            float u = smoothstep(0.0, o < 0.5 ? 0.6 : 0.45, t), v = smoothstep(o < 0.5 ? 0.35 : 0.55, 1.0, t);
            c = over(dim(TAP(B, uv + d * 0.07 * (1.0 - e)), 1.0) * v, dim(TAP(A, uv - d * 0.07 * e), 1.0 - u));
        } else if (kind == 7) {             // вспышка
            float u = smoothstep(0.0, 0.22, t), v = 1.0 - smoothstep(0.25, 1.0, t);
            c = t < 0.23 ? mix(a, float4(1.0), u) : mix(b, float4(1.0), v);
        } else if (kind == 8) {             // случайные полосы
            float q = d.x != 0.0 ? uv.x * asp : uv.y, h = hash1(floor(q * 58.0));
            c = mix(a, b, smoothstep(h - 0.04, h + 0.04, e * 1.1 - 0.05));
        } else if (kind == 9) {             // фигура: круг, ромб, плюс, рамка наружу, рамка внутрь
            float2 q = abs(uv - 0.5) * 2.0;
            float r = o < 0.5 ? length(q * size) / length(size) : (o < 1.5 ? (q.x + q.y) * 0.5 : (o < 2.5 ? min(q.x, q.y) : max(q.x, q.y)));
            c = mix(a, b, gone(o > 3.5 ? 1.0 - r : r, e, 0.03));
        } else if (kind == 10) {            // растворение
            float2 id = floor(uv * float2(80.0, 80.0 / asp));
            float h = hash2(id);
            c = mix(a, b, smoothstep(h - 0.06, h + 0.06, t * 1.12 - 0.06));
        } else if (kind == 11 || kind == 12) {     // шахматная доска, жалюзи: дощечки поворачиваются обратной стороной
            bool wide = d.x != 0.0;
            float2 n = kind == 11 ? float2(8.0, floor(8.0 / asp + 0.5)) : (wide ? float2(10.0, 1.0) : float2(1.0, 7.0));
            float2 id = floor(uv * n), l = fract(uv * n) - 0.5;
            float q = wide ? (id.x + 0.5) / n.x : (id.y + 0.5) / n.y, odd = fract((id.x + id.y) * 0.5) * 2.0;
            float x = clamp(kind == 11 ? t * 1.9 - q * 0.6 - odd * 0.3 : t * 1.35 - q * 0.35, 0.0, 1.0);
            x = x * x * (3.0 - 2.0 * x);
            float k = max(abs(cos(pi * x)), 0.0001), m = wide ? l.x : l.y;
            if (abs(m) < 0.5 * k || x <= 0.0 || x >= 1.0) {
                if (wide) { l.x /= k; } else { l.y /= k; }
                float2 q2 = (id + 0.5 + l) / n;
                c = dim(x < 0.5 ? TAP(A, q2) : TAP(B, q2), 0.45 + 0.55 * k);
            } else { c = float4(0.05, 0.05, 0.06, 1.0); }
        } else if (kind == 13) {            // часы: o — число лучей, −1 против часовой, 0 клин
            float g = ATAN(p.x, -p.y) / (2.0 * pi);
            float q = o == 0.0 ? abs(g) * 2.0 : fract((o < 0.0 ? -g : g) * max(abs(o), 1.0));
            c = mix(a, b, gone(q, e, 0.02));
        } else if (kind == 14) {            // гребень
            bool wide = d.x != 0.0;
            float id = floor((wide ? uv.y : uv.x) * 8.0), g = fract(id * 0.5) < 0.25 ? 1.0 : -1.0;
            float2 v = wide ? float2(g, 0.0) : float2(0.0, g);
            c = pair(A, B, uv - v * e, uv - v * (e - 1.0));
        } else if (kind == 15) {            // рябь
            float2 q = p - d * size;
            float r = length(q), R = length(size) * (len > 0.0 ? 2.0 : 1.0), f = r + 0.12 - t * (R + 0.9), on = smoothstep(0.0, 0.07, t), m = exp(-f * f * 9.0) * (1.0 - t * 0.4) * on;
            float2 v = q / max(r, 0.001) * sin(f * 26.0) * m * 0.035;
            c = mix(TAP(A, uv + v / size), TAP(B, uv + v / size), (1.0 - smoothstep(-0.35, 0.1, f)) * on);
            c.rgb += c.a * m * cos(f * 26.0) * 0.10;
        } else if (kind == 16) {            // соты: прежний слайд пролетает мимо камеры, новый прилетает издалека. Движение снято с PowerPoint по кадрам
            float u = t / 0.42, v = clamp((t - 0.27) / 0.73, 0.0, 1.0), line;
            if (t > 0.27) {
                float k = 1.0 - 0.67 * pow(1.0 - v, 1.45);
                line = 1.0 - smoothstep(0.0, 0.07, t - 0.85 - (1.0 - uv.x) * 0.08);
                c = comb(B, turn(p, -1.92 * pow(1.0 - v, 2.8)) / k, size, 3.0 / z.y / k * 1.3, line, 0.27, 0.50, t, w / k);
            }
            if (u < 0.995) {
                float k = 1.0 / (1.0 - pow(u, 3.2));
                line = smoothstep(0.0, 0.10, t - 0.02 - uv.x * 0.07);
                c = over(comb(A, turn(p, 0.56 * pow(u, 1.9)) / k, size, 3.0 / z.y / k * 1.3, line, 0.15, -0.60, t, w / k), c);
            }
        } else if (kind == 17) {            // блеск
            float n = 11.0;
            float2 l, m;
            float r;
            if (o > 0.5) { float2 g = turn(p, pi / 4.0) * n; float2 f = floor(g) + 0.5; l = g - f; m = turn(f / n, -pi / 4.0); r = max(abs(l.x), abs(l.y)); l = turn(l, -pi / 4.0); }
            else { float4 g = hexes(p * n); l = g.xy; m = p - l / n; r = hexr(l); }
            float h = hash2(floor(m * 100.0 + 0.5)), q = (dot(m / size, d) * 0.5 + 0.5) * 0.75 + h * 0.25;
            float x = clamp(t * 1.8 - q * 0.8, 0.0, 1.0);
            x = x * x * (3.0 - 2.0 * x);
            float k = max(abs(cos(pi * x)), 0.001);
            float2 q2 = (m + l / n / k) / size * 0.5 + 0.5;
            float4 f = x < 0.5 ? TAP(A, q2) : TAP(B, q2);
            float edge = x <= 0.0 || x >= 1.0 ? 1.0 : 1.0 - smoothstep(0.5 * k - 0.02, 0.5 * k, r);
            float glow = pow(max(sin(pi * x), 0.0), 6.0) * (0.35 + 0.65 * h);
            c = mix(dim(x < 0.5 ? a : b, 0.5), dim(f, 0.55 + 0.45 * k), edge);
            c.rgb += float3(1.0, 0.96, 0.85) * glow * 0.9;
        } else if (kind == 18) {            // воронка
            float g = d.x + d.y, r = length(p);
            float u = t * t * 2.0, v = (1.0 - t) * (1.0 - t) * 2.0;
            float2 q = turn(p, g * u * 7.0 * exp(-r * 0.9)) * (1.0 + u * u * 1.6 / (r + 0.35));
            float2 y = turn(p, -g * v * 7.0 * exp(-r * 0.9)) * (1.0 + v * v * 1.6 / (r + 0.35));
            c = mix(tap(A, q / size * 0.5 + 0.5, w), tap(B, y / size * 0.5 + 0.5, w), smoothstep(0.38, 0.62, t));
        } else if (kind == 19) {            // измельчение
            float2 n = d.x != 0.0 ? float2(26.0, 1.0) : float2(12.0, 7.0);
            float u = smoothstep(0.0, 1.0, min(t * 1.8, 1.0)), v = smoothstep(0.0, 1.0, min((1.0 - t) * 1.8, 1.0)), g = o < 0.5 ? 1.3 : -0.6;
            c = over(pieces(B, uv, n, v * (o < 0.5 ? -0.6 : 1.3), w, asp) * smoothstep(0.3, 0.7, t), pieces(A, uv, n, u * g, w, asp) * (1.0 - smoothstep(0.45, 0.85, t)));
        } else if (kind == 20) {            // переключение
            float g = pi * e, n = -d.x;
            float3 T = float3(cos(sin(g) * 0.6), 0.0, n * sin(sin(g) * 0.6)) * asp;
            float4 h = sheet(p, float3(-n * sin(g) * asp * 1.05, 0.0, -(1.0 - cos(g)) * 0.9), T, Y);
            T.z = -T.z;
            float4 f = sheet(p, float3(n * sin(g) * asp * 1.05, 0.0, -(1.0 + cos(g)) * 0.9), T, Y);
            c = both(dim(tap3(A, h), 1.0 - 0.5 * e), h.z, dim(tap3(B, f), 0.5 + 0.5 * e), f.z);
        } else if (kind == 21) {            // переворот
            float g = pi * e * d.x;
            float4 h = sheet(p, float3(0.0, 0.0, -bump * 0.7), float3(cos(g), 0.0, -sin(g)) * asp, Y);
            if (e < 0.5) { c = tap3(A, h); } else { h.x = 1.0 - h.x; c = tap3(B, h); }
            c = dim(c, 0.45 + 0.55 * abs(cos(g)));
        } else if (kind == 22) {            // галерея
            float far = -bump * 0.9, gap = 2.3 * asp;
            float3 Ca = float3(d.x * gap * e, 0.0, far), Cb = float3(d.x * gap * (e - 1.0), 0.0, far);
            c = over(tap3(A, sheet(p, Ca, X, Y)), tap3(B, sheet(p, Cb, X, Y)));
            float4 h = sheet(p, Ca + float3(0.0, 2.05, 0.0), X, -Y), f = sheet(p, Cb + float3(0.0, 2.05, 0.0), X, -Y);
            c = over(c, dim(tap3(A, h), 0.34 * h.y * h.y) + dim(tap3(B, f), 0.34 * f.y * f.y));
        } else if (kind == 23) {            // куб; o = 1 — изнутри, коробка
            bool wide = d.x != 0.0;
            float h = wide ? asp : 1.0, g = wide ? d.x : d.y, q = o < 0.5 ? 1.0 : -1.0, u = g * e * pi / 2.0, v = g * (e - 1.0) * pi / 2.0;
            float far = -q * h - (o < 0.5 ? bump * 0.55 : 0.0);
            float3 Na = wide ? float3(sin(u), 0.0, q * cos(u)) : float3(0.0, sin(u), q * cos(u)), Nb = wide ? float3(sin(v), 0.0, q * cos(v)) : float3(0.0, sin(v), q * cos(v));
            float3 Ta = wide ? float3(cos(u), 0.0, -q * sin(u)) * asp : float3(0.0, cos(u), -q * sin(u)), Tb = wide ? float3(cos(v), 0.0, -q * sin(v)) * asp : float3(0.0, cos(v), -q * sin(v));
            float4 m = sheet(p, float3(0.0, 0.0, far) + Na * h, wide ? Ta : X, wide ? Y : Ta), n = sheet(p, float3(0.0, 0.0, far) + Nb * h, wide ? Tb : X, wide ? Y : Tb);
            float4 fa = m.w < 0.0 ? dim(tap3(A, m), mix(0.35, 1.0, cos(u))) : float4(0.0), fb = n.w < 0.0 ? dim(tap3(B, n), mix(0.35, 1.0, cos(v))) : float4(0.0);
            c = both(fa, m.z, fb, n.z);
        } else if (kind == 24) {            // двери
            float g = e * pi * 0.56, far = -2.6 * (1.0 - e);
            c = dim(tap3(B, sheet(p, float3(0.0, 0.0, far), X, Y)), 0.25 + 0.75 * e);
            float4 l, r;
            if (d.x != 0.0) {
                float3 u = float3(cos(g), 0.0, sin(g)) * asp * 0.5, v = float3(-cos(g), 0.0, sin(g)) * asp * 0.5;
                l = sheet(p, float3(-asp, 0.0, 0.0) + u, u, Y); r = sheet(p, float3(asp, 0.0, 0.0) + v, -v, Y);
                float2 e1 = clamp(fwidth(l.xy) * 0.5, float2(0.00005), float2(0.02)) * float2(0.5, 1.0), e2 = clamp(fwidth(r.xy) * 0.5, float2(0.00005), float2(0.02)) * float2(0.5, 1.0);
                float ml = step(-0.001, l.x) * step(l.x, 1.001), mr = step(-0.001, r.x) * step(r.x, 1.001);
                c = over(dim(tap(A, float2(l.x * 0.5, l.y), e1), 0.4 + 0.6 * cos(g * 0.8)) * ml, c);
                c = over(dim(tap(A, float2(0.5 + r.x * 0.5, r.y), e2), 0.4 + 0.6 * cos(g * 0.8)) * mr, c);
            } else {
                float3 u = float3(0.0, cos(g), sin(g)) * 0.5, v = float3(0.0, -cos(g), sin(g)) * 0.5;
                l = sheet(p, float3(0.0, -1.0, 0.0) + u, X, u); r = sheet(p, float3(0.0, 1.0, 0.0) + v, X, -v);
                float2 e1 = clamp(fwidth(l.xy) * 0.5, float2(0.00005), float2(0.02)) * float2(1.0, 0.5), e2 = clamp(fwidth(r.xy) * 0.5, float2(0.00005), float2(0.02)) * float2(1.0, 0.5);
                float ml = step(-0.001, l.y) * step(l.y, 1.001), mr = step(-0.001, r.y) * step(r.y, 1.001);
                c = over(dim(tap(A, float2(l.x, l.y * 0.5), e1), 0.4 + 0.6 * cos(g * 0.8)) * ml, c);
                c = over(dim(tap(A, float2(r.x, 0.5 + r.y * 0.5), e2), 0.4 + 0.6 * cos(g * 0.8)) * mr, c);
            }
        } else if (kind == 25) {            // занавес
            float side = uv.x < 0.5 ? uv.x * 2.0 : (1.0 - uv.x) * 2.0;
            float k = max((1.0 - e) * (1.0 + 0.10 * bump * sin(uv.y * 3.2 + t * 5.0) + 0.16 * bump * uv.y), 0.0001), x = side / k;
            float fold = sin(x * pi * 7.0) * bump;
            float4 f = TAP(A, float2(uv.x < 0.5 ? x * 0.5 : 1.0 - x * 0.5, uv.y + fold * 0.012));
            float near = 1.0 - 0.4 * bump * exp(-max(x - 1.0, 0.0) * 6.0);
            c = mix(dim(b, (0.35 + 0.65 * e) * near), dim(f, 1.0 - 0.28 * bump + 0.28 * fold), step(x, 1.0));
        } else if (kind == 26) {            // падение: лист опрокидывается назад
            float g = t * t * (1.0 + 0.4 * t) / 1.4 * pi * 0.5;
            float3 v = float3(0.0, cos(g), sin(g));
            float4 h = sheet(p, float3(0.0, 1.0, 0.0) - v, X, v);
            c = over(dim(tap3(A, h), 1.0 - 0.65 * t) * (1.0 - smoothstep(0.86, 1.0, t)), dim(b, 1.0 - 0.35 * bump));
        } else if (kind == 27) {            // отклеивание и перелистывание
            float2 n = o < 0.5 ? normalize(float2(-d.x, 0.55)) : float2(-d.x, 0.0);
            c = curl(A, b, p, asp, n, e, w);
        } else if (kind == 28) {            // разворот книги
            bool back = d.x > 0.0;
            float2 q = float2(back ? -p.x : p.x, p.y);
            float g = pi * e;
            float2 m = float2(back ? 1.0 - uv.x : uv.x, uv.y);
            c = m.x < 0.5 ? dim(a, 1.0 - 0.35 * smoothstep(0.5, 1.0, e) * (1.0 - e) * 2.0) : dim(b, 0.65 + 0.35 * smoothstep(0.0, 0.6, e));
            float3 u = float3(cos(g), 0.0, sin(g) * 0.45) * asp * 0.5;
            float4 h = sheet(q, u, u, Y);
            if (h.x >= 0.0 && h.x <= 1.001) {
                float x = h.w < 0.0 ? 0.5 + h.x * 0.5 : 0.5 - h.x * 0.5;
                if (back) { x = 1.0 - x; }
                float2 e1 = clamp(fwidth(h.xy) * 0.5, float2(0.00005), float2(0.02)) * float2(0.5, 1.0);
                float4 f = h.w < 0.0 ? tap(A, float2(x, h.y), e1) : tap(B, float2(x, h.y), e1);
                c = over(dim(f, 0.6 + 0.4 * abs(cos(g))), c);
            }
        } else if (kind == 29) {            // перелом: осколки разлетаются
            float2 n = float2(6.0, 4.0);
            c = b;
            for (int j = 0; j < 4; j++) {
                for (int i = 0; i < 6; i++) {
                    float2 id = float2(float(i), float(j)), m = (seedAt(id, n) * 2.0 - 1.0) * size;
                    float h = hash2(id + 3.0), x = clamp(t * 1.5 - 0.3 * h - 0.15 * length(m), 0.0, 1.1);
                    float2 v = m * x * 0.55 + float2((h - 0.5) * 0.5 * x, x * x * 2.6);
                    float2 q = turn((p - m - v) / (1.0 + x * 0.5 * h), (h - 0.5) * x * 5.0) + m;
                    if (length(q - m) > 0.72 || abs(q.x) > asp || abs(q.y) > 1.0) { continue; }
                    float2 g = q / size * 0.5 + 0.5, k = floor(g * n);
                    float best = 9.0, own = length(q - m), next = 9.0;
                    for (int y = -1; y <= 1; y++) {
                        for (int l = -1; l <= 1; l++) {
                            float2 f = k + float2(float(l), float(y));
                            if (f.x < 0.0 || f.y < 0.0 || f.x >= n.x || f.y >= n.y) { continue; }
                            float r = length(q - (seedAt(f, n) * 2.0 - 1.0) * size);
                            if (r < best) { next = best; best = r; } else if (r < next) { next = r; }
                        }
                    }
                    if (own > best + 0.0001) { continue; }
                    float edge = x > 0.0 ? smoothstep(0.0, 0.012, next - best) : 1.0;
                    c = mix(float4(0.92, 0.95, 1.0, 1.0), dim(TAP(A, g), 1.0 - 0.35 * x * h), 0.35 + 0.65 * edge);
                }
            }
        } else if (kind == 30) {            // ветер
            float m = d.x, x = m > 0.0 ? uv.x : 1.0 - uv.x, amp = smoothstep(0.0, 0.35, t) * (0.25 + x), g = x * 9.0 - t * 15.0;
            float2 q = uv - float2(m * t * t * 1.5, 0.0);
            q.y += sin(g) * 0.05 * amp - t * t * 0.12 * x;
            q.x += cos(g) * 0.02 * amp;
            c = over(dim(tap(A, q, w), 1.0 + 0.22 * cos(g) * amp), dim(b, 1.0 - 0.25 * bump));
        } else if (kind == 31) {            // масштаб: рывок сквозь слайд
            float g = o < 0.5 ? 1.0 : -1.0;
            float ka = exp(-g * e * 1.3), kb = exp(g * (1.0 - e) * 0.45), r = bump * 0.22;
            float4 fa = float4(0.0), fb = float4(0.0);
            for (int i = 0; i < 12; i++) {
                float k = 1.0 - r * float(i) / 11.0;
                fa += TAP(A, (uv - 0.5) * ka * k + 0.5); fb += TAP(B, (uv - 0.5) * kb * k + 0.5);
            }
            c = mix(fa, fb, smoothstep(0.35, 0.65, t)) / 12.0;
        } else if (kind == 32) {            // пролёт; 0 внутрь, 1 наружу, +2 с отскоком
            float g = fract(o * 0.5) < 0.25 ? 1.0 : -1.0, u = t - 1.0, k = o > 1.5 ? 1.0 + 2.7 * u * u * u + 1.7 * u * u : e;
            float ka = exp(-g * e * 1.4), kb = exp(g * (1.0 - k) * 1.2);
            c = over(tap(B, (uv - 0.5) * kb + 0.5, w) * smoothstep(0.25, 0.75, t), tap(A, (uv - 0.5) * ka + 0.5, w) * (1.0 - smoothstep(0.1, 0.6, t)));
        } else if (kind == 33) {            // колесо обозрения
            float R = 4.2, g = d.x * 1.12, u = g * e, v = g * (e - 1.0);
            c = over(tap(B, (p - float2(sin(v) * R, R - cos(v) * R)) / size * 0.5 + 0.5, w), tap(A, (p - float2(sin(u) * R, R - cos(u) * R)) / size * 0.5 + 0.5, w));
        } else if (kind == 34) {            // конвейер
            float g = d.x * bump * 0.55, gap = 2.25 * asp;
            float3 T = float3(cos(g), 0.0, sin(g)) * asp;
            float4 h = sheet(p, float3(d.x * gap * e, 0.0, -bump * 1.1), T, Y), f = sheet(p, float3(d.x * gap * (e - 1.0), 0.0, -bump * 1.1), T, Y);
            c = both(tap3(A, h), h.z, tap3(B, f), f.z);
        } else { c = mix(a, b, e); }
        float4 base = float4(0.0, 0.0, 0.0, 1.0);
        if (live > 0.5) { base = mix(TAP(GA, uv), TAP(GB, uv), e); }
        return over(c, base);
    }

    // c: 0 ход, 1 плавный ход, 2 вид, 3-4 направление, 5 вариант, 6 пропорции, 7-8 размер, 9 отдельный фон
    fragment float4 transit_f(V in [[stage_in]], constant float *c [[buffer(0)]], TEX A [[texture(0)]], TEX B [[texture(1)]], TEX GA [[texture(2)]], TEX GB [[texture(3)]]) {
        float2 z = float2(c[7], c[8]);
        return float4(transit(A, B, GA, GB, in.pos.xy / z, c[0], c[1], int(c[2]), float2(c[3], c[4]), c[5], c[6], z, c[9]).rgb, 1.0);
    }
    """
}
