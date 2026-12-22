import SwiftUI
import AppKit
import Combine

// MARK: - Сравнение папок (файловый менеджер, F9)
// Две папки сравниваются по размеру и дате, по содержимому (побайтно) или только по именам. Результат — список отличий:
// только слева, только справа, где новее. Выбранное копируется в любую сторону, а у текстовых файлов можно посмотреть, чем они отличаются.

enum CmpStatus {
    case onlyLeft, onlyRight, leftNewer, rightNewer, different, typeDiff, same

    var label: String {
        switch self {
        case .onlyLeft: return T("Только слева")
        case .onlyRight: return T("Только справа")
        case .leftNewer: return T("Слева новее")
        case .rightNewer: return T("Справа новее")
        case .different: return T("Различаются")
        case .typeDiff: return T("Файл и папка")
        case .same: return T("Одинаковые")
        }
    }
    var symbol: String {
        switch self {
        case .onlyLeft: return "arrow.left.circle.fill"
        case .onlyRight: return "arrow.right.circle.fill"
        case .leftNewer: return "clock.arrow.circlepath"
        case .rightNewer: return "clock.arrow.circlepath"
        case .different: return "not.equal.circle.fill"
        case .typeDiff: return "exclamationmark.triangle.fill"
        case .same: return "checkmark.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .onlyLeft: return .blue
        case .onlyRight: return .purple
        case .leftNewer, .rightNewer, .different: return .orange
        case .typeDiff: return .red
        case .same: return .green
        }
    }
}

struct CmpRow: Identifiable {
    let id: String                 // путь относительно сравниваемых папок
    let status: CmpStatus
    let isDir: Bool
    let lURL: URL?
    let rURL: URL?
    let lSize: Int64
    let rSize: Int64
    let lDate: Date?
    let rDate: Date?
    var bothFiles: Bool { lURL != nil && rURL != nil && !isDir }
    var name: String { (id as NSString).lastPathComponent }
    var parent: String { (id as NSString).deletingLastPathComponent }
}

private struct CmpEnt {
    var url: URL
    var isDir: Bool
    var size: Int64
    var mtime: Date
    var link: String? = nil          // куда указывает символическая ссылка (nil — не ссылка)
}

final class CmpFlag {
    private let lock = NSLock()
    private var v = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return v }
    func set() { lock.lock(); v = true; lock.unlock() }
}

final class CmpModel: ObservableObject {
    static let shared = CmpModel()

    @Published var left: URL { didSet { save() } }
    @Published var right: URL { didSet { save() } }
    @Published var method = 0 { didSet { save() } }      // 0 — размер и дата, 1 — содержимое, 2 — только имена
    @Published var recursive = true { didSet { save() } }
    @Published var hidden = false { didSet { save() } }
    @Published var rows: [CmpRow] = []
    @Published var running = false
    @Published var finished = false
    @Published var message = ""
    @Published var filter = 0 { didSet { save() } }      // 0 различия, 1 только слева, 2 только справа, 3 изменённые, 4 одинаковые, 5 все
    @Published var selected: Set<String> = []

    private var flag = CmpFlag()
    private var gen = 0
    private var loading = true                // пока читаем сохранённое и пока фильтр меняется сам, настройки не записываются

    init() {
        let fm = FileManager.default
        left = fm.homeDirectoryForCurrentUser
        right = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.homeDirectoryForCurrentUser
        // что настроили в прошлый раз (способ сравнения, вложенные и скрытые, фильтр списка), то и остаётся
        let d = UserDefaults.standard
        if let v = d.object(forKey: "cmp.method") as? Int, (0...2).contains(v) { method = v }
        if let v = d.object(forKey: "cmp.recursive") as? Bool { recursive = v }
        if let v = d.object(forKey: "cmp.hidden") as? Bool { hidden = v }
        if let v = d.object(forKey: "cmp.filter") as? Int, (0...5).contains(v) { filter = v }
        for (key, isLeft) in [("cmp.left", true), ("cmp.right", false)] {
            var isDir: ObjCBool = false
            if let p = d.string(forKey: key), FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                if isLeft { left = URL(fileURLWithPath: p) } else { right = URL(fileURLWithPath: p) }
            }
        }
        loading = false
    }

    private func save() {
        if loading { return }
        let d = UserDefaults.standard
        d.set(method, forKey: "cmp.method")
        d.set(recursive, forKey: "cmp.recursive")
        d.set(hidden, forKey: "cmp.hidden")
        d.set(filter, forKey: "cmp.filter")
        d.set(left.path, forKey: "cmp.left")
        d.set(right.path, forKey: "cmp.right")
    }

    func matches(_ r: CmpRow, _ f: Int) -> Bool {
        switch f {
        case 0: return r.status != .same
        case 1: return r.status == .onlyLeft
        case 2: return r.status == .onlyRight
        case 3: return r.status == .leftNewer || r.status == .rightNewer || r.status == .different || r.status == .typeDiff
        case 4: return r.status == .same
        default: return true
        }
    }

    var visible: [CmpRow] { rows.filter { matches($0, filter) } }
    func count(_ f: Int) -> Int { rows.reduce(0) { $0 + (matches($1, f) ? 1 : 0) } }

    func cancel() { flag.set(); gen += 1; running = false }

    // MARK: сравнение

    func run() {
        flag.set()
        let myFlag = CmpFlag()
        flag = myFlag
        gen += 1
        let g = gen
        running = true
        finished = false
        rows = []
        selected = []
        message = T("Читаю папки…")
        let L = left, R = right, method = self.method, recursive = self.recursive, hidden = self.hidden
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = CmpModel.compute(L, R, method: method, recursive: recursive, hidden: hidden, flag: myFlag) { text in
                DispatchQueue.main.async { if let self = self, self.gen == g { self.message = text } }
            }
            DispatchQueue.main.async {
                guard let self = self, self.gen == g else { return }
                self.running = false
                if let r = result {
                    self.rows = r
                    self.finished = true
                    let diff = r.filter { $0.status != .same }.count
                    self.message = diff == 0 ? T("Папки одинаковые") : Tf("Различий: %@", "\(diff)")
                    self.loading = true            // фильтр переключается сам — запоминать это не нужно
                    if diff == 0 { self.filter = 4 } else if self.filter == 4 { self.filter = 0 }
                    self.loading = false
                } else {
                    self.message = T("Остановлено")
                }
            }
        }
    }

    private static func scan(_ root: URL, recursive: Bool, hidden: Bool, flag: CmpFlag) -> [String: CmpEnt] {
        var out: [String: CmpEnt] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var opts: FileManager.DirectoryEnumerationOptions = []
        if !hidden { opts.insert(.skipsHiddenFiles) }
        if !recursive { opts.insert(.skipsSubdirectoryDescendants) }
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: opts) else { return out }
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for case let u as URL in en {
            if flag.isSet { break }
            let name = u.lastPathComponent
            if name == ".DS_Store" || name.hasPrefix("._") { continue }
            guard u.path.hasPrefix(base) else { continue }
            let rel = String(u.path.dropFirst(base.count))
            let v = try? u.resourceValues(forKeys: Set(keys))
            let isDir = (v?.isDirectory ?? false) && !(v?.isSymbolicLink ?? false)
            let size = Int64(v?.fileSize ?? 0)
            var ent = CmpEnt(url: u, isDir: isDir, size: isDir ? 0 : size, mtime: v?.contentModificationDate ?? .distantPast)
            if v?.isSymbolicLink ?? false { ent.link = (try? FileManager.default.destinationOfSymbolicLink(atPath: u.path)) ?? "" }
            out[rel] = ent
            if !isDir {
                // размер файла прибавляется ко всем папкам выше: у папки, которой нет с одной стороны, виден её общий размер
                var r = rel
                while let i = r.lastIndex(of: "/") {
                    r = String(r[..<i])
                    out[r]?.size += size
                }
            }
        }
        return out
    }

    /// Побайтное сравнение; nil — ошибка чтения или остановка
    private static func sameBytes(_ a: URL, _ b: URL, flag: CmpFlag) -> Bool? {
        guard let fa = try? FileHandle(forReadingFrom: a), let fb = try? FileHandle(forReadingFrom: b) else { return nil }
        defer { try? fa.close(); try? fb.close() }
        while true {
            if flag.isSet { return nil }
            var equal = true
            var empty = false
            autoreleasepool {
                let da = fa.readData(ofLength: 1 << 20)
                let db = fb.readData(ofLength: 1 << 20)
                if da != db { equal = false }
                if da.isEmpty { empty = true }
            }
            if !equal { return false }
            if empty { return true }
        }
    }

    private static func compute(_ L: URL, _ R: URL, method: Int, recursive: Bool, hidden: Bool, flag: CmpFlag,
                                progress: @escaping (String) -> Void) -> [CmpRow]? {
        let lm = scan(L, recursive: recursive, hidden: hidden, flag: flag)
        let rm = scan(R, recursive: recursive, hidden: hidden, flag: flag)
        if flag.isSet { return nil }
        let keys = Set(lm.keys).union(rm.keys).sorted()
        var covered = Set<String>()
        func isCovered(_ k: String) -> Bool {
            var r = k
            while let i = r.lastIndex(of: "/") {
                r = String(r[..<i])
                if covered.contains(r) { return true }
            }
            return false
        }
        var rows: [CmpRow] = []
        var n = 0
        let total = keys.count
        for k in keys {
            if flag.isSet { return nil }
            if isCovered(k) { continue }
            let a = lm[k], b = rm[k]
            if let a = a, b == nil {
                rows.append(CmpRow(id: k, status: .onlyLeft, isDir: a.isDir, lURL: a.url, rURL: nil, lSize: a.size, rSize: 0, lDate: a.mtime, rDate: nil))
                if a.isDir { covered.insert(k) }
            } else if a == nil, let b = b {
                rows.append(CmpRow(id: k, status: .onlyRight, isDir: b.isDir, lURL: nil, rURL: b.url, lSize: 0, rSize: b.size, lDate: nil, rDate: b.mtime))
                if b.isDir { covered.insert(k) }
            } else if let a = a, let b = b {
                if a.isDir && b.isDir { continue }
                if a.isDir != b.isDir {
                    rows.append(CmpRow(id: k, status: .typeDiff, isDir: a.isDir, lURL: a.url, rURL: b.url, lSize: a.size, rSize: b.size, lDate: a.mtime, rDate: b.mtime))
                    covered.insert(k)
                    continue
                }
                if a.link != nil || b.link != nil {
                    // ссылки сравниваем по тому, куда они указывают, а не по содержимому
                    let st: CmpStatus = (a.link == b.link) ? .same : .different
                    rows.append(CmpRow(id: k, status: st, isDir: false, lURL: a.url, rURL: b.url, lSize: a.size, rSize: b.size, lDate: a.mtime, rDate: b.mtime))
                    continue
                }
                n += 1
                if n % 50 == 0 { progress(Tf("Сравниваю: %@ из %@", "\(n)", "\(total)")) }
                let dt = a.mtime.timeIntervalSince(b.mtime)
                let newer: CmpStatus = abs(dt) <= 2 ? .different : (dt > 0 ? .leftNewer : .rightNewer)
                var st = CmpStatus.same
                if method == 1 {
                    if a.size != b.size { st = newer }
                    else if let same = sameBytes(a.url, b.url, flag: flag) { st = same ? .same : newer }
                    else if flag.isSet { return nil }
                    else { st = .different }
                } else if method == 0 {
                    if a.size != b.size || abs(dt) > 2 { st = newer }
                }
                rows.append(CmpRow(id: k, status: st, isDir: false, lURL: a.url, rURL: b.url, lSize: a.size, rSize: b.size, lDate: a.mtime, rDate: b.mtime))
            }
        }
        rows.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return rows
    }

    // MARK: выбор и действия

    func select(_ f: Int) { selected = Set(rows.filter { matches($0, f) && $0.status != .same }.map { $0.id }) }
    func selectVisible() { selected = Set(visible.map { $0.id }) }

    func copy(leftToRight: Bool) {
        let sel = rows.filter { selected.contains($0.id) && (leftToRight ? $0.lURL != nil : $0.rURL != nil) }
        guard !sel.isEmpty else { return }
        let dest = leftToRight ? right : left
        let a = NSAlert()
        a.messageText = Tf(leftToRight ? "Копировать слева направо: %@" : "Копировать справа налево: %@", "\(sel.count)")
        a.informativeText = Tf("Файлы и папки будут скопированы в «%@». Если такие уже есть, они уйдут в Корзину.", dest.path)
        a.addButton(withTitle: T("Копировать"))
        a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        running = true
        message = T("Копирую…")
        let d = dest
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            var failed: [String] = []
            for r in sel {
                guard let src = leftToRight ? r.lURL : r.rURL else { continue }
                let target = d.appendingPathComponent(r.id)
                do {
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: target.path) { try fm.trashItem(at: target, resultingItemURL: nil) }
                    try fm.copyItem(at: src, to: target)
                } catch { failed.append(r.id + ": " + error.localizedDescription) }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.running = false
                TPState.shared.reloadAll()
                TPState.showErrors(failed)
                self.run()
            }
        }
    }

    /// Удаление выбранного (в Корзину): side 0 — слева, 1 — справа, 2 — с обеих сторон; два подтверждения подряд
    func deleteSelected(side: Int) {
        var targets: [URL] = []
        for r in rows where selected.contains(r.id) {
            if side != 1, let u = r.lURL { targets.append(u) }
            if side != 0, let u = r.rURL { targets.append(u) }
        }
        guard !targets.isEmpty else { return }
        let sideName = side == 0 ? T("Слева") : (side == 1 ? T("Справа") : T("Слева и справа"))
        var names = targets.prefix(8).map { $0.lastPathComponent }.joined(separator: "\n")
        if targets.count > 8 { names += "\n" + Tf("Ещё: %@", "\(targets.count - 8)") }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = Tf("Удалить выбранное: %@?", "\(targets.count)")
        a.informativeText = sideName + "\n\n" + names + "\n\n" + T("Папки удаляются вместе со всем содержимым.")
        a.addButton(withTitle: T("Продолжить"))
        a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let b = NSAlert()
        b.alertStyle = .critical
        b.messageText = T("Вы уверены?")
        b.informativeText = Tf("В Корзину уйдёт: %@ (%@). Вернуть можно из Корзины.", "\(targets.count)", sideName)
        b.addButton(withTitle: T("Отмена"))
        b.addButton(withTitle: T("Удалить"))
        b.buttons[1].hasDestructiveAction = true
        guard b.runModal() == .alertSecondButtonReturn else { return }
        running = true
        message = T("Удаляю…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failed: [String] = []
            for u in targets {
                do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }
                catch { failed.append(u.lastPathComponent + ": " + error.localizedDescription) }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.running = false
                TPState.shared.reloadAll()
                TPState.showErrors(failed)
                self.run()
            }
        }
    }

    /// Отличающиеся элементы верхнего уровня отмечаются в панелях файлового менеджера (если панели открыты на этих же папках)
    func markInPanes() {
        let diff = rows.filter { $0.status != .same }
        let top = Set(diff.map { $0.id.split(separator: "/").first.map(String.init) ?? $0.id })
        if FilesLauncher.isAvailable {              // «Файл менеджер» — отдельное приложение: передаём ему
            CmpWindowController.shared.close()
            FilesLauncher.openMarks(FilesMarkRequest(left: left.path, right: right.path, names: Array(top)))
            return
        }
        let st = TPState.shared
        for (i, root) in [left, right].enumerated() {
            let p = st.panes[i]
            guard !p.offDisk, p.dir.standardizedFileURL.path == root.standardizedFileURL.path else { continue }
            p.marked = Set(p.items.filter { !$0.isParent && top.contains($0.name) }.map { $0.id })
        }
        CmpWindowController.shared.close()
        TPWindowController.shared.show()
    }

    func choose(left isLeft: Bool) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.directoryURL = isLeft ? left : right
        if p.runModal() == .OK, let u = p.url {
            if isLeft { left = u } else { right = u }
            rows = []; finished = false; message = ""
        }
    }

    func swap() {
        let t = left; left = right; right = t
        rows = []; finished = false; message = ""
    }
}

// MARK: Интерфейс

struct CmpPanel: View {
    @ObservedObject var m: CmpModel
    @State private var diffRow: CmpRow?
    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    private func side(_ size: Int64, _ date: Date?, folder: Bool, exists: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if exists {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).font(.system(size: 12))
                if let d = date, !folder { Text(Self.dateFmt.string(from: d)).font(.system(size: 10.5)).foregroundColor(.secondary) }
            } else {
                Text("—").foregroundColor(.secondary)
            }
        }
    }

    private func pathBox(_ title: String, _ url: URL, left: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundColor(.secondary)
            HStack(spacing: 6) {
                Text(url.path).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .mInset()
                Button(T("Выбрать…")) { m.choose(left: left) }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                pathBox(T("Слева"), m.left, left: true)
                Button { m.swap() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .buttonStyle(MIconButtonStyle()).help(T("Поменять местами"))
                pathBox(T("Справа"), m.right, left: false)
            }
            HStack(spacing: 14) {
                MSegmentTabs(selection: $m.method, titles: [T("Размер и дата"), T("Содержимое"), T("Только имена")], tags: [0, 1, 2])
                Toggle(T("Вложенные папки"), isOn: $m.recursive)
                Toggle(T("Скрытые файлы"), isOn: $m.hidden)
                Spacer(minLength: 0)
                if m.running {
                    Button(T("Остановить")) { m.cancel(); m.message = T("Остановлено") }
                } else {
                    Button(T("Сравнить")) { m.run() }.buttonStyle(MButtonStyle(prominent: true))
                }
            }
            if m.method == 1 {
                Text(T("Файлы одного размера читаются целиком: на больших папках это может занять время."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(12)
        .mZone()
    }

    private var filters: some View {
        MSegmentTabs(selection: $m.filter,
                     titles: [Tf("Различия (%@)", "\(m.count(0))"), Tf("Только слева (%@)", "\(m.count(1))"),
                              Tf("Только справа (%@)", "\(m.count(2))"), Tf("Изменённые (%@)", "\(m.count(3))"),
                              Tf("Одинаковые (%@)", "\(m.count(4))"), Tf("Все (%@)", "\(m.count(5))")],
                     tags: [0, 1, 2, 3, 4, 5])
    }

    private func row(_ r: CmpRow) -> some View {
        let on = m.selected.contains(r.id)
        return HStack(spacing: 8) {
            Button {
                if on { m.selected.remove(r.id) } else { m.selected.insert(r.id) }
            } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundColor(on ? .accentColor : .secondary)
            }
            .buttonStyle(.plain)
            Image(systemName: r.isDir ? "folder.fill" : r.status.symbol).foregroundColor(r.isDir ? .secondary : r.status.color).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                if !r.parent.isEmpty { Text(r.parent).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(1).truncationMode(.head) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(r.status.label).font(.system(size: 11.5)).foregroundColor(r.status.color).frame(width: 110, alignment: .leading)
            side(r.lSize, r.lDate, folder: r.isDir, exists: r.lURL != nil).frame(width: 130, alignment: .leading)
            side(r.rSize, r.rDate, folder: r.isDir, exists: r.rURL != nil).frame(width: 130, alignment: .leading)
            Button { diffRow = r } label: { Image(systemName: "text.magnifyingglass") }
                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Чем отличаются файлы"))
                .opacity(r.bothFiles && r.status != .same ? 1 : 0)
                .disabled(!(r.bothFiles && r.status != .same))
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(on ? Color.accentColor.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if on { m.selected.remove(r.id) } else { m.selected.insert(r.id) }
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 16, height: 1)
                Color.clear.frame(width: 18, height: 1)
                Text(T("Имя")).frame(maxWidth: .infinity, alignment: .leading)
                Text(T("Состояние")).frame(width: 110, alignment: .leading)
                Text(T("Слева")).frame(width: 130, alignment: .leading)
                Text(T("Справа")).frame(width: 130, alignment: .leading)
                Color.clear.frame(width: 16, height: 1)
            }
            .font(.caption).foregroundColor(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            Divider()
            if m.rows.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: m.finished ? "checkmark.circle" : "rectangle.split.2x1").font(.system(size: 34)).foregroundColor(.secondary.opacity(0.6))
                    Text(m.running ? m.message : (m.finished ? T("Папки одинаковые") : T("Выберите папки и нажмите «Сравнить»")))
                        .font(.callout).foregroundColor(.secondary)
                    if m.running { ProgressView().scaleEffect(0.6) }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(m.visible) { r in
                            row(r)
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
        .mZone()
    }

    private var bottom: some View {
        MButtonPanel(status: m.selected.isEmpty ? m.message : Tf("Выбрано: %@", "\(m.selected.count)") + (m.message.isEmpty ? "" : " · " + m.message),
                     busy: m.running) {
            Menu(T("Выбрать")) {
                Button(T("Все различия")) { m.select(0) }
                Button(T("Только слева")) { m.select(1) }
                Button(T("Только справа")) { m.select(2) }
                Button(T("Изменённые")) { m.select(3) }
                Divider()
                Button(T("Всё в списке")) { m.selectVisible() }
                Button(T("Снять выбор")) { m.selected = [] }
            }
            .frame(maxWidth: .infinity)
            .disabled(m.rows.isEmpty)
            mPanelButton(T("Отметить в панелях")) { m.markInPanes() }.disabled(m.rows.isEmpty)
            mPanelButton(T("Копировать слева направо")) { m.copy(leftToRight: true) }.disabled(m.selected.isEmpty || m.running)
            mPanelButton(T("Копировать справа налево")) { m.copy(leftToRight: false) }.disabled(m.selected.isEmpty || m.running)
            Menu(T("Удалить выбранное")) {
                Button(T("Слева")) { m.deleteSelected(side: 0) }
                Button(T("Справа")) { m.deleteSelected(side: 1) }
                Button(T("Слева и справа")) { m.deleteSelected(side: 2) }
            }
            .frame(maxWidth: .infinity)
            .disabled(m.selected.isEmpty || m.running)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "rectangle.split.2x1", title: T("Сравнение папок"),
                           subtitle: T("Что есть только в одной папке и что отличается; выбранное копируется в любую сторону"))
            controls
            filters.frame(maxWidth: .infinity, alignment: .leading)
            table
            bottom
        }
        .padding(10)
        .frame(minWidth: 900, minHeight: 560)
        .background(MTheme.window)
        .sheet(item: $diffRow) { r in CmpDiffView(row: r) { diffRow = nil } }
    }
}

// MARK: Чем отличаются два файла

struct CmpDiffLine: Identifiable {
    let id: Int
    let text: String
    let kind: Int        // 0 без изменений, 1 добавлено (справа), 2 удалено (слева), 3 место, 4 заголовок
}

struct CmpDiffView: View {
    let row: CmpRow
    let close: () -> Void
    @State private var lines: [CmpDiffLine] = []
    @State private var note = ""
    @State private var loading = true

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(row.id).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(T("Закрыть"), action: close)
            }
            HStack(spacing: 14) {
                Label(T("Красным: есть только слева"), systemImage: "minus.square.fill").foregroundColor(.red)
                Label(T("Зелёным: есть только справа"), systemImage: "plus.square.fill").foregroundColor(.green)
                Spacer()
            }
            .font(.caption)
            Group {
                if loading {
                    VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity)
                } else if !note.isEmpty {
                    VStack { Spacer(); Text(note).foregroundColor(.secondary); Spacer() }.frame(maxWidth: .infinity)
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines) { l in
                                Text(l.text.isEmpty ? " " : l.text)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(l.kind == 4 ? .secondary : .primary)
                                    .padding(.horizontal, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Self.lineColor(l.kind))
                            }
                        }
                    }
                }
            }
            .mZone()
        }
        .padding(12)
        .frame(minWidth: 780, minHeight: 500)
        .onAppear { load() }
    }

    private static func lineColor(_ kind: Int) -> Color {
        switch kind {
        case 1: return Color.green.opacity(0.18)
        case 2: return Color.red.opacity(0.16)
        case 3: return Color.accentColor.opacity(0.10)
        default: return Color.clear
        }
    }

    private func load() {
        let l = row.lURL, r = row.rURL
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [CmpDiffLine] = []
            var msg = ""
            func isText(_ u: URL) -> Bool {
                guard let fh = try? FileHandle(forReadingFrom: u) else { return false }
                defer { try? fh.close() }
                return !fh.readData(ofLength: 8192).contains(0)
            }
            if let l = l, let r = r {
                func fsize(_ u: URL) -> Int { ((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0 }
                let big = fsize(l) > 3_000_000 || fsize(r) > 3_000_000
                if big { msg = T("Файл слишком большой для просмотра различий") }
                else if !isText(l) || !isText(r) { msg = T("Это не текстовые файлы: различия построчно показать нельзя") }
                else {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
                    p.arguments = ["-u", l.path, r.path]
                    let pipe = Pipe()
                    p.standardOutput = pipe
                    p.standardError = Pipe()
                    do {
                        try p.run()
                        let data = pipe.fileHandleForReading.readDataToEndOfFile()
                        p.waitUntilExit()
                        let text = String(decoding: data, as: UTF8.self)
                        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
                        for (i, s) in all.prefix(5000).enumerated() {
                            let line = String(s)
                            var k = 0
                            if line.hasPrefix("+++") || line.hasPrefix("---") { k = 4 }
                            else if line.hasPrefix("@@") { k = 3 }
                            else if line.hasPrefix("+") { k = 1 }
                            else if line.hasPrefix("-") { k = 2 }
                            out.append(CmpDiffLine(id: i, text: line, kind: k))
                        }
                        if out.allSatisfy({ $0.text.isEmpty }) { msg = T("Текст файлов одинаковый: отличается только дата или права") }
                    } catch { msg = error.localizedDescription }
                }
            }
            DispatchQueue.main.async {
                lines = out
                note = msg
                loading = false
            }
        }
    }
}

// MARK: Окно

final class CmpWindowController: NSObject, NSWindowDelegate {
    static let shared = CmpWindowController()
    private var window: NSWindow?

    func show(left: URL, right: URL) {
        let m = CmpModel.shared
        if m.left != left || m.right != right {
            m.left = left; m.right = right
            m.rows = []; m.finished = false; m.message = ""; m.selected = []
        }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 900, height: 560)
            w.contentView = NSHostingView(rootView: LangRefresh { CmpPanel(m: CmpModel.shared).mToolStyle() })
            w.delegate = self
            if !w.setFrameUsingName("FolderCompareWindow") { w.center() }
            w.setFrameAutosaveName("FolderCompareWindow")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Сравнение папок")
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    @objc private func languageChanged() { window?.title = T("Сравнение папок") }

    func windowWillClose(_ notification: Notification) {
        CmpModel.shared.cancel()
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let w = window
        window = nil
        unloadClosedWindow(w)
    }
}

extension TPState {
    /// F9: сравнить папки, открытые в панелях (только на этом Mac)
    func compareFolders() {
        let l = panes[0], r = panes[1]
        if l.offDisk || r.offDisk {
            status = T("Сравнение работает только для папок на этом Mac")
            return
        }
        CmpWindowController.shared.show(left: l.dir, right: r.dir)
    }
}
