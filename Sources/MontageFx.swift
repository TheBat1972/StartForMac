import Foundation

// Эффекты кадра «Монтажа»: деформация, свет и вспышки, стили и помехи. Всё строится из фильтров ffmpeg;
// геометрия — в самом начале цепочки клипа, свет и стили — ветками, которые смешиваются с исходным кадром.

/// Готовые стили кадра («Стиль и помехи»)
enum MLook: Int, CaseIterable, Identifiable {
    case none, vhs, crt, scanlines, glitch, rgbSplit, chroma, noise, posterize, threshold, halftone, sketch, cartoon, oil, watercolor
    case emboss, edges, solarize, duoBlue, duoPurple, infrared, night, thermal, binoculars
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .none: return T("Без стиля")
        case .vhs: return T("VHS")
        case .crt: return T("Кинескоп (CRT)")
        case .scanlines: return T("Линии сканирования")
        case .glitch: return T("Цифровые помехи")
        case .rgbSplit: return T("Разделение RGB")
        case .chroma: return T("Хроматическая аберрация")
        case .noise: return T("Шум")
        case .posterize: return T("Постеризация")
        case .threshold: return T("Пороговая обработка")
        case .halftone: return T("Растр")
        case .sketch: return T("Рисунок карандашом")
        case .cartoon: return T("Мультяшный")
        case .oil: return T("Масляная живопись")
        case .watercolor: return T("Акварель")
        case .emboss: return T("Тиснение")
        case .edges: return T("Выделение контуров")
        case .solarize: return T("Соляризация")
        case .duoBlue: return T("Двухцветный: синий и оранжевый")
        case .duoPurple: return T("Двухцветный: фиолетовый и жёлтый")
        case .infrared: return T("Инфракрасный")
        case .night: return T("Ночное видение")
        case .thermal: return T("Тепловизор")
        case .binoculars: return T("Бинокль")
        }
    }
    static var groups: [(title: String, items: [MLook])] {
        [(T("Плёнка и помехи"), [.vhs, .crt, .glitch, .rgbSplit, .chroma, .noise]),
         (T("Рисунок и живопись"), [.sketch, .cartoon, .oil, .watercolor, .halftone, .emboss, .edges]),
         (T("Цвет и тон"), [.posterize, .threshold, .solarize, .duoBlue, .duoPurple]),
         (T("Приборы"), [.infrared, .night, .thermal, .binoculars])]
    }
}

enum MFx {
    /// Деформация кадра. Каждый шаг — готовые карты «откуда брать пиксель» и фильтр remap: он работает на порядок быстрее формул для каждого пикселя.
    /// Неподвижные карты (линза, закрутка, зеркало, перспектива…) считаются один раз на одном кадре и повторяются; рябь и волна меняются во времени,
    /// их карты считаются на кадре вчетверо меньше и растягиваются. Порядок: зеркало, калейдоскоп, полярные координаты, объектив, закрутка, рябь, волна, перспектива
    static func geometryLines(_ k: MColorAdj, tag: String, inL: String, outL: String, n: (Double) -> String, alpha: Bool = false) -> [String] {
        var st: [(x: String, y: String, dyn: Bool)] = []
        let dx = "(X-W/2)", dy = "(Y-H/2)"
        let rr = "(hypot(\(dx),\(dy))/(hypot(W,H)/2))"
        switch k.mirrorMode {
        case 1: st.append(("if(gt(X,W/2),W-1-X,X)", "Y", false))
        case 2: st.append(("if(lt(X,W/2),W-1-X,X)", "Y", false))
        case 3: st.append(("X", "if(gt(Y,H/2),H-1-Y,Y)", false))
        case 4: st.append(("X", "if(lt(Y,H/2),H-1-Y,Y)", false))
        default: break
        }
        if k.kaleido > 0.01 {
            let cnt = 3 + Int((k.kaleido * 9).rounded())
            let sec = "(2*PI/\(cnt))"
            let ang = "abs(mod(atan2(\(dy),\(dx))+PI,\(sec))-\(sec)/2)"
            let rad = "hypot(\(dx),\(dy))"
            st.append(("W/2+\(rad)*cos(\(ang))", "H/2+\(rad)*sin(\(ang))", false))
        }
        if k.polar {
            st.append(("(atan2(\(dy),\(dx))+PI)/(2*PI)*W", "hypot(\(dx),\(dy))/(H/2)*H", false))
        }
        // искажение объектива: точка берётся с радиуса r·(1 + a·r² + b·r⁴); всё делится на самый большой радиус выборки,
        // поэтому углы кадра остаются углами — кадр всегда заполнен, без чёрных краёв и без выборки из-за края.
        // Слишком сильная пара значений, при которой картинка «складывалась» бы у краёв, плавно ослабляется
        if k.hasLens {
            var a = k.lensK1 * 0.5, b = k.lensK2 * 0.35
            func minSlope(_ a: Double, _ b: Double) -> Double { stride(from: 0.0, through: 1.0, by: 0.01).map { 1 + 3 * a * $0 * $0 + 5 * b * pow($0, 4) }.min() ?? 1 }
            var guardN = 0
            while minSlope(a, b) < 0.15 && guardN < 40 { a *= 0.9; b *= 0.9; guardN += 1 }
            let mx = stride(from: 0.0, through: 1.0, by: 0.01).map { $0 * (1 + a * $0 * $0 + b * pow($0, 4)) }.max() ?? 1
            let fct = "((1+\(n(a))*\(rr)*\(rr)+\(n(b))*pow(\(rr),4))/\(n(max(0.05, mx))))"
            st.append(("W/2+\(dx)*\(fct)", "H/2+\(dy)*\(fct)", false))
        }
        // выпуклость (+) и вогнутость (−): круг по короткой стороне кадра, за ним картинка не трогается; брать пиксели из-за края кадра
        // не приходится, поэтому краевых полос нет
        if abs(k.bulge) > 0.01 {
            let rs = "(hypot(\(dx),\(dy))/(min(W,H)/2))"
            let fct = "(1-\(n(k.bulge))*0.55*max(0,1-\(rs)*\(rs)))"
            st.append(("W/2+\(dx)*\(fct)", "H/2+\(dy)*\(fct)", false))
        }
        // рыбий глаз: середина выпукло увеличена, к краям сжимается; углы кадра остаются углами (без полос по краям)
        if k.fisheye > 0.01 {
            let a = n(k.fisheye * 0.9)
            let fct = "((1+\(a)*\(rr)*\(rr))/(1+\(a)))"
            st.append(("W/2+\(dx)*\(fct)", "H/2+\(dy)*\(fct)", false))
        }
        if abs(k.twirl) > 0.01 {
            let th = "(\(n(k.twirl))*PI*1.5*pow(max(0,1-\(rr)),2))"
            st.append(("W/2+\(dx)*cos(\(th))-\(dy)*sin(\(th))", "H/2+\(dx)*sin(\(th))+\(dy)*cos(\(th))", false))
        }
        if k.ripple > 0.01 {
            let g = "(1+\(n(k.ripple))*0.05*sin(2*PI*hypot(\(dx),\(dy))/(H/8)-T*6))"
            st.append(("W/2+\(dx)*\(g)", "H/2+\(dy)*\(g)", true))
        }
        if k.wave > 0.01 {
            st.append(("X+\(n(k.wave))*W*0.03*sin(Y/(H/12)+T*4)", "Y+\(n(k.wave))*W*0.015*sin(X/(W/10)+T*3)", true))
        }
        // перспектива: один край кадра остаётся как есть, к другому картинка плавно увеличивается (как наклон камеры);
        // за край кадра выборка не выходит, поэтому по краям нет растянутых полос
        if abs(k.keyH) > 0.005 {
            let a = n(abs(k.keyH) * 0.5)
            let u = k.keyH > 0 ? "(1-\(dx)/(W/2))/2" : "(1+\(dx)/(W/2))/2"        // 0 у края, который не меняется, 1 у противоположного
            st.append(("X", "H/2+\(dy)*(1-\(a)*\(u))", false))
        }
        if abs(k.keyV) > 0.005 {
            let a = n(abs(k.keyV) * 0.5)
            let u = k.keyV > 0 ? "(1-\(dy)/(H/2))/2" : "(1+\(dy)/(H/2))/2"
            st.append(("W/2+\(dx)*(1-\(a)*\(u))", "Y", false))
        }
        if st.isEmpty { return ["[\(inL)]null[\(outL)]"] }
        // формула для карты вчетверо меньше кадра: координаты и размеры в ней пересчитываются в полные
        func full(_ e: String) -> String {
            e.replacingOccurrences(of: "X", with: "(X*4)").replacingOccurrences(of: "Y", with: "(Y*4)")
                .replacingOccurrences(of: "W", with: "(W*4)").replacingOccurrences(of: "H", with: "(H*4)")
        }
        var lines: [String] = []
        var cur = inL
        for (i, s) in st.enumerated() {
            let nxt = i == st.count - 1 ? outL : "\(tag)n\(i)"
            let p = "\(tag)\(i)"
            lines.append("[\(cur)]format=\(alpha ? "gbrap" : "gbrp"),split=3[\(p)a][\(p)b][\(p)c]")
            if s.dyn {
                lines.append("[\(p)b]scale=iw/4:ih/4,format=gray16le,geq=lum='clip(\(full(s.x)),0,W*4-1)'[\(p)xs]")
                lines.append("[\(p)c]scale=iw/4:ih/4,format=gray16le,geq=lum='clip(\(full(s.y)),0,H*4-1)'[\(p)ys]")
                lines.append("[\(p)xs][\(p)a]scale2ref[\(p)xf][\(p)a2]")
                lines.append("[\(p)ys][\(p)a2]scale2ref[\(p)yf][\(p)a3]")
                lines.append("[\(p)a3][\(p)xf][\(p)yf]remap[\(nxt)]")
            } else {
                lines.append("[\(p)b]trim=end_frame=1,format=gray16le,geq=lum='clip(\(s.x),0,W-1)',loop=loop=-1:size=1,setpts=N/FRAME_RATE/TB[\(p)x]")
                lines.append("[\(p)c]trim=end_frame=1,format=gray16le,geq=lum='clip(\(s.y),0,H-1)',loop=loop=-1:size=1,setpts=N/FRAME_RATE/TB[\(p)y]")
                lines.append("[\(p)a][\(p)x][\(p)y]remap[\(nxt)]")
            }
            cur = nxt
        }
        return lines
    }

    /// Вспышки и стробоскоп: меняют яркость по времени клипа
    static func timing(_ k: MColorAdj, n: (Double) -> String) -> [String] {
        var f: [String] = []
        if k.flash > 0.01 {
            let every = n(max(0.2, k.flashEvery))
            f.append("eq=brightness='\(n(k.flash * 0.9))*pow(max(0,1-mod(t,\(every))/0.2),2)':eval=frame")
        }
        if k.strobe > 0.01 {
            let p = n(max(0.06, 0.4 * (1 - k.strobe * 0.8)))
            f.append("eq=brightness='-1*lt(mod(t,\(p)),\(p)*0.35)':eval=frame")
        }
        return f
    }

    /// Свет: ветки цепочки (имя, фильтры, непрозрачность), которые накладываются на кадр режимом «экран»
    static func lightBranches(_ k: MColorAdj, kw: Double, n: (Double) -> String) -> [(name: String, chain: String, opacity: Double, low: Int)] {
        // low — во сколько раз уменьшается кадр на время расчёта ветки (0 — без уменьшения): мягкие эффекты на малом кадре в разы быстрее
        var br: [(name: String, chain: String, opacity: Double, low: Int)] = []
        if k.bloom > 0.01 {
            br.append(("bl", "format=gbrap,curves=all='0/0 0.25/0 1/1',gblur=sigma=\(n((30 + k.bloom * 80) * kw / 2)):steps=3", min(1, k.bloom * 1.8), 2))
        }
        if k.anamorphic > 0.01 {
            br.append(("an", "format=gbrap,curves=all='0/0 0.7/0 1/1',gblur=sigma=\(n((80 + k.anamorphic * 240) * kw / 2)):sigmaV=0.8:steps=2,colorchannelmixer=rr=0.55:gg=0.75:bb=1.2", min(1, k.anamorphic * 2), 2))
        }
        if k.rays > 0.01 {
            // лучи от точки над центром кадра: восемь шагов размытия к источнику
            func tap(_ ch: String) -> String {
                let s = (1...8).map { "\(ch)(X+(W/2-X)*\(n(Double($0) * 0.045)),Y+(H*0.4-Y)*\(n(Double($0) * 0.045)))" }.joined(separator: "+")
                return "(\(s))/8"
            }
            br.append(("ry", "format=gbrap,curves=all='0/0 0.5/0 1/1',geq=r='\(tap("r"))':g='\(tap("g"))':b='\(tap("b"))':a=255", min(1, k.rays * 1.6), 8))
        }
        if k.flare > 0.01 {
            // блик в верхнем левом углу и «призраки» вдоль линии через центр кадра; от кадра не зависит, поэтому считается один раз и повторяется
            let lx = "(W*0.2)", ly = "(H*0.25)"
            var g = "(exp(-pow(hypot(X-\(lx),Y-\(ly))/(H*0.1),2))+0.5*exp(-pow(abs(Y-\(ly))/(H*0.008),2))*exp(-abs(X-\(lx))/(W*0.35))"
            for s in [0.5, 1.1, 1.5, 1.9] {
                let px = "(\(lx)+(W/2-\(lx))*\(n(s)))", py = "(\(ly)+(H/2-\(ly))*\(n(s)))"
                g += "+0.35*exp(-pow(hypot(X-\(px),Y-\(py))/(H*0.1),2))"
            }
            g += ")"
            br.append(("fl", "format=gbrap,trim=end_frame=1,geq=r='min(255,255*\(g))':g='min(255,217*\(g))':b='min(255,153*\(g))':a=255,loop=loop=-1:size=1,setpts=N/FRAME_RATE/TB", min(1, k.flare * 1.8), 0))
        }
        if k.neon > 0.01 {
            br.append(("ne", "format=gbrp,edgedetect=low=0.03:high=0.12:mode=colormix,eq=saturation=3,lutrgb=r='clip(val*3.5,0,255)':g='clip(val*3.5,0,255)':b='clip(val*3.5,0,255)',gblur=sigma=\(n((1 + k.neon * 4) * kw)):steps=2,format=gbrap", min(1, k.neon * 2.5), 2))
        }
        return br
    }

    /// Гало: красно-оранжевое свечение вокруг светов, ветка для режима «экран»
    static func halationBranch(_ k: MColorAdj, kw: Double, n: (Double) -> String) -> (name: String, chain: String, opacity: Double, low: Int) {
        ("h", "format=gbrap,curves=all='0/0 0.68/0 1/1',colorchannelmixer=rr=0.7:rg=0.7:rb=0.7:gr=0.2:gg=0.2:gb=0.2:br=0:bg=0:bb=0,gblur=sigma=\(n((14 + k.halation * 30) * kw / 2)):steps=2", min(1, k.halation), 2)
    }

    /// Накладывает ветки света на кадр режимом «экран»: вход inL, выход outL
    static func screenLines(_ branches: [(name: String, chain: String, opacity: Double, low: Int)], tag: String, inL: String, outL: String, n: (Double) -> String) -> [String] {
        let lows = branches.filter { $0.low > 0 }.count
        var lines = ["[\(inL)]format=gbrap,split=\(branches.count + 1 + lows)[\(tag)x]" + branches.map { "[\(tag)\($0.name)0]" }.joined() + branches.filter { $0.low > 0 }.map { "[\(tag)\($0.name)r]" }.joined()]
        var curL = "\(tag)x"
        for (i, b) in branches.enumerated() {
            if b.low > 0 {
                // ветка считается на уменьшенном кадре и возвращается к размеру кадра (scale2ref — безопасно для нечётных размеров)
                lines.append("[\(tag)\(b.name)0]scale=iw/\(b.low):ih/\(b.low),\(b.chain)[\(tag)\(b.name)s]")
                lines.append("[\(tag)\(b.name)s][\(tag)\(b.name)r]scale2ref=flags=bilinear[\(tag)\(b.name)1][\(tag)\(b.name)q]")
                lines.append("[\(tag)\(b.name)q]nullsink")
            } else {
                lines.append("[\(tag)\(b.name)0]\(b.chain)[\(tag)\(b.name)1]")
            }
            let o = i == branches.count - 1 ? outL : "\(tag)m\(i)"
            lines.append("[\(curL)][\(tag)\(b.name)1]blend=all_mode=screen:all_opacity=\(n(b.opacity)):c3_expr=A:shortest=1[\(o)]")
            curL = o
        }
        return lines
    }

    /// Стиль: цепочка с входом inL и выходом outL; стиль смешивается с исходным кадром по «Силе»
    static func lookLines(_ k: MColorAdj, tag: String, inL: String, outL: String, kw: Double, n: (Double) -> String, hasMedian: Bool) -> [String] {
        guard let look = MLook(rawValue: k.look), look != .none else { return ["[\(inL)]null[\(outL)]"] }
        let a = n(min(1, max(0, k.lookAmount)))
        let s = max(2, Int((5 * kw).rounded()))
        // ВАЖНО: в blend первым идёт стиль (верхний слой), вторым — исходный кадр: «normal» с непрозрачностью смешивает верхний слой с нижним
        func post(_ chain: String) -> [String] {
            ["[\(inL)]format=gbrap,split[\(tag)o][\(tag)p]",
             "[\(tag)p]\(chain),format=gbrap[\(tag)e]",
             "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        }
        func lv(_ nn: Int) -> String { "trunc(val/maxval*\(nn))/\(nn - 1)*maxval" }
        switch look {
        case .vhs:
            return post("format=gbrp,rgbashift=rh=-\(s):bh=\(s),gblur=sigma=\(n(1.2 * kw)):sigmaV=0.3,noise=alls=18:allf=t,eq=saturation=1.3:contrast=1.05")
        case .crt:
            // полосы строк считаются один раз на одном кадре и повторяются (по номеру строки, не по синусу)
            let pitch = max(1, Int((2 * kw).rounded()))
            return ["[\(inL)]format=gbrap,split=3[\(tag)o][\(tag)a0][\(tag)b]",
                    "[\(tag)a0]format=gbrp[\(tag)a]",
                    "[\(tag)b]trim=end_frame=1,format=gray,geq=lum='255*(1-0.3*mod(floor(Y/\(pitch)),2))',format=gbrp,loop=loop=-1:size=1,setpts=N/FRAME_RATE/TB[\(tag)m]",
                    "[\(tag)a][\(tag)m]blend=all_mode=multiply:shortest=1,gblur=sigma=\(n(0.6 * kw)),vignette=PI/4,format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .scanlines:
            let pitch = max(1, Int((2 * kw).rounded()))
            return post("format=yuv420p,geq=lum='lum(X,Y)*(1-0.55*mod(floor(Y/\(pitch)),2))':cb='cb(X,Y)':cr='cr(X,Y)'")
        case .glitch:
            // сдвиги полос: карты переноса считаются на кадре вчетверо меньше, сам перенос — быстрым remap
            let h = "mod(sin(floor(Y/(H/24))*12.9898+floor(T*10)*78.233)*43758.5453,1)"
            return ["[\(inL)]format=gbrap,split=2[\(tag)o][\(tag)p]",
                    "[\(tag)p]format=gbrp,split=3[\(tag)a][\(tag)b][\(tag)c]",
                    "[\(tag)b]scale=iw/4:ih/4,format=gray16le,geq=lum='clip(X*4+W*4/16*gt(\(h),0.88),0,W*4-1)'[\(tag)xs]",
                    "[\(tag)c]scale=iw/4:ih/4,format=gray16le,geq=lum='clip(Y*4,0,H*4-1)'[\(tag)ys]",
                    "[\(tag)xs][\(tag)a]scale2ref[\(tag)xf][\(tag)a2]",
                    "[\(tag)ys][\(tag)a2]scale2ref[\(tag)yf][\(tag)a3]",
                    "[\(tag)a3][\(tag)xf][\(tag)yf]remap,rgbashift=rh=-\(s):bh=\(s),format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .rgbSplit:
            return post("format=gbrp,rgbashift=rh=-\(s * 2):bh=\(s * 2)")
        case .chroma:
            // цветные каймы: красный и синий слои чуть искажаются линзой в разные стороны (встроенные фильтры)
            let k1 = n(0.008)
            return ["[\(inL)]format=gbrap,split=2[\(tag)o][\(tag)p]",
                    "[\(tag)p]format=gbrp,extractplanes=r+g+b[\(tag)r][\(tag)g][\(tag)b]",
                    "[\(tag)r]lenscorrection=k1=\(k1):k2=0[\(tag)r2]",
                    "[\(tag)b]lenscorrection=k1=-\(k1):k2=0[\(tag)b2]",
                    "[\(tag)g][\(tag)b2][\(tag)r2]mergeplanes=0x001020:gbrp,format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .noise:
            return post("noise=alls=45:allf=t+u")
        case .posterize:
            return post("lutrgb=r='\(lv(5))':g='\(lv(5))':b='\(lv(5))'")
        case .threshold:
            return post("format=yuv420p,lutyuv=y='if(gt(val,128),255,0)':u=128:v=128")
        case .halftone:
            // узор считается один раз на одном кадре; яркость сравнивается с ним встроенным смешиванием
            let fr = n(0.5 / max(0.5, kw))
            return ["[\(inL)]format=gbrap,split=3[\(tag)o][\(tag)l0][\(tag)pp]",
                    "[\(tag)l0]format=gray[\(tag)l]",
                    "[\(tag)pp]trim=end_frame=1,format=gray,geq=lum='255*(0.5+0.45*sin((X+Y)*\(fr))*sin((X-Y)*\(fr)))',loop=loop=-1:size=1,setpts=N/FRAME_RATE/TB[\(tag)pat]",
                    "[\(tag)l][\(tag)pat]blend=all_expr='if(gt(A,B),255,0)':shortest=1,format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .sketch:
            return post("format=gray,edgedetect=low=0.08:high=0.2:mode=wires,negate")
        case .cartoon:
            return ["[\(inL)]format=gbrap,split=3[\(tag)o][\(tag)p][\(tag)q]",
                    "[\(tag)p]format=gbrp,lutrgb=r='\(lv(6))':g='\(lv(6))':b='\(lv(6))',eq=saturation=1.4,format=gbrp[\(tag)pp]",
                    "[\(tag)q]format=gray,edgedetect=low=0.1:high=0.25:mode=wires,negate,format=gbrp[\(tag)ee]",
                    "[\(tag)pp][\(tag)ee]blend=all_mode=multiply,format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .oil:
            // «масло»: краевосохраняющее сглаживание на кадре вдвое меньше — ровные мазки, но границы остаются чёткими; затем сочный цвет и резкость
            return ["[\(inL)]format=gbrap,split=3[\(tag)o][\(tag)p][\(tag)b]",
                    "[\(tag)p]format=gbrp[\(tag)a]",
                    "[\(tag)b]format=gbrp,scale=iw/2:ih/2,bilateral=sigmaS=6:sigmaR=0.15,bilateral=sigmaS=6:sigmaR=0.15,bilateral=sigmaS=6:sigmaR=0.15[\(tag)s]",
                    "[\(tag)s][\(tag)a]scale2ref=flags=bicubic[\(tag)big][\(tag)r]",
                    "[\(tag)r]nullsink",
                    "[\(tag)big]eq=saturation=1.25:contrast=1.08,unsharp=5:5:1.2,format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .watercolor:
            // «акварель»: плоские заливки с сохранёнными контурами, мягкая постеризация, выцветшие тона и зерно бумаги
            return ["[\(inL)]format=gbrap,split=3[\(tag)o][\(tag)p][\(tag)b]",
                    "[\(tag)p]format=gbrp[\(tag)a]",
                    "[\(tag)b]format=gbrp,scale=iw/2:ih/2,bilateral=sigmaS=6:sigmaR=0.2,bilateral=sigmaS=6:sigmaR=0.2[\(tag)s]",
                    "[\(tag)s][\(tag)a]scale2ref=flags=bicubic[\(tag)big][\(tag)r]",
                    "[\(tag)r]nullsink",
                    "[\(tag)big]lutrgb=r='\(lv(24))':g='\(lv(24))':b='\(lv(24))',eq=saturation=0.8:brightness=0.04:contrast=0.95,unsharp=5:5:1.0,noise=alls=8:allf=u,format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)o]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .emboss:
            let m = "-2 -1 0 -1 1 1 0 1 2"
            return post("format=gray,convolution='\(m):\(m):\(m):\(m)':0bias=128")
        case .edges:
            return post("format=gray,edgedetect=low=0.08:high=0.2")
        case .solarize:
            let sol = "if(lt(val,140),val*255/140,(255-val)*255/115)"
            return post("format=gbrp,lutrgb=r='\(sol)':g='\(sol)':b='\(sol)'")
        case .duoBlue:
            return post("format=gray,format=gbrp,curves=r='0/0.05 1/1':g='0/0.05 1/0.65':b='0/0.35 1/0.2'")
        case .duoPurple:
            return post("format=gray,format=gbrp,curves=r='0/0.25 1/1':g='0/0.05 1/0.85':b='0/0.4 1/0.1'")
        case .infrared:
            return post("format=gbrp,colorchannelmixer=.2:.8:0:0:.2:.8:0:0:.2:.8:0,eq=contrast=1.2")
        case .night:
            return post("format=gbrp,colorchannelmixer=rr=0:rg=0:rb=0:gr=0.3:gg=0.59:gb=0.11:br=0:bg=0:bb=0,eq=brightness=0.1:contrast=1.3,noise=alls=20:allf=t,format=yuv420p,vignette=PI/4")
        case .thermal:
            // яркость → палитра: чёрный, синий, фиолетовый, красный, оранжевый, жёлтый, белый
            return post("format=gray,eq=contrast=1.25,format=gbrp,curves=r='0/0 0.2/0 0.35/0.5 0.55/0.9 0.75/1 1/1':g='0/0 0.35/0 0.55/0.12 0.75/0.63 0.9/1 1/1':b='0/0 0.2/0.5 0.35/0.5 0.55/0.12 0.75/0 0.9/0.25 1/1':interp=pchip")
        case .binoculars:
            // два круглых поля зрения с мягким краем (перемычка сверху и снизу), вокруг чёрное; тонкая серая сетка: шкала по горизонтали, перекрестие,
            // уголки, стрелки, боковые риски и линейка снизу. Всё нарисовано формулой один раз на одном кадре и повторяется на весь клип
            let mk = "max(clip(((0.49*(min(H,W/1.76)))-hypot(X-(W/2+(-(0.38*(min(H,W/1.76))))),(Y-H/2)))/(0.02*(min(H,W/1.76))),0,1),clip(((0.49*(min(H,W/1.76)))-hypot(X-(W/2+((0.38*(min(H,W/1.76))))),(Y-H/2)))/(0.02*(min(H,W/1.76))),0,1))"
            let ln = "min(1,clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(abs(mod(abs((X-W/2))+(0.1*(min(H,W/1.76)))/2,(0.1*(min(H,W/1.76))))-(0.1*(min(H,W/1.76)))/2)),0,1)*lt(abs((Y-H/2)),(0.022*(min(H,W/1.76))))*gt(abs((X-W/2)),(0.05*(min(H,W/1.76))))*lt(abs((X-W/2)),(0.62*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(abs(mod(abs((X-W/2))+(0.1*(min(H,W/1.76)))/4,(0.1*(min(H,W/1.76)))/2)-(0.1*(min(H,W/1.76)))/4)),0,1)*lt(abs((Y-H/2)),(0.009*(min(H,W/1.76))))*gt(abs((X-W/2)),(0.05*(min(H,W/1.76))))*lt(abs((X-W/2)),(0.62*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs((Y-H/2)),0,1)*gt(abs((X-W/2)),(0.012*(min(H,W/1.76))))*lt(abs((X-W/2)),(0.035*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs((X-W/2)),0,1)*gt(abs((Y-H/2)),(0.012*(min(H,W/1.76))))*lt(abs((Y-H/2)),(0.035*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(abs((Y-H/2))-(0.21*(min(H,W/1.76)))),0,1)*gt(abs((X-W/2)),(0.252*(min(H,W/1.76))))*lt(abs((X-W/2)),(0.297*(min(H,W/1.76)))+max(1,(min(H,W/1.76))*0.0016))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(abs((X-W/2))-(0.297*(min(H,W/1.76)))),0,1)*gt(abs((Y-H/2)),(0.165*(min(H,W/1.76))))*lt(abs((Y-H/2)),(0.21*(min(H,W/1.76)))+max(1,(min(H,W/1.76))*0.0016))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(((Y-H/2)+(0.19*(min(H,W/1.76)))+abs((X-W/2)))*0.7071),0,1)*lt(abs((X-W/2)),(0.02*(min(H,W/1.76))))*lt((Y-H/2),0)+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(((Y-H/2)-(0.225*(min(H,W/1.76)))-abs((X-W/2)))*0.7071),0,1)*lt(abs((X-W/2)),(0.02*(min(H,W/1.76))))*gt((Y-H/2),0)+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(((Y-H/2)-(0.23800000000000002*(min(H,W/1.76)))-abs((X-W/2)))*0.7071),0,1)*lt(abs((X-W/2)),(0.02*(min(H,W/1.76))))*gt((Y-H/2),0)+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(((Y-H/2)-(0.251*(min(H,W/1.76)))-abs((X-W/2)))*0.7071),0,1)*lt(abs((X-W/2)),(0.02*(min(H,W/1.76))))*gt((Y-H/2),0)+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(abs(mod((Y-H/2)+(0.0325*(min(H,W/1.76)))/2,(0.0325*(min(H,W/1.76))))-(0.0325*(min(H,W/1.76)))/2)),0,1)*lt(abs((Y-H/2)),(0.215*(min(H,W/1.76))))*gt((X-W/2),(0.75*(min(H,W/1.76))))*lt((X-W/2),(0.79*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(abs(mod((Y-H/2)+(0.0325*(min(H,W/1.76)))/2,(0.0325*(min(H,W/1.76))))-(0.0325*(min(H,W/1.76)))/2)),0,1)*lt(abs((Y-H/2)),(0.215*(min(H,W/1.76))))*lt((X-W/2),-(0.75*(min(H,W/1.76))))*gt((X-W/2),-(0.79*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs((Y-H/2)),0,1)*gt(abs((X-W/2)),(0.8*(min(H,W/1.76))))*lt(abs((X-W/2)),(0.845*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs((Y-H/2)-(0.16*(min(H,W/1.76)))),0,1)*lt(abs((X-W/2)),(0.175*(min(H,W/1.76))))+clip(max(1,(min(H,W/1.76))*0.0016)/2+0.5-abs(abs(mod(abs((X-W/2))+(0.0175*(min(H,W/1.76)))/2,(0.0175*(min(H,W/1.76))))-(0.0175*(min(H,W/1.76)))/2)),0,1)*gt((Y-H/2),(0.16*(min(H,W/1.76))))*lt((Y-H/2),(0.16*(min(H,W/1.76)))+((0.008*(min(H,W/1.76)))+(0.008*(min(H,W/1.76)))*eq(mod(round(abs((X-W/2))/(0.0175*(min(H,W/1.76)))),5),0)+(0.01*(min(H,W/1.76)))*lt(abs((X-W/2)),(0.0175*(min(H,W/1.76)))/2)))*lt(abs((X-W/2)),(0.18*(min(H,W/1.76)))))"
            let at = "max(1-\(mk),\(ln))"
            let g = "geq=r='200*\(ln)/max(\(at),0.001)':g='200*\(ln)/max(\(at),0.001)':b='200*\(ln)/max(\(at),0.001)':a='255*\(at)'"
            return ["[\(inL)]format=gbrap,split=3[\(tag)o][\(tag)p][\(tag)q]",
                    "[\(tag)p]trim=end_frame=1,\(g),loop=loop=-1:size=1,setpts=N/FRAME_RATE/TB[\(tag)ov]",
                    "[\(tag)o][\(tag)ov]overlay=shortest=1:format=auto,format=gbrap[\(tag)e]",
                    "[\(tag)e][\(tag)q]blend=all_mode=normal:all_opacity=\(a):c3_expr=B[\(outL)]"]
        case .none:
            return ["[\(inL)]null[\(outL)]"]
        }
    }
}
