import SwiftUI
import AppKit

// «Свойства файла» для исходников из библиотеки «Монтажа»: что внутри файла (кодеки, размер кадра, частота кадров, звук, цвет).
// Открывается из контекстного меню файла и значком (i) в строке файла.

struct MPropRow: Identifiable { let id = UUID(); let k: String; let v: String }
struct MPropGroup: Identifiable { let id = UUID(); let title: String; var rows: [MPropRow] }

enum MediaProps {
    private static func s(_ d: [String: Any], _ k: String) -> String? {
        if let v = d[k] as? String, !v.isEmpty, v != "unknown", v != "N/A" { return v }
        if let n = d[k] as? NSNumber { return n.stringValue }
        return nil
    }

    private static func rate(_ r: String?) -> String? {
        guard let r = r else { return nil }
        let p = r.split(separator: "/").compactMap { Double($0) }
        let v = p.count == 2 ? (p[1] > 0 ? p[0] / p[1] : 0) : (p.first ?? 0)
        guard v > 0 else { return nil }
        return String(format: v.rounded() == v ? "%.0f" : "%.2f", v) + " " + T("кадр/с")
    }

    private static func bitrate(_ b: String?) -> String? {
        guard let b = b, let v = Double(b), v > 0 else { return nil }
        return v >= 1_000_000 ? String(format: "%.1f ", v / 1_000_000) + T("Мбит/с") : String(format: "%.0f ", v / 1000) + T("кбит/с")
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    /// Читает свойства файла через ffprobe; вызывать не из главного потока
    static func load(_ x: MMedia, tools: FFTools) -> [MPropGroup] {
        let url = URL(fileURLWithPath: x.path)
        var groups: [MPropGroup] = []
        var file: [MPropRow] = [MPropRow(k: T("Имя"), v: x.name), MPropRow(k: T("Путь"), v: x.path)]
        if let at = try? FileManager.default.attributesOfItem(atPath: x.path) {
            if let sz = at[.size] as? NSNumber { file.append(MPropRow(k: T("Размер файла"), v: ByteCountFormatter.string(fromByteCount: sz.int64Value, countStyle: .file))) }
            if let d = at[.modificationDate] as? Date { file.append(MPropRow(k: T("Изменён"), v: DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .short))) }
        }
        let raw = capture(tools.ffprobe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path]).text
        guard let data = raw.data(using: .utf8), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            groups.append(MPropGroup(title: T("Файл"), rows: file)); return groups
        }
        if let f = root["format"] as? [String: Any] {
            if let n = s(f, "format_long_name") ?? s(f, "format_name") { file.append(MPropRow(k: T("Формат"), v: n)) }
            if let d = s(f, "duration").flatMap(Double.init) { file.append(MPropRow(k: T("Длительность"), v: mtTime(d))) }
            if let b = bitrate(s(f, "bit_rate")) { file.append(MPropRow(k: T("Общий битрейт"), v: b)) }
            if let tags = f["tags"] as? [String: Any] {
                if let c = tags.first(where: { $0.key.lowercased() == "creation_time" })?.value as? String { file.append(MPropRow(k: T("Снято"), v: c.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: ""))) }
            }
        }
        groups.append(MPropGroup(title: T("Файл"), rows: file))
        for st in (root["streams"] as? [[String: Any]]) ?? [] {
            let type = s(st, "codec_type") ?? ""
            var r: [MPropRow] = []
            if let c = s(st, "codec_name") { r.append(MPropRow(k: T("Кодек"), v: c.uppercased() + (s(st, "profile").map { " (\($0))" } ?? ""))) }
            if type == "video" {
                if let w = st["width"] as? Int, let h = st["height"] as? Int {
                    var rot = 0.0
                    for sd in (st["side_data_list"] as? [[String: Any]]) ?? [] { if let v = sd["rotation"] as? NSNumber { rot = v.doubleValue } }
                    let g = max(1, gcd(w, h))
                    r.append(MPropRow(k: T("Размер кадра"), v: "\(w)×\(h)  (\(w / g):\(h / g))"))
                    if rot != 0 { r.append(MPropRow(k: T("Поворот"), v: "\(Int(rot))°")) }
                }
                if let f = rate(s(st, "avg_frame_rate") ?? s(st, "r_frame_rate")) { r.append(MPropRow(k: T("Частота кадров"), v: f)) }
                if let p = s(st, "pix_fmt") { r.append(MPropRow(k: T("Формат пикселей"), v: p)) }
                if let b = bitrate(s(st, "bit_rate")) { r.append(MPropRow(k: T("Битрейт видео"), v: b)) }
                if let o = s(st, "field_order"), o != "progressive" { r.append(MPropRow(k: T("Развёртка"), v: T("с чересстрочной") + " (\(o))")) }
                let tr = s(st, "color_transfer")
                let hdr = tr == "smpte2084" || tr == "arib-std-b67"
                var col: [String] = []
                if let v = s(st, "color_primaries") { col.append(v) }
                if let v = tr { col.append(v) }
                if let v = s(st, "color_space") { col.append(v) }
                if let v = s(st, "color_range") { col.append(v) }
                if !col.isEmpty { r.append(MPropRow(k: T("Цвет"), v: col.joined(separator: " · ") + (hdr ? "  HDR" : ""))) }
                if let n = s(st, "nb_frames") { r.append(MPropRow(k: T("Кадров"), v: n)) }
                groups.append(MPropGroup(title: T("Видео"), rows: r))
            } else if type == "audio" {
                if let c = s(st, "channel_layout") ?? s(st, "channels") { r.append(MPropRow(k: T("Каналы"), v: c)) }
                if let hz = s(st, "sample_rate") { r.append(MPropRow(k: T("Частота"), v: hz + " " + T("Гц"))) }
                if let b = bitrate(s(st, "bit_rate")) { r.append(MPropRow(k: T("Битрейт звука"), v: b)) }
                if let tags = st["tags"] as? [String: Any], let l = s(tags, "language") { r.append(MPropRow(k: T("Язык"), v: l)) }
                groups.append(MPropGroup(title: T("Звук"), rows: r))
            }
        }
        return groups
    }
}

struct MediaPropsSheet: View {
    @ObservedObject var m: MontageModel
    let id: UUID
    @State private var groups: [MPropGroup] = []
    @State private var loading = true

    private var text: String {
        groups.map { g in g.title + "\n" + g.rows.map { "  \($0.k): \($0.v)" }.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    var body: some View {
        let x = m.project.media.first(where: { $0.id == id })
        VStack(alignment: .leading, spacing: 10) {
            Text(T("Свойства файла")).font(.headline)
            if loading {
                HStack { ProgressView().controlSize(.small); Text(T("Читаю файл…")).foregroundColor(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(groups) { g in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(g.title).font(.subheadline.bold()).foregroundColor(.accentColor)
                                ForEach(g.rows) { r in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text(r.k).foregroundColor(.secondary).frame(width: 130, alignment: .leading)
                                        Text(r.v).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .font(.callout)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Button(T("Показать в Finder")) { if let x = x { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: x.path)]) } }
                Button(T("Скопировать")) {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                }.disabled(loading)
                Spacer()
                Button(T("Готово")) { m.propsMedia = nil }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 500, height: 460)
        .onAppear {
            guard let x = x, let t = ToolsManager.shared.tools else { loading = false; return }
            DispatchQueue.global(qos: .userInitiated).async {
                let g = MediaProps.load(x, tools: t)
                DispatchQueue.main.async { groups = g; loading = false }
            }
        }
    }
}
