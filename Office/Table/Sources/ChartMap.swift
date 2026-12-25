// Картограмма: страны и регионы красятся по числам из таблицы. Контуры — общественные данные Natural Earth, загружаются один раз.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class Atlas: ObservableObject {
    static let shared = Atlas()
    struct Place { var title: String, names: [String], country: String, rings: [[Double]] }     // rings: долгота, широта, долгота, широта…
    enum Phase: Equatable { case empty, loading, ready, failed(String) }
    @Published private(set) var phase = Phase.empty
    private(set) var layers: [String: [Place]] = [:]
    private var keys: [String: [String: Int]] = [:]
    private var shapes: [String: [CGPath]] = [:]
    static let world = "world", regions = "regions"

    private static var folder: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Table/Maps", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static func file(_ layer: String) -> URL { folder.appendingPathComponent(layer + ".json") }
    private static let base = ["https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/", "https://github.com/nvkelso/natural-earth-vector/raw/master/geojson/"]
    private init() {
        for l in [Atlas.world, Atlas.regions] {
            guard let d = try? Data(contentsOf: Atlas.file(l)), let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { continue }
            put(l, a.map { q in Place(title: q["t"] as? String ?? "", names: q["n"] as? [String] ?? [], country: q["c"] as? String ?? "", rings: (q["r"] as? [[NSNumber]] ?? []).map { $0.map { $0.doubleValue } }) })
        }
        if !layers.isEmpty { phase = .ready }
    }
    private func put(_ layer: String, _ l: [Place]) {
        layers[layer] = l; shapes = [:]
        var k: [String: Int] = [:]
        for (i, p) in l.enumerated() { for n in p.names { let w = Atlas.plain(n); if w.count > 1, k[w] == nil { k[w] = i } } }
        keys[layer] = k
    }

    // MARK: Загрузка

    /// Спрашивает один раз, когда карта впервые понадобилась
    func ask() {
        guard layers.isEmpty, phase != .loading else { return }
        let a = NSAlert()
        a.messageText = T("Загрузить контуры стран и регионов?")
        a.informativeText = T("Картам нужны очертания. Они берутся с сайта GitHub, из открытого набора Natural Earth, обычно несколько мегабайт. Загрузка нужна один раз, потом карты работают без интернета. Ваши данные никуда не передаются.")
        a.addButton(withTitle: T("Загрузить")); a.addButton(withTitle: T("Из файла…")); a.addButton(withTitle: T("Отмена"))
        switch a.runModal() {
        case .alertFirstButtonReturn: load()
        case .alertSecondButtonReturn: open()
        default: break
        }
    }
    func load() {
        guard phase != .loading else { return }
        phase = .loading
        Task { @MainActor in
            do {
                let w = try await Atlas.fetch("ne_50m_admin_0_countries.geojson")
                store(Atlas.world, w)
                var r = try await Atlas.fetch("ne_50m_admin_1_states_provinces.geojson")
                // В кратком наборе регионов России может не быть: тогда берётся подробный
                if r.filter({ $0.country == "RUS" }).count < 60 { r = try await Atlas.fetch("ne_10m_admin_1_states_provinces.geojson") }
                store(Atlas.regions, r)
                phase = .ready
            } catch { phase = layers.isEmpty ? .failed(error.localizedDescription) : .ready }
            Atlas.redraw()
        }
    }
    private static func fetch(_ name: String) async throws -> [Place] {
        var last: Error = FileError(T("Не удалось загрузить контуры"))
        for b in base {
            guard let u = URL(string: b + name) else { continue }
            do {
                let (d, r) = try await URLSession.shared.data(from: u)
                if let h = r as? HTTPURLResponse, h.statusCode != 200 { last = FileError(Tf("Сервер ответил: %@", String(h.statusCode))); continue }
                return try await Task.detached(priority: .userInitiated) { try Atlas.parse(d) }.value
            } catch { last = error }
        }
        throw last
    }
    /// Свои контуры в формате GeoJSON
    func open() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json] + (UTType(filenameExtension: "geojson").map { [$0] } ?? [])
        p.message = T("Выберите файл GeoJSON с контурами")
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            let l = try Atlas.parse(Data(contentsOf: u))
            // Страны — если это весь мир, иначе регионы
            store(l.count > 120 && l.allSatisfy { $0.country.isEmpty } ? Atlas.world : Atlas.regions, l)
            phase = .ready
        } catch { phase = layers.isEmpty ? .failed(error.localizedDescription) : .ready; NSSound.beep() }
        Atlas.redraw()
    }
    private func store(_ layer: String, _ l: [Place]) {
        put(layer, l)
        let a: [[String: Any]] = l.map { ["t": $0.title, "n": $0.names, "c": $0.country, "r": $0.rings] }
        if let d = try? JSONSerialization.data(withJSONObject: a) { try? d.write(to: Atlas.file(layer), options: .atomic) }
    }
    private static func redraw() {
        func visit(_ v: NSView) { if v is GridView { v.needsDisplay = true }; v.subviews.forEach(visit) }
        for w in NSApp.windows { if let v = w.contentView { visit(v) } }
    }
    static func parse(_ d: Data) throws -> [Place] {
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any], let l = o["features"] as? [[String: Any]] else { throw FileError(T("В файле нет контуров GeoJSON")) }
        let exact: Set<String> = ["iso_a2", "iso_a3", "iso_a2_eh", "iso_a3_eh", "iso_3166_2", "formal_en", "title", "full_name", "abbrev", "admin_name", "shapename"]
        var out: [Place] = []
        for f in l {
            guard let g = f["geometry"] as? [String: Any], let kind = g["type"] as? String else { continue }
            var p: [String: String] = [:]
            for (k, v) in f["properties"] as? [String: Any] ?? [:] { if let s = v as? String, !s.isEmpty, s != "-99" { p[k.lowercased()] = s } }
            let part = p["iso_3166_2"] != nil
            var names: [String] = []
            for k in p.keys.sorted() where k.hasPrefix("name") || exact.contains(k) { names += (p[k] ?? "").components(separatedBy: "|") }
            guard !names.isEmpty else { continue }
            var rings: [[Double]] = []
            /// Лишние точки убираются: на экране разницы нет, а рисуется быстрее
            func add(_ r: [Any]) {
                var q: [Double] = []
                for x in r { guard let c = x as? [NSNumber], c.count > 1 else { continue }; let a = c[0].doubleValue, b = c[1].doubleValue; if q.count >= 2, abs(a - q[q.count - 2]) < 0.035, abs(b - q[q.count - 1]) < 0.035 { continue }; q.append((a * 1000).rounded() / 1000); q.append((b * 1000).rounded() / 1000) }
                if q.count >= 6 { rings.append(q) }
            }
            let c = g["coordinates"] as? [Any] ?? []
            if kind == "Polygon" { for r in c { if let q = r as? [Any] { add(q) } } } else if kind == "MultiPolygon" { for s in c { for r in s as? [Any] ?? [] { if let q = r as? [Any] { add(q) } } } }
            if rings.isEmpty { continue }
            out.append(Place(title: p["name_ru"] ?? p["name"] ?? names[0], names: names, country: part ? p["adm0_a3"] ?? "" : "", rings: rings))
        }
        if out.isEmpty { throw FileError(T("В файле нет контуров GeoJSON")) }
        return out
    }

    // MARK: Названия

    private static let noise: Set<String> = ["республика", "респ", "область", "обл", "край", "автономный", "автономная", "округ", "ао", "г", "город", "of", "the", "republic", "oblast", "krai"]
    /// Разные имена одного места
    private static let twins: [[String]] = [["санкт петербург", "спб", "питер", "петербург"], ["ханты мансийский югра", "ханты мансийский", "хмао", "хмао югра", "югра"], ["ямало ненецкий", "янао", "ямал"], ["саха якутия", "саха", "якутия"], ["чеченская", "чечня"], ["чувашская", "чувашия", "чувашская чувашия"], ["удмуртская", "удмуртия"], ["кабардино балкария", "кабардино балкарская", "кбр"], ["карачаево черкесия", "карачаево черкесская", "кчр"], ["северная осетия алания", "северная осетия"], ["кемеровская", "кемеровская кузбасс", "кузбасс"], ["московская", "подмосковье"], ["еврейская", "еао"], ["адыгея", "адыгея адыгея"], ["татарстан", "татарстан татарстан"],
        ["россия", "рф", "российская федерация"], ["белоруссия", "беларусь"], ["сша", "соединенные штаты", "соединенные штаты америки", "америка"], ["великобритания", "соединенное королевство", "англия"], ["китайская народная", "китай", "кнр"], ["объединенные арабские эмираты", "оаэ"], ["южно африканская", "юар"], ["киргизия", "кыргызстан"], ["молдавия", "молдова"], ["южная корея", "корея", "южная"], ["нидерланды", "голландия"], ["чехия", "чешская"], ["туркмения", "туркменистан"]]
    /// Название без служебных слов: «Республика Татарстан» и «Татарстан» — одно и то же
    static func plain(_ s: String) -> String {
        let t = s.lowercased().replacingOccurrences(of: "ё", with: "е")
        let w = t.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let k = w.filter { !noise.contains($0) }
        return (k.isEmpty ? w : k).joined(separator: " ")
    }
    func find(_ s: String, _ layer: String) -> Int? {
        guard let k = keys[layer] else { return nil }
        let w = Atlas.plain(s)
        if w.isEmpty { return nil }
        if let i = k[w] { return i }
        for t in Atlas.twins where t.contains(w) { for a in t { if let i = k[a] { return i } } }
        guard w.count >= 5 else { return nil }
        let l = Set(k.filter { $0.key.count >= 5 && ($0.key.hasPrefix(w) || w.hasPrefix($0.key)) }.map { $0.value })
        return l.count == 1 ? l.first : nil
    }
    /// Какой слой узнаёт больше названий
    func layer(_ l: [String]) -> (name: String, hits: Int) {
        let names = l.filter { !$0.isEmpty }.prefix(300), a = names.filter { find($0, Atlas.regions) != nil }.count, b = names.filter { find($0, Atlas.world) != nil }.count
        return a > b ? (name: Atlas.regions, hits: a) : (name: Atlas.world, hits: b)
    }

    // MARK: Проекция

    /// Контуры мест в плоских координатах. Мир — в проекции Миллера, часть мира — в равновеликой конической
    func paths(_ layer: String, _ on: [Int], _ tag: String) -> [CGPath] {
        let key = layer + tag
        if let p = shapes[key] { return p }
        guard let all = layers[layer] else { return [] }
        let l = on.map { all[$0] }
        var lons: [Double] = [], lats: [Double] = []
        for p in l { for r in p.rings { for i in stride(from: 0, to: r.count - 1, by: 2) { lons.append(r[i]); lats.append(r[i + 1]) } } }
        // Страна, перешедшая через 180-й меридиан, не разрывается
        let split = tag != "all" && lons.contains { $0 > 150 } && lons.contains { $0 < -150 }
        if split { lons = lons.map { $0 < 0 ? $0 + 360 : $0 } }
        guard let a = lons.min(), let b = lons.max(), let c = lats.min(), let d = lats.max() else { return [] }
        let rad = Double.pi / 180, cone = tag != "all" && b - a < 175 && c * d > 0, mid = (a + b) / 2 * rad
        let f1 = (c + (d - c) / 6) * rad, f2 = (d - (d - c) / 6) * rad, n = (sin(f1) + sin(f2)) / 2, k = cos(f1) * cos(f1) + 2 * n * sin(f1)
        func flat(_ lon: Double, _ lat: Double) -> CGPoint {
            let x = (split && lon < 0 ? lon + 360 : lon) * rad, y = lat * rad
            if cone, abs(n) > 1e-6 { let r = max(0, k - 2 * n * sin(y)).squareRoot() / n, t = n * (x - mid); return CGPoint(x: r * sin(t), y: r * cos(t)) }
            return CGPoint(x: x, y: -1.25 * log(tan(.pi / 4 + 0.4 * max(-1.48, min(1.48, y)))))
        }
        let out = l.map { p -> CGPath in
            let q = CGMutablePath()
            for r in p.rings { for i in stride(from: 0, to: r.count - 1, by: 2) { let z = flat(r[i], r[i + 1]); if i == 0 { q.move(to: z) } else { q.addLine(to: z) } }; q.closeSubpath() }
            return q
        }
        shapes[key] = out
        return out
    }
}

extension ChartArt {
    static let blank = RGBA(hex: "E4E6E8")!
    func drawMap(_ g: CGContext, _ x: ChartX, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b0: Double) {
        let at = Atlas.shared, names = x.levels.last ?? [], s = x.rows[0]
        guard at.phase == .ready else {
            let w: String
            switch at.phase { case .loading: w = "Контуры загружаются…"; case .failed: w = "Контуры не загрузились: попробуйте ещё раз в панели справа"; default: w = "Картам нужны контуры: загрузите их в панели справа" }
            text(T(w), (l + r) / 2, (t + b0) / 2, 0.5, min(13, (r - l) / 26), RGBA(hex: "8A8A8A"), on: g)
            return
        }
        let auto = at.layer(names).name, layer = x.area == "world" ? Atlas.world : (x.area == "state" ? Atlas.regions : auto), places = at.layers[layer] ?? []
        var vals: [Int: Double] = [:], lost: [String] = []
        for (i, n) in names.enumerated() where !n.isEmpty { if let k = at.find(n, layer) { if i < s.vals.count, let v = s.vals[i] { vals[k, default: 0] += v } } else { lost.append(n) } }
        guard !places.isEmpty else { text(T("Картам нужны контуры: загрузите их в панели справа"), (l + r) / 2, (t + b0) / 2, 0.5, min(13, (r - l) / 26), on: g); return }
        // Регионы показываются странами, которые есть в данных; «только с данными» — без соседей
        var on = Array(places.indices), tag = "all"
        if x.area == "dataOnly", !vals.isEmpty { on = vals.keys.sorted(); tag = "d" + on.map { String($0) }.joined(separator: ",") } else if layer == Atlas.regions {
            let c = Set(vals.keys.map { places[$0].country })
            on = places.indices.filter { c.contains(places[$0].country) }; tag = c.sorted().joined(separator: ",") + "+"
        }
        // Антарктида съедает место и никому не нужна
        if tag == "all" { on = on.filter { !places[$0].names.contains("Antarctica") } }
        let p = at.paths(layer, on, tag)
        var box = CGRect.null
        for q in p { box = box.union(q.boundingBoxOfPath) }
        var b = b0 - z * 2.1
        if !lost.isEmpty { b -= z * 1.4; text(cut(T("Не нашлось на карте:") + " " + lost.prefix(12).joined(separator: ", ") + (lost.count > 12 ? "…" : ""), r - l, z * 0.9), (l + r) / 2, b0 - z * 0.6, 0.5, z * 0.9, RGBA(hex: "B4552D"), on: g) }
        guard box.width > 0, box.height > 0, r - l > 20, b - t > 20 else { return }
        let k = min((r - l) / Double(box.width), (b - t) / Double(box.height)), ox = (l + r) / 2 - Double(box.midX) * k, oy = (t + b) / 2 - Double(box.midY) * k
        var m = CGAffineTransform(a: CGFloat(k), b: 0, c: 0, d: CGFloat(k), tx: CGFloat(ox), ty: CGFloat(oy))
        let lo = vals.values.min() ?? 0, hi = vals.values.max() ?? 1, full = tones.count > 1 ? tones[0] : s.color, pale = tones.count > 1 ? tones[1] : ChartArt.tone(full, 1.82)
        func shade(_ v: Double) -> RGBA { let u = hi > lo ? (v - lo) / (hi - lo) : 1; return RGBA(r: pale.r + (full.r - pale.r) * u, g: pale.g + (full.g - pale.g) * u, b: pale.b + (full.b - pale.b) * u) }
        g.setLineWidth(tag == "all" ? 0.5 : 0.8); g.setLineJoin(.round); g.setStrokeColor(RGBA.white.cg)
        for (i, q) in p.enumerated() {
            guard let c = q.copy(using: &m) else { continue }
            g.addPath(c); g.setFillColor((vals[on[i]].map { shade($0) } ?? ChartArt.blank).cg); g.drawPath(using: .eoFillStroke)
        }
        if s.labels { for (i, q) in p.enumerated() { if let v = vals[on[i]] {
            let w = q.boundingBoxOfPath.applying(m), n = value(v, s.code)
            if wide(n, z * 0.9) < Double(w.width) * 0.8, Double(w.height) > z * 1.4 { text(n, Double(w.midX), Double(w.midY), 0.5, z * 0.9, ChartArt.dark(shade(v)) ? .white : RGBA(hex: "262626"), on: g) }
        } } }
        guard !vals.isEmpty else { return }
        // Шкала цветов
        let w = min(180, (r - l) * 0.4), y = b + z * 0.9, x0 = (l + r) / 2 - w / 2
        for i in 0..<40 { g.setFillColor(shade(lo + (hi - lo) * Double(i) / 39).cg); g.fill(CGRect(x: x0 + w * Double(i) / 40, y: y - z * 0.35, width: w / 40 + 0.5, height: z * 0.7)) }
        text(value(lo, s.code), x0 - z * 0.5, y, 1, z, on: g); text(value(hi, s.code), x0 + w + z * 0.5, y, 0, z, on: g)
    }
}

extension Editor {
    func setMapArea(_ v: String) {
        _ = editX("Карта") { t, _ in ChartX.series(t).first?.at("layoutPr/geography")?["viewedRegionType"] = v.isEmpty ? nil : v }
    }
}

/// Настройки карты в панели диаграммы
struct MapSettings: View {
    let e: Editor, now: String
    @ObservedObject private var at = Atlas.shared
    init(e: Editor, now: String) { self.e = e; self.now = now }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: Binding(get: { now }, set: { e.setMapArea($0) })) {
                Text(T("Определить по названиям")).tag(""); Text(T("Страны мира")).tag("world"); Text(T("Регионы")).tag("state"); Text(T("Только места с данными")).tag("dataOnly")
            }.labelsHidden()
            switch at.phase {
            case .loading: HStack(spacing: 6) { ProgressView().controlSize(.small); Text(T("Контуры загружаются…")) }
            case .ready: Text(T("Подходят названия стран и регионов: «Россия», «Татарстан», «Московская обл.»")).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            case .failed(let w): Text(w).foregroundColor(Tint.red).fixedSize(horizontal: false, vertical: true)
            case .empty: Text(T("Картам нужны очертания стран и регионов. Они загружаются один раз.")).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if at.phase != .loading { HStack { Button(T(at.phase == .ready ? "Загрузить заново" : "Загрузить контуры")) { at.load() }; Button(T("Из файла…")) { at.open() } }.controlSize(.small) }
        }.font(.system(size: 11.5))
    }
}
