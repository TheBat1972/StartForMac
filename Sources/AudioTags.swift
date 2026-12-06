import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Теги аудио: окно редактора (mp3, FLAC, M4A, OGG/Opus)

final class ATFile: ObservableObject, Identifiable {
    let id = UUID()
    @Published var url: URL
    let format: ATFormat
    @Published var tags: ATTags
    @Published var orig: ATTags
    @Published var error: String?

    init(url: URL, format: ATFormat, tags: ATTags) {
        self.url = url; self.format = format; self.tags = tags; orig = tags
    }

    var dirty: Bool { tags != orig }
    var name: String { url.lastPathComponent }
}

final class ATModel: ObservableObject {
    static let shared = ATModel()

    @Published var files: [ATFile] = []
    @Published var selection = Set<UUID>()
    @Published var rev = 0
    @Published var status = ""
    @Published var busy = false
    @Published var pattern = "%artist - %title"
    @Published var clearV1 = true
    @Published var cleanEmpty = true
    @Published var keepDate = true
    @Published var shrink = true
    var touched = Set<ATField>()

    static let koi8 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.KOI8_R.rawValue)))
    static let dos866 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosRussian.rawValue)))

    var selected: [ATFile] { files.filter { selection.contains($0.id) } }
    /// Выбранные файлы, а если ничего не выбрано — все
    var target: [ATFile] { selection.isEmpty ? files : selected }
    var dirtyCount: Int { files.filter { $0.dirty }.count }

    // MARK: файлы

    func add(_ urls: [URL]) {
        var found: [URL] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let en = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let f as URL in en where ATFormat.extensions.contains(f.pathExtension.lowercased()) { found.append(f) }
                }
            } else if ATFormat.extensions.contains(u.pathExtension.lowercased()) { found.append(u) }
        }
        found = found.filter { f in !files.contains { $0.url == f } }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        guard !found.isEmpty else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var loaded: [ATFile] = []
            var bad = 0
            for u in found {
                do {
                    let (fmt, t) = try ATIO.read(u)
                    loaded.append(ATFile(url: u, format: fmt, tags: t))
                } catch { bad += 1 }
            }
            DispatchQueue.main.async {
                self.files += loaded
                if self.selection.isEmpty, let f = loaded.first { self.selection = [f.id] }
                self.busy = false
                self.status = bad > 0 ? Tf("Не удалось прочитать файлов: %@", "\(bad)") : Tf("Файлов в списке: %@", "\(self.files.count)")
                self.rev += 1
            }
        }
    }

    func pick() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.message = T("Выберите аудиофайлы (mp3, FLAC, M4A, OGG) или папку")
        if p.runModal() == .OK { add(p.urls) }
    }

    func remove(_ f: ATFile) {
        files.removeAll { $0.id == f.id }
        selection.remove(f.id)
        rev += 1
    }

    func clear() { files = []; selection = []; status = ""; rev += 1 }

    func selectionChanged() { touched = []; rev += 1 }

    // MARK: поля

    func value(_ f: ATField) -> (text: String, mixed: Bool) {
        let s = selected
        guard let first = s.first else { return ("", false) }
        let v = first.tags[f]
        return (v, s.contains { $0.tags[f] != v })
    }

    func set(_ f: ATField, _ v: String) {
        for file in selected { file.tags[f] = v }
        rev += 1
    }

    func bind(_ f: ATField) -> Binding<String> {
        Binding(get: { [unowned self] in
            let v = self.value(f)
            return (v.mixed && !self.touched.contains(f)) ? "" : v.text
        }, set: { [unowned self] in
            self.touched.insert(f)
            self.set(f, $0)
        })
    }

    func isMixed(_ f: ATField) -> Bool { value(f).mixed && !touched.contains(f) }

    // MARK: обложка

    var cover: (data: Data?, mixed: Bool) {
        let s = selected
        guard let first = s.first else { return (nil, false) }
        return (first.tags.cover, s.contains { $0.tags.cover != first.tags.cover })
    }

    func setCover(_ data: Data?) {
        var d = data
        if let x = data, shrink { d = ATModel.downscale(x, 1000) }
        for f in selected { f.tags.cover = d }
        rev += 1
    }

    static func downscale(_ data: Data, _ maxSide: Int) -> Data {
        let info = atImageInfo(data)
        guard max(info.w, info.h) > maxSide, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return data }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return data }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) ?? data
    }

    func pickCover() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url, let d = try? Data(contentsOf: u), NSImage(data: d) != nil { setCover(d) }
    }

    func saveCover() {
        guard let d = cover.data else { return }
        let sp = NSSavePanel()
        let png = atImageInfo(d).mime == "image/png"
        sp.nameFieldStringValue = "cover." + (png ? "png" : "jpg")
        if sp.runModal() == .OK, let u = sp.url { try? d.write(to: u) }
    }

    // MARK: действия

    func revert() {
        for f in target { f.tags = f.orig }
        touched = []
        rev += 1
        status = T("Правки отменены")
    }

    func fix(_ enc: String.Encoding) {
        var n = 0
        let fields: [ATField] = [.title, .artist, .album, .albumArtist, .genre, .composer, .comment, .lyrics]
        for f in target {
            for k in fields {
                if enc == .utf8 {
                    var bytes = [UInt8]()
                    var ok = true
                    for u in f.tags[k].unicodeScalars { if u.value < 256 { bytes.append(UInt8(u.value)) } else { ok = false; break } }
                    if ok, bytes.contains(where: { $0 >= 0x80 }), let r = String(bytes: bytes, encoding: .utf8) { f.tags[k] = r; n += 1 }
                } else if let r = ATIO.recode(f.tags[k], enc) { f.tags[k] = r; n += 1 }
            }
        }
        rev += 1
        status = n > 0 ? Tf("Исправлено полей: %@", "\(n)") : T("Нечего исправлять: нет текста в неверной кодировке")
    }

    func numerate() {
        let t = target
        for (i, f) in t.enumerated() { f.tags[.track] = String(i + 1); f.tags[.trackTotal] = String(t.count) }
        rev += 1
        status = Tf("Пронумеровано треков: %@", "\(t.count)")
    }

    private static let tokenNames = ["albumartist", "artist", "title", "album", "track", "disc", "year", "genre", "composer"]
    private static func field(_ token: String) -> ATField? {
        switch token {
        case "albumartist": return .albumArtist
        case "artist": return .artist
        case "title": return .title
        case "album": return .album
        case "track": return .track
        case "disc": return .disc
        case "year": return .year
        case "genre": return .genre
        case "composer": return .composer
        default: return nil
        }
    }

    private func tokenRegex() -> NSRegularExpression? {
        try? NSRegularExpression(pattern: "%(" + ATModel.tokenNames.joined(separator: "|") + ")")
    }

    func fileName(for f: ATFile) -> String? {
        guard let re = tokenRegex() else { return nil }
        var out = ""
        let ns = pattern as NSString
        var last = 0
        for m in re.matches(in: pattern, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let tok = ns.substring(with: m.range(at: 1))
            if let fld = ATModel.field(tok) {
                var v = f.tags[fld]
                if (fld == .track || fld == .disc), let n = Int(v) { v = String(format: "%02d", n) }
                out += v
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        out = out.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? nil : out
    }

    func renameFromTags() {
        var ok = 0, skip = 0
        let fm = FileManager.default
        for f in target {
            guard let base = fileName(for: f) else { skip += 1; continue }
            let ext = f.url.pathExtension
            let dst = f.url.deletingLastPathComponent().appendingPathComponent(base).appendingPathExtension(ext)
            if dst == f.url { continue }
            if fm.fileExists(atPath: dst.path) { skip += 1; continue }
            do { try fm.moveItem(at: f.url, to: dst); f.url = dst; ok += 1 } catch { skip += 1 }
        }
        rev += 1
        status = Tf("Переименовано: %@, пропущено: %@", "\(ok)", "\(skip)")
    }

    func tagsFromName() {
        guard let re = tokenRegex() else { return }
        let ns = pattern as NSString
        var rx = "^"
        var order: [ATField] = []
        var last = 0
        for m in re.matches(in: pattern, range: NSRange(location: 0, length: ns.length)) {
            rx += NSRegularExpression.escapedPattern(for: ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            let tok = ns.substring(with: m.range(at: 1))
            if let fld = ATModel.field(tok) {
                order.append(fld)
                rx += (fld == .track || fld == .disc) ? "(\\d+)" : "(.+?)"
            }
            last = m.range.location + m.range.length
        }
        rx += NSRegularExpression.escapedPattern(for: ns.substring(from: last)) + "$"
        guard !order.isEmpty, let rg = try? NSRegularExpression(pattern: rx) else { status = T("Шаблон не содержит полей"); return }
        var ok = 0
        for f in target {
            let base = f.url.deletingPathExtension().lastPathComponent
            let b = base as NSString
            guard let m = rg.firstMatch(in: base, range: NSRange(location: 0, length: b.length)), m.numberOfRanges == order.count + 1 else { continue }
            for (i, fld) in order.enumerated() {
                var v = b.substring(with: m.range(at: i + 1)).trimmingCharacters(in: .whitespaces)
                if fld == .track || fld == .disc, let n = Int(v) { v = String(n) }
                f.tags[fld] = v
            }
            ok += 1
        }
        rev += 1
        status = Tf("Теги заполнены из имени: %@ из %@", "\(ok)", "\(target.count)")
    }

    func saveAll() {
        let todo = files.filter { $0.dirty }
        guard !todo.isEmpty, !busy else { return }
        busy = true
        let opt = ATOptions(clearV1: clearV1, cleanEmpty: cleanEmpty, keepDate: keepDate)
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = 0, bad = 0
            var firstError = ""
            for f in todo {
                let (new, old, url, fmt) = (f.tags, f.orig, f.url, f.format)
                do {
                    try ATIO.write(url, fmt, new: new, old: old, opt: opt)
                    let fresh = (try? ATIO.read(url))?.1 ?? new
                    DispatchQueue.main.sync { f.tags = fresh; f.orig = fresh; f.error = nil }
                    ok += 1
                } catch {
                    bad += 1
                    let text = (error as? ATError).map { T($0.text) } ?? error.localizedDescription
                    if firstError.isEmpty { firstError = text }
                    DispatchQueue.main.sync { f.error = text }
                }
            }
            DispatchQueue.main.async {
                self.busy = false
                self.status = bad == 0 ? Tf("Сохранено файлов: %@", "\(ok)") : Tf("Сохранено: %@, ошибок: %@", "\(ok)", "\(bad)") + " — " + firstError
                self.rev += 1
            }
        }
    }
}

// MARK: интерфейс

struct ATFieldRow: View {
    let title: String
    let f: ATField
    @ObservedObject var m: ATModel
    var width: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundColor(.secondary)
            TextField(m.isMixed(f) ? T("разные значения") : "", text: m.bind(f)).textFieldStyle(.roundedBorder)
        }
        .frame(width: width)
    }
}

struct ATTextArea: View {
    let title: String
    let f: ATField
    let height: CGFloat
    @ObservedObject var m: ATModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundColor(.secondary)
            ZStack(alignment: .topLeading) {
                TextEditor(text: m.bind(f)).font(.system(size: 12)).frame(height: height)
                if m.isMixed(f) {
                    Text(T("разные значения")).font(.system(size: 12)).foregroundColor(.secondary.opacity(0.7)).padding(.horizontal, 5).padding(.vertical, 8).allowsHitTesting(false)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(MTheme.hairline))
        }
    }
}

struct ATListRow: View {
    @ObservedObject var f: ATFile
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: f.error != nil ? "exclamationmark.triangle.fill" : "music.note").foregroundColor(f.error != nil ? .red : .accentColor).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(f.name).font(.system(size: 12.5)).foregroundColor(f.dirty ? .orange : .primary).lineLimit(1).truncationMode(.middle)
                Text(f.error ?? [f.tags[.artist], f.tags[.title]].filter { !$0.isEmpty }.joined(separator: " — "))
                    .font(.system(size: 10.5)).foregroundColor(f.error != nil ? .red : .secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if hover {
                Button(action: remove) { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundColor(.secondary)
            } else if f.dirty { Circle().fill(Color.orange).frame(width: 7, height: 7) }
        }
        .padding(.vertical, 1).padding(.horizontal, 3)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(f.dirty ? Color.orange.opacity(0.14) : Color.clear))
        .onHover { hover = $0 }
    }
}

struct ATPanel: View {
    @ObservedObject var m: ATModel
    @State private var dropTargeted = false

    private func card<V: View>(_ title: String, _ symbol: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MZoneTitle(title: title, symbol: symbol)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mZone()
    }

    private var list: some View {
        Group {
            if m.files.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "music.note.list").font(.system(size: 34)).foregroundColor(.secondary.opacity(0.6))
                    Text(T("Перетащите сюда аудиофайлы (mp3, FLAC, M4A, OGG) или папку"))
                        .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal, 16)
                    Spacer()
                }
            } else {
                List(m.files, selection: $m.selection) { f in ATListRow(f: f) { m.remove(f) }.tag(f.id) }
                    .listStyle(.inset)
            }
        }
        .frame(maxHeight: .infinity)
        .mZone()
    }

    private var coverView: some View {
        let c = m.cover
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MTheme.fieldFill)
                if c.mixed { Text(T("разные значения")).font(.caption).foregroundColor(.secondary) }
                else if let d = c.data, let img = NSImage(data: d) { Image(nsImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)) }
                else { Image(systemName: "photo").font(.system(size: 30)).foregroundColor(.secondary.opacity(0.5)) }
            }
            .frame(width: 150, height: 150)
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                guard let p = providers.first else { return false }
                loadDroppedFile(p) { u in
                    if let d = try? Data(contentsOf: u), NSImage(data: d) != nil { DispatchQueue.main.async { m.setCover(d) } }
                }
                return true
            }
            VStack(alignment: .leading, spacing: 6) {
                Button(T("Заменить…")) { m.pickCover() }
                Button(T("Сохранить…")) { m.saveCover() }.disabled(c.data == nil || c.mixed)
                Button(T("Удалить")) { m.setCover(nil) }.disabled(c.data == nil && !c.mixed)
                if let d = c.data, !c.mixed {
                    let i = atImageInfo(d)
                    Text("\(i.w)×\(i.h) · " + formatBytes(Int64(d.count))).font(.caption).foregroundColor(.secondary)
                }
                Toggle(T("Уменьшать до 1000 пикселей"), isOn: $m.shrink).font(.caption)
            }
            Spacer(minLength: 0)
        }
    }

    private var form: some View {
        ScrollView {
            VStack(spacing: 8) {
                card(m.selection.count > 1 ? Tf("Теги: выбрано файлов — %@", "\(m.selection.count)") : T("Теги"), "tag") {
                    HStack(alignment: .top, spacing: 10) {
                        ATFieldRow(title: T("Название"), f: .title, m: m)
                        ATFieldRow(title: T("Исполнитель"), f: .artist, m: m)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        ATFieldRow(title: T("Альбом"), f: .album, m: m)
                        ATFieldRow(title: T("Исполнитель альбома"), f: .albumArtist, m: m)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        ATFieldRow(title: T("Год"), f: .year, m: m, width: 80)
                        ATFieldRow(title: T("Жанр"), f: .genre, m: m)
                        ATFieldRow(title: T("Трек"), f: .track, m: m, width: 60)
                        ATFieldRow(title: T("из"), f: .trackTotal, m: m, width: 60)
                        ATFieldRow(title: T("Диск"), f: .disc, m: m, width: 60)
                        ATFieldRow(title: T("из"), f: .discTotal, m: m, width: 60)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        ATFieldRow(title: T("Композитор"), f: .composer, m: m)
                        ATFieldRow(title: "BPM", f: .bpm, m: m, width: 80)
                    }
                    ATTextArea(title: T("Комментарий"), f: .comment, height: 48, m: m)
                    ATTextArea(title: T("Текст песни"), f: .lyrics, height: 110, m: m)
                }
                card(T("Обложка"), "photo") { coverView }
                card(T("Имя файла и теги"), "textformat") {
                    HStack(spacing: 8) {
                        Text(T("Шаблон")).font(.system(size: 12)).foregroundColor(.secondary)
                        TextField("%artist - %title", text: $m.pattern).textFieldStyle(.roundedBorder)
                    }
                    Text(T("Поля шаблона: %artist, %title, %album, %albumartist, %track, %disc, %year, %genre, %composer. Кнопки «Имя ← теги» и «Теги ← имя» работают с выбранными файлами."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                card(T("Параметры сохранения"), "gearshape") {
                    Toggle(T("Убирать ID3v1 из mp3 (старый тег в конце файла)"), isOn: $m.clearV1)
                    Toggle(T("Убирать пустые текстовые кадры в mp3"), isOn: $m.cleanEmpty)
                    Toggle(T("Сохранять дату изменения файла"), isOn: $m.keepDate)
                    Text(T("Меняются только правленые поля: остальное в файле остаётся как было. Для mp3 пишется ID3v2.3 (читают все плееры), текст не из латиницы сохраняется в Юникоде."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 1)
        }
        .disabled(m.selection.isEmpty)
        .overlay {
            if m.selection.isEmpty {
                Text(T("Выберите файлы в списке слева")).foregroundColor(.secondary)
            }
        }
    }

    private var panel: some View {
        MButtonPanel(status: m.status, busy: m.busy) {
            mPanelButton(T("Добавить…")) { m.pick() }
            mPanelButton(m.dirtyCount > 0 ? Tf("Сохранить (%@)", "\(m.dirtyCount)") : T("Сохранить"), prominent: true) { m.saveAll() }.disabled(m.dirtyCount == 0 || m.busy)
            mPanelButton(T("Отменить правки")) { m.revert() }.disabled(m.files.isEmpty)
            Menu(T("Исправить кодировку")) {
                Button("Windows-1251") { m.fix(.windowsCP1251) }
                Button("KOI8-R") { m.fix(ATModel.koi8) }
                Button("DOS 866") { m.fix(ATModel.dos866) }
                Button("UTF-8") { m.fix(.utf8) }
            }
            .frame(maxWidth: .infinity)
            .disabled(m.files.isEmpty)
            mPanelButton(T("Имя ← теги")) { m.renameFromTags() }.disabled(m.files.isEmpty)
            mPanelButton(T("Теги ← имя")) { m.tagsFromName() }.disabled(m.files.isEmpty)
            mPanelButton(T("Нумерация")) { m.numerate() }.disabled(m.files.isEmpty)
            mPanelButton(T("Очистить список")) { m.clear() }.disabled(m.files.isEmpty)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "music.note.list", title: T("Теги аудио"),
                           subtitle: T("Теги и обложки mp3, FLAC, M4A и OGG: пакетная правка, кодировка, имя файла по тегам, нумерация"))
            HStack(alignment: .top, spacing: 8) {
                list.frame(width: 280)
                form
            }
            panel
        }
        .padding(10)
        .frame(minWidth: 980, minHeight: 640)
        .background(Color(NSColor.windowBackgroundColor))
        .onChange(of: m.selection) { _ in m.selectionChanged() }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers { loadDroppedFile(p) { u in DispatchQueue.main.async { m.add([u]) } } }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5])).padding(4)
            }
        }
    }
}

struct ATWindowRoot: View {
    @ObservedObject var store: Store
    var body: some View { ATPanel(m: ATModel.shared).id(store.language) }
}

final class ATWindowController: NSObject, NSWindowDelegate {
    static let shared = ATWindowController()
    private var window: NSWindow?

    func show(store: Store, urls: [URL] = []) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = T("Теги аудио")
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 980, height: 640)
            w.contentView = NSHostingView(rootView: ATWindowRoot(store: store).mToolStyle())
            w.delegate = self
            if !w.setFrameUsingName("AudioTagsWindow") { w.center() }
            w.setFrameAutosaveName("AudioTagsWindow")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if !urls.isEmpty { ATModel.shared.add(urls) }
    }

    @objc private func languageChanged() { window?.title = T("Теги аудио") }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let w = window
        window = nil
        unloadClosedWindow(w)
    }
}
