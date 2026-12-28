// «Пуск» — меню приложений в стиле кнопки ПУСК из Windows.
// Открывается кликом по иконке в Dock. Категории — автоматические (из Info.plist приложений)
// и свои; раскладку можно менять перетаскиванием или через контекстное меню.
import SwiftUI
import AppKit
import CoreServices
import IOKit.pwr_mgt
import IOKit.hid
import Carbon
import ApplicationServices
import Security
import UniformTypeIdentifiers

// Запущено как отдельное приложение «Монтаж» (вложенный пакет внутри «Пуска») — открывается только монтаж
if MontageLauncher.isStandalone { MontageStandalone.run() }
if DrawingLauncher.isStandalone { DrawingStandalone.run() }
if ConvertLauncher.isStandalone { ConvertStandalone.run() }
if FilesLauncher.isStandalone { FilesStandalone.run() }

let allCategory = "Все приложения"
/// Вкладка быстрого доступа к сайтам (служебное имя, как у категорий)
let webCategory = "Сайты"
/// Вкладка «Недавние»: 100 последних документов, с которыми работали на этом Маке (по данным Spotlight)
let recentCategory = "Недавние"

// Допустимые размеры окна — чтобы вёрстка не ломалась
let minWindowSize = NSSize(width: 640, height: 440)
let maxWindowSize = NSSize(width: 1100, height: 800)
let defaultWindowSize = NSSize(width: 800, height: 679)   // +114: ещё один ряд значков (значок 52 + название 32 + отступы)

let builtInNames = ["Работа", "Разработка", "Графика и фото", "Медиа", "Игры", "Общение",
                    "Утилиты", "Образование", "Финансы", "Образ жизни", "Прочее"]

func symbol(for category: String) -> String {
    switch category {
    case allCategory: return "square.grid.2x2.fill"
    case webCategory: return "globe"
    case recentCategory: return "clock"
    case "Работа": return "briefcase"
    case "Разработка": return "hammer"
    case "Графика и фото": return "paintbrush"
    case "Медиа": return "play.rectangle"
    case "Игры": return "gamecontroller"
    case "Общение": return "bubble.left.and.bubble.right"
    case "Утилиты": return "wrench.and.screwdriver"
    case "Образование": return "book"
    case "Финансы": return "creditcard"
    case "Образ жизни": return "leaf"
    case "Прочее": return "square.grid.2x2"
    default: return "folder"
    }
}

/// Цвет значка категории (для режима «Цветные», как в «Сейфе»)
func iconColor(for category: String) -> Color {
    switch category {
    case recentCategory: return Color(red: 0.96, green: 0.55, blue: 0.10)
    case allCategory: return Color(red: 0.04, green: 0.40, blue: 0.95)
    case webCategory: return Color(red: 0.20, green: 0.65, blue: 0.85)
    case "Работа": return Color(red: 0.55, green: 0.40, blue: 0.30)
    case "Разработка": return Color(red: 0.45, green: 0.35, blue: 0.85)
    case "Графика и фото": return Color(red: 0.92, green: 0.35, blue: 0.55)
    case "Медиа": return Color(red: 0.90, green: 0.25, blue: 0.25)
    case "Игры": return Color(red: 0.25, green: 0.70, blue: 0.40)
    case "Общение": return Color(red: 0.20, green: 0.72, blue: 0.55)
    case "Утилиты": return Color(red: 0.50, green: 0.55, blue: 0.62)
    case "Образование": return Color(red: 0.95, green: 0.65, blue: 0.10)
    case "Финансы": return Color(red: 0.15, green: 0.60, blue: 0.35)
    case "Образ жизни": return Color(red: 0.55, green: 0.75, blue: 0.20)
    case "Прочее": return Color(red: 0.60, green: 0.60, blue: 0.65)
    default:
        // свои категории: цвет по названию, чтобы он не менялся между запусками
        let palette: [Color] = [Color(red: 0.35, green: 0.45, blue: 0.90), Color(red: 0.85, green: 0.40, blue: 0.70),
                                Color(red: 0.20, green: 0.65, blue: 0.70), Color(red: 0.90, green: 0.50, blue: 0.25),
                                Color(red: 0.60, green: 0.40, blue: 0.80), Color(red: 0.30, green: 0.70, blue: 0.35)]
        let h = category.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[h % palette.count]
    }
}

/// Палитра для своих категорий; индекс 0 — голубой цвет папок Finder
let categoryPalette: [Color] = [
    Color(red: 0.36, green: 0.72, blue: 0.96), Color(red: 0.04, green: 0.40, blue: 0.95),
    Color(red: 0.45, green: 0.35, blue: 0.85), Color(red: 0.92, green: 0.35, blue: 0.55),
    Color(red: 0.90, green: 0.25, blue: 0.25), Color(red: 0.96, green: 0.55, blue: 0.10),
    Color(red: 0.95, green: 0.75, blue: 0.10), Color(red: 0.25, green: 0.70, blue: 0.40),
    Color(red: 0.20, green: 0.72, blue: 0.70), Color(red: 0.55, green: 0.40, blue: 0.30),
    Color(red: 0.50, green: 0.55, blue: 0.62), Color(red: 0.20, green: 0.20, blue: 0.24)]
let categorySymbols = ["folder.fill", "star.fill", "heart.fill", "house.fill", "briefcase.fill", "hammer.fill",
                       "gamecontroller.fill", "music.note", "film", "photo", "book.fill", "graduationcap.fill",
                       "globe", "cart.fill", "creditcard.fill", "airplane", "car.fill", "leaf.fill",
                       "flame.fill", "bolt.fill", "lock.fill", "key.fill", "gearshape.fill", "tray.full.fill",
                       "person.fill", "pawprint.fill", "camera.fill", "paintbrush.fill"]

/// Значок и цвет своей категории (меняются правым кликом)
struct CatStyle: Codable, Equatable {
    var symbol: String
    var color: Int
}

/// Значок категории: обычный символ или цветной скруглённый квадрат с белым знаком
struct CategoryIconView: View {
    let name: String
    var colored: Bool
    var style: CatStyle? = nil
    /// свои категории (не встроенные и не служебные) рисуем как папки macOS
    private var isCustom: Bool {
        ![allCategory, webCategory, recentCategory].contains(name) && !builtInNames.contains(name)
    }
    var body: some View {
        let st = style ?? CatStyle(symbol: "folder.fill", color: 0)
        let col = categoryPalette[min(max(st.color, 0), categoryPalette.count - 1)]
        if colored && isCustom && st.symbol == "folder.fill" {
            Image(systemName: "folder.fill")
                .font(.system(size: 17))
                .foregroundColor(col)   // по умолчанию — голубой цвет папок Finder
                .frame(width: 22, height: 20)
        } else if colored && isCustom {
            Image(systemName: st.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(col))
                .frame(width: 22)
        } else if colored {
            Image(systemName: symbol(for: name))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(iconColor(for: name)))
                .frame(width: 22)
        } else {
            Image(systemName: symbol(for: name)).frame(width: 20)
        }
    }
}

// MARK: - Модель

struct AppItem: Identifiable, Hashable {
    let id: String          // bundle id (или путь, если его нет)
    let name: String
    let path: String
    let autoCategory: String
    var aliases: [String] = []     // другие названия (русское, английское, из локализаций) — для поиска
}

struct WebLink: Codable, Identifiable {
    var id = UUID()
    var title: String
    var url: String
    var folder: UUID? = nil
    var opens: Int? = nil          // сколько раз сайт открывали — для сортировки «Частые»
}

struct WebFolder: Codable, Identifiable {
    var id = UUID()
    var title: String
}

/// Черновик папки (id == nil — новая)
struct FolderDraft: Identifiable {
    let key = UUID()
    var id: UUID?
    var title: String
}

/// Черновик ссылки в окне добавления/правки (id == nil — новая)
struct LinkDraft: Identifiable {
    let key = UUID()
    var id: UUID?
    var title: String
    var url: String
    var folder: UUID? = nil
}

struct Config: Codable {
    var customCategories: [String] = []
    var assignments: [String: String] = [:]
    var links: [WebLink]? = nil
    var folders: [WebFolder]? = nil
    var linkSort: String? = nil      // manual | alpha | usage
}

extension Notification.Name {
    static let languageChanged = Notification.Name("ru.local.StartMenu.languageChanged")
}

final class Store: ObservableObject, @unchecked Sendable {
    @Published var apps: [AppItem] = []
    @Published var customCategories: [String] = []
    @Published var assignments: [String: String] = [:]
    @Published var selected = allCategory
    @Published var showTick = 0
    @Published var uninstall: UninstallModel? = nil
    @Published var clean: CleanModel? = nil
    @Published var maint: MaintModel? = nil
    @Published var big: BigFilesModel? = nil
    @Published var pwRequest: PasswordRequest? = nil
    @Published var pwTool: ToolKind? = nil
    @Published var language: AppLanguage = Loc.setting
    @Published var theme: AppTheme = AppTheme.setting
    @Published var links: [WebLink] = []
    @Published var linkSort: String = "manual"      // порядок значков во вкладке «Сайты»: manual | alpha | usage
    @Published var linkDraft: LinkDraft? = nil
    @Published var folders: [WebFolder] = []
    @Published var openFolder: UUID? = nil
    @Published var folderDraft: FolderDraft? = nil
    /// категория, у которой сейчас меняют значок и цвет
    @Published var styleEditing: String? = nil
    @Published var catStyles: [String: CatStyle] = {
        guard let d = UserDefaults.standard.data(forKey: "category.styles"),
              let v = try? JSONDecoder().decode([String: CatStyle].self, from: d) else { return [:] }
        return v
    }()
    func setCatStyle(_ name: String, _ st: CatStyle) {
        catStyles[name] = st
        saveCatStyles()
    }
    private func saveCatStyles() {
        if let d = try? JSONEncoder().encode(catStyles) { UserDefaults.standard.set(d, forKey: "category.styles") }
    }
    @Published var showSettings = false

    // «Не давать уснуть»: пока включено, Мак и экран не засыпают от бездействия (как Amphetamine).
    // Закрытие крышки всё равно усыпляет Мак. При выходе из приложения система снимает блокировку сама.
    @Published var keepAwake = false
    private var awakeAssertion: IOPMAssertionID = 0
    func setKeepAwake(_ on: Bool) {
        if on {
            guard awakeAssertion == 0 else { keepAwake = true; return }
            var id: IOPMAssertionID = 0
            let r = IOPMAssertionCreateWithName("PreventUserIdleDisplaySleep" as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "StartForMac: не давать компьютеру уснуть" as CFString, &id)
            if r == kIOReturnSuccess { awakeAssertion = id; keepAwake = true }
        } else {
            if awakeAssertion != 0 { IOPMAssertionRelease(awakeAssertion); awakeAssertion = 0 }
            keepAwake = false
        }
        minimize?.setAwake(keepAwake)
    }
    @Published var quitAll: QuitAllModel? = nil
    @Published var fmt: FormatModel? = nil
    var minimize: MinimizeController?
    @Published var iconTick = 0
    private var iconMemory: [UUID: NSImage] = [:]
    private var iconAttempted = Set<UUID>()
    static weak var current: Store?
    @Published var showPermissions = false
    /// Какие кнопки показывать под списком категорий («Новая категория» есть всегда)
    @Published var menuShowMinimize = UserDefaults.standard.object(forKey: "menu.showMinimize") as? Bool ?? false {
        didSet { UserDefaults.standard.set(menuShowMinimize, forKey: "menu.showMinimize") }
    }
    @Published var menuShowStickers = UserDefaults.standard.object(forKey: "menu.showStickers") as? Bool ?? false {
        didSet { UserDefaults.standard.set(menuShowStickers, forKey: "menu.showStickers") }
    }
    @Published var menuShowHotkeys = UserDefaults.standard.object(forKey: "menu.showHotkeys") as? Bool ?? false {
        didSet { UserDefaults.standard.set(menuShowHotkeys, forKey: "menu.showHotkeys") }
    }
    // кнопки в верхней строке главного окна (рядом с шестерёнкой): по умолчанию все показаны
    @Published var headerShowAwake = UserDefaults.standard.object(forKey: "header.showAwake") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headerShowAwake, forKey: "header.showAwake") }
    }
    @Published var headerShowTimer = UserDefaults.standard.object(forKey: "header.showTimer") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headerShowTimer, forKey: "header.showTimer") }
    }
    @Published var headerShowCalc = UserDefaults.standard.object(forKey: "header.showCalc") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headerShowCalc, forKey: "header.showCalc") }
    }
    @Published var headerShowClip = UserDefaults.standard.object(forKey: "header.showClip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headerShowClip, forKey: "header.showClip") }
    }
    @Published var menuShowLock = UserDefaults.standard.object(forKey: "menu.showLock") as? Bool ?? false {
        didSet { UserDefaults.standard.set(menuShowLock, forKey: "menu.showLock") }
    }
    @Published var menuShowPower = UserDefaults.standard.object(forKey: "menu.showPower") as? Bool ?? false {
        didSet { UserDefaults.standard.set(menuShowPower, forKey: "menu.showPower") }
    }
    @Published var fullDiskAccess = true
    @Published var accessibility = true
    @Published var screenRecording = true
    @Published var inputMonitoring: Bool? = nil
    /// Расширение Finder («Создать» в контекстном меню): true — включено, false — выключено, nil — система его не знает
    @Published var finderExtension: Bool? = nil
    static var suppressAutoHide = false

    private var iconCache: [String: NSImage] = [:]
    private let configURL: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartMenu", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        configURL = dir.appendingPathComponent("config.json")
        if let data = try? Data(contentsOf: configURL),
           let cfg = try? JSONDecoder().decode(Config.self, from: data) {
            customCategories = cfg.customCategories
            assignments = cfg.assignments
            links = cfg.links ?? []
            linkSort = cfg.linkSort ?? "manual"
            folders = cfg.folders ?? []
        }
        Store.current = self
        rescan()
        refreshPermissions()
        // при первом запуске сами спрашиваем про разрешения
        if (!fullDiskAccess || !accessibility) && !UserDefaults.standard.bool(forKey: "askedPermissions") {
            UserDefaults.standard.set(true, forKey: "askedPermissions")
            showPermissions = true
        }
    }

    func refreshPermissions() {
        fullDiskAccess = Permissions.hasFullDiskAccess()
        accessibility = Permissions.hasAccessibility()
        screenRecording = CGPreflightScreenCaptureAccess()
        inputMonitoring = Permissions.inputMonitoringState()
        finderExtension = FinderNew.extensionState()
    }

    var permissionsOK: Bool { fullDiskAccess && accessibility }

    private func save() {
        let cfg = Config(customCategories: customCategories, assignments: assignments, links: links, folders: folders, linkSort: linkSort)
        if let data = try? JSONEncoder().encode(cfg) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    // Категории

    func category(of app: AppItem) -> String { assignments[app.id] ?? app.autoCategory }

    // Быстрый доступ к сайтам

    /// Адрес для открытия: если схема не указана, для IP-адреса и localhost берём http://, для сайтов https://.
    /// Сохраняем адрес в том виде, как его ввёл пользователь.
    static func normalizedURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.contains("://") {
            guard let u = URL(string: t), let h = u.host, !h.isEmpty,
                  u.scheme == "http" || u.scheme == "https" else { return nil }
            return u
        }
        guard let probe = URL(string: "http://" + t), let h = probe.host, !h.isEmpty else { return nil }
        let isIPv4 = h.split(separator: ".", omittingEmptySubsequences: false).count == 4
            && h.split(separator: ".").allSatisfy { Int($0) != nil }
        let isIPv6 = h.contains(":")
        if isIPv4 || isIPv6 || h == "localhost" { return probe }
        guard h.contains(".") else { return nil }
        return URL(string: "https://" + t)
    }

    // Значки сайтов: берём у самого сайта (apple-touch-icon / favicon) и кладём в ~/Library/Application Support/StartMenu/icons

    private var iconDir: URL {
        let dir = configURL.deletingLastPathComponent().appendingPathComponent("icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func linkIcon(_ l: WebLink) -> NSImage? {
        if let i = iconMemory[l.id] { return i }
        if let i = NSImage(contentsOf: linkCustomURL(l.id)) {
            iconMemory[l.id] = i
            return i
        }
        if let i = NSImage(contentsOf: iconDir.appendingPathComponent("\(l.id.uuidString).png")) {
            iconMemory[l.id] = i
            return i
        }
        return nil
    }

    /// Докачивает значки тем сайтам, у которых их ещё нет (по одной попытке за запуск)
    func ensureIcons() {
        for l in links where linkIcon(l) == nil && !iconAttempted.contains(l.id) {
            iconAttempted.insert(l.id)
            fetchIcon(l)
        }
    }

    // Свои иконки сайтов (только в «Пуске»): лежат отдельно от значков, взятых у самих сайтов

    private var linkCustomDir: URL { configURL.deletingLastPathComponent().appendingPathComponent("LinkIcons", isDirectory: true) }

    private func linkCustomURL(_ id: UUID) -> URL { linkCustomDir.appendingPathComponent(id.uuidString + ".png") }

    func hasCustomLinkIcon(_ l: WebLink) -> Bool {
        FileManager.default.fileExists(atPath: linkCustomURL(l.id).path)
    }

    func chooseIcon(for link: WebLink) {
        IconPickerController.shared.show(
            name: link.title,
            icon: { [weak self] in self?.linkIcon(link) ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil) ?? NSImage() },
            hasCustom: { [weak self] in self?.hasCustomLinkIcon(link) ?? false },
            apply: { [weak self] img in self?.setCustomIcon(for: link, image: img) },
            reset: { [weak self] in self?.resetIcon(link) },
            store: self)
    }

    func setCustomIcon(for link: WebLink, image src: NSImage) {
        guard let png = Store.squarePNG(src) else { return }
        try? FileManager.default.createDirectory(at: linkCustomDir, withIntermediateDirectories: true)
        try? png.write(to: linkCustomURL(link.id), options: .atomic)
        iconMemory[link.id] = nil
        iconTick += 1
    }

    /// Возвращает значок, взятый у самого сайта (если его не было — докачивает)
    func resetIcon(_ link: WebLink) {
        try? FileManager.default.removeItem(at: linkCustomURL(link.id))
        iconMemory[link.id] = nil
        iconAttempted.remove(link.id)
        iconTick += 1
        ensureIcons()
    }

    private func forgetIcon(_ id: UUID) {
        iconMemory[id] = nil
        iconAttempted.remove(id)
        try? FileManager.default.removeItem(at: iconDir.appendingPathComponent("\(id.uuidString).png"))
    }

    private func fetchIcon(_ l: WebLink) {
        guard let base = Store.normalizedURL(l.url) else { return }
        let id = l.id
        let file = iconDir.appendingPathComponent("\(id.uuidString).png")
        Task.detached(priority: .utility) { [weak self] in
            guard let png = await Store.downloadIconPNG(for: base) else { return }
            try? png.write(to: file, options: .atomic)
            DispatchQueue.main.async {
                self?.iconMemory[id] = nil
                self?.iconTick += 1
            }
        }
    }

    private static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 6)
        r.setValue("Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                   forHTTPHeaderField: "User-Agent")
        return r
    }

    /// Ищет значок сайта: сперва в разметке страницы, потом /favicon.ico
    private static func downloadIconPNG(for base: URL) async -> Data? {
        var candidates: [(Int, URL)] = []
        if let (data, _) = try? await URLSession.shared.data(for: request(base)) {
            let html = String(decoding: data.prefix(600_000), as: UTF8.self)
            let tagRx = try? NSRegularExpression(pattern: "<link[^>]+>", options: [.caseInsensitive])
            let relRx = try? NSRegularExpression(pattern: "rel\\s*=\\s*[\"']([^\"']+)[\"']", options: [.caseInsensitive])
            let hrefRx = try? NSRegularExpression(pattern: "href\\s*=\\s*[\"']([^\"']+)[\"']", options: [.caseInsensitive])
            func first(_ rx: NSRegularExpression?, _ str: String) -> String? {
                let ns = str as NSString
                guard let m = rx?.firstMatch(in: str, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
                return ns.substring(with: m.range(at: 1))
            }
            let ns = html as NSString
            for m in tagRx?.matches(in: html, range: NSRange(location: 0, length: ns.length)) ?? [] {
                let tag = ns.substring(with: m.range)
                guard let rel = first(relRx, tag)?.lowercased(), rel.contains("icon"),
                      let href = first(hrefRx, tag),
                      let u = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL else { continue }
                candidates.append((rel.contains("apple-touch") ? 0 : 1, u))
            }
        }
        candidates.sort { $0.0 < $1.0 }
        var urls = candidates.map { $0.1 }
        if var c = URLComponents(url: base, resolvingAgainstBaseURL: true) {
            c.path = "/favicon.ico"; c.query = nil; c.fragment = nil
            if let u = c.url { urls.append(u) }
        }
        for u in urls {
            guard let (data, resp) = try? await URLSession.shared.data(for: request(u)),
                  (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                  let img = NSImage(data: data), img.size.width >= 16,
                  let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            return png
        }
        return nil
    }

    func saveLink(_ d: LinkDraft) {
        guard let u = Store.normalizedURL(d.url) else { return }
        let title = d.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = d.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = d.id.flatMap { id in links.first(where: { $0.id == id }) }
        let link = WebLink(id: d.id ?? UUID(), title: title.isEmpty ? (u.host ?? typed) : title, url: typed,
                           folder: existing?.folder ?? d.folder, opens: existing?.opens)
        if let id = d.id, let i = links.firstIndex(where: { $0.id == id }) {
            if links[i].url != link.url { forgetIcon(id) }
            links[i] = link
        } else { links.append(link) }
        save()
        ensureIcons()
    }

    func saveFolder(_ d: FolderDraft) {
        let t = d.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if let id = d.id, let i = folders.firstIndex(where: { $0.id == id }) { folders[i].title = t }
        else { folders.append(WebFolder(title: t)) }
        save()
    }

    /// Удаляет папку; сайты из неё не пропадают, а выходят в корень вкладки
    func deleteFolder(_ f: WebFolder) {
        for i in links.indices where links[i].folder == f.id { links[i].folder = nil }
        folders.removeAll { $0.id == f.id }
        if openFolder == f.id { openFolder = nil }
        save()
    }

    // Порядок значков: вручную (порядок в массиве), по алфавиту или по частоте открытия

    func sortedLinks(_ list: [WebLink]) -> [WebLink] {
        switch linkSort {
        case "alpha":
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case "usage":
            return list.enumerated().sorted { a, b in
                let x = a.element.opens ?? 0, y = b.element.opens ?? 0
                return x != y ? x > y : a.offset < b.offset
            }.map { $0.element }
        default:
            return list
        }
    }

    func setLinkSort(_ mode: String) {
        guard linkSort != mode else { return }
        linkSort = mode
        save()
    }

    /// Если сейчас не ручной порядок, фиксируем показанный порядок и переходим на ручной: значки не «прыгают»
    private func switchToManual() {
        guard linkSort != "manual" else { return }
        links = sortedLinks(links)
        linkSort = "manual"
    }

    /// Ставит сайт перед другим сайтом (в ту же папку)
    func reorder(_ id: UUID, before target: UUID) {
        guard id != target, links.contains(where: { $0.id == id }),
              let t0 = links.first(where: { $0.id == target }) else { return }
        switchToManual()
        guard let from = links.firstIndex(where: { $0.id == id }) else { return }
        var item = links.remove(at: from)
        item.folder = t0.folder
        let to = links.firstIndex(where: { $0.id == target }) ?? links.count
        links.insert(item, at: to)
        save()
    }

    /// Ставит сайт в конец списка папки (или корня)
    func moveLinkToEnd(_ id: UUID, folder: UUID?) {
        guard let from = links.firstIndex(where: { $0.id == id }) else { return }
        switchToManual()
        guard let i = links.firstIndex(where: { $0.id == id }) else { return }
        _ = from
        var item = links.remove(at: i)
        item.folder = folder
        links.append(item)
        save()
    }

    func registerOpen(_ id: UUID) {
        guard let i = links.firstIndex(where: { $0.id == id }) else { return }
        links[i].opens = (links[i].opens ?? 0) + 1
        save()
    }

    func moveLink(_ id: UUID, to folder: UUID?) {
        guard let i = links.firstIndex(where: { $0.id == id }), links[i].folder != folder else { return }
        links[i].folder = folder
        save()
    }

    func deleteLink(_ l: WebLink) {
        links.removeAll { $0.id == l.id }
        forgetIcon(l.id)
        try? FileManager.default.removeItem(at: linkCustomURL(l.id))
        save()
    }

    func setLanguage(_ l: AppLanguage) {
        Loc.setting = l
        language = l
        NotificationCenter.default.post(name: .languageChanged, object: nil)
    }

    func setTheme(_ t: AppTheme) {
        AppTheme.setting = t
        theme = t
        AppTheme.apply()
    }

    var categoryList: [String] {
        let used = Set(apps.map { category(of: $0) })
        var builtIn = used.subtracting(customCategories).sorted()
        if let i = builtIn.firstIndex(of: "Прочее") { builtIn.remove(at: i); builtIn.append("Прочее") }
        return builtIn + customCategories
    }

    var assignableCategories: [String] {
        builtInNames + customCategories
    }

    var currentSelection: String {
        (selected == allCategory || selected == webCategory || selected == recentCategory || categoryList.contains(selected)) ? selected : allCategory
    }

    func count(in category: String) -> Int {
        category == recentCategory ? 0 : category == webCategory ? links.count : category == allCategory ? apps.count : apps.filter { self.category(of: $0) == category }.count
    }

    func isValidNewName(_ name: String) -> Bool {
        !name.isEmpty && name != allCategory && name != webCategory && name != recentCategory && !builtInNames.contains(name) && !customCategories.contains(name)
    }

    func addCategory(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidNewName(name) else { return }
        customCategories.append(name)
        selected = name
        save()
    }

    func renameCategory(_ old: String, to raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != old, isValidNewName(name), let i = customCategories.firstIndex(of: old) else { return }
        customCategories[i] = name
        if let st = catStyles.removeValue(forKey: old) { catStyles[name] = st; saveCatStyles() }
        for (k, v) in assignments where v == old { assignments[k] = name }
        AppGridLayout.shared.rename(old, to: name)
        if selected == old { selected = name }
        save()
    }

    func deleteCategory(_ name: String) {
        customCategories.removeAll { $0 == name }
        if catStyles.removeValue(forKey: name) != nil { saveCatStyles() }
        assignments = assignments.filter { $0.value != name }
        AppGridLayout.shared.reset(name)
        if selected == name { selected = allCategory }
        save()
    }

    func assign(id: String, to category: String) {
        guard let app = apps.first(where: { $0.id == id }) else { return }
        assign(app, to: category)
    }

    func assign(_ app: AppItem, to category: String) {
        if category == app.autoCategory { assignments.removeValue(forKey: app.id) }
        else { assignments[app.id] = category }
        save()
    }

    func resetAssignment(_ app: AppItem) {
        assignments.removeValue(forKey: app.id)
        save()
    }

    // Удаление

    func beginUninstall(_ app: AppItem) {
        let m = UninstallModel(app: app)
        m.wasRunning = Uninstaller.isRunning(app)
        uninstall = m
        let ids = Set(apps.map { $0.id })
        DispatchQueue.global(qos: .userInitiated).async {
            var items = Uninstaller.find(for: app, installedIDs: ids)
            for i in items.indices { items[i].size = Uninstaller.size(of: items[i].url) }
            DispatchQueue.main.async {
                m.items = items
                m.stage = .review
            }
        }
    }

    func performUninstall(_ m: UninstallModel) {
        m.stage = .working
        m.workText = T("Перемещаю в Корзину…")
        Store.suppressAutoHide = true
        let selected = m.selectedItems
        let direct = selected.filter { !$0.needsAdmin }
        let app = m.app
        DispatchQueue.global(qos: .userInitiated).async {
            // закрываем приложение, если оно запущено
            if let bid = Uninstaller.bundleID(of: app) {
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
                running.forEach { $0.terminate() }
                var waited = 0
                while running.contains(where: { !$0.isTerminated }) && waited < 30 {
                    usleep(100_000); waited += 1
                }
                running.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
                if !running.isEmpty { usleep(300_000) }
            }
            DispatchQueue.main.async {
                if direct.isEmpty {
                    self.afterRecycle(m, selected: selected, trashedPaths: [])
                } else {
                    NSWorkspace.shared.recycle(direct.map { $0.url }) { trashed, _ in
                        DispatchQueue.main.async {
                            self.afterRecycle(m, selected: selected, trashedPaths: Set(trashed.keys.map { $0.path }))
                        }
                    }
                }
            }
        }
    }

    private func afterRecycle(_ m: UninstallModel, selected: [Leftover], trashedPaths: Set<String>) {
        m.trashedCount = selected.filter { trashedPaths.contains($0.url.path) }.count
        let remaining = selected.filter { !trashedPaths.contains($0.url.path) }.map { $0.url.path }
        if remaining.isEmpty { finishUninstall(m, failed: []) }
        else { removeWithAdmin(m, paths: remaining) }
    }

    /// То, что не удалось переместить в Корзину, удаляем с правами администратора (запрашивается пароль)
    func removeWithAdmin(_ m: UninstallModel, paths: [String]) {
        m.stage = .working
        m.workText = T("Введите пароль администратора в окне системы…")
        Store.suppressAutoHide = true
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Uninstaller.removeAsAdmin(paths)
            DispatchQueue.main.async {
                let fm = FileManager.default
                let left = paths.filter { fm.fileExists(atPath: $0) }
                m.adminRemoved += paths.count - left.count
                self.finishUninstall(m, failed: left)
            }
        }
    }

    private func finishUninstall(_ m: UninstallModel, failed: [String]) {
        m.failed = failed
        if !FileManager.default.fileExists(atPath: m.app.path) {
            assignments.removeValue(forKey: m.app.id)
            save()
        }
        m.stage = .done
        Store.suppressAutoHide = false
        rescan()
    }

    // Очистка мусора

    func beginClean() {
        if let c = clean, c.stage == .working { ToolWindows.shared.show(.clean, store: self); return }
        let m = CleanModel()
        clean = m
        ToolWindows.shared.show(.clean, store: self)
        let ids = Set(apps.map { $0.id }.filter { !$0.hasPrefix("/") })
        DispatchQueue.global(qos: .userInitiated).async {
            let cats = Junk.scan(installedIDs: ids) { text in
                DispatchQueue.main.async { m.scanText = text }
            }
            DispatchQueue.main.async {
                m.categories = cats
                m.stage = .review
            }
        }
    }

    func performClean(_ m: CleanModel) {
        m.stage = .working
        m.workText = T("Удаляю…")
        let items = m.selectedItems
        // то, что уже лежит в Корзине, удаляется насовсем; всё остальное сначала уходит в Корзину, чтобы ошибку можно было отменить
        let inTrash = Set(m.categories.filter { $0.id == "trash" }.flatMap { $0.items.map { $0.url.path } })
        let emptyDirs = Set(m.categories.filter { $0.id == "emptydirs" }.flatMap { $0.items.map { $0.url.path } })
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var freed: Int64 = 0
            var removed = 0
            var failed: [JunkItem] = []
            var toRecycle: [JunkItem] = []
            for it in items {
                if it.needsAdmin { failed.append(it); continue }
                if inTrash.contains(it.url.path) {
                    do { try fm.removeItem(at: it.url); freed += it.size; removed += 1 }
                    catch { failed.append(it) }
                } else if emptyDirs.contains(it.url.path), !Junk.wholly(it.url, fm) {
                    failed.append(it)            // в папке за это время что-то появилось: не трогаем
                } else {
                    toRecycle.append(it)
                }
            }
            if !toRecycle.isEmpty {
                let sem = DispatchSemaphore(value: 0)
                var moved = Set<String>()
                NSWorkspace.shared.recycle(toRecycle.map { $0.url }) { trashed, _ in
                    moved = Set(trashed.keys.map { $0.path })
                    sem.signal()
                }
                sem.wait()
                for it in toRecycle {
                    if moved.contains(it.url.path) || !fm.fileExists(atPath: it.url.path) { freed += it.size; removed += 1 }
                    else { failed.append(it) }
                }
            }
            // системные файлы удаляем с паролем администратора
            let admin = failed.filter { $0.needsAdmin }
            if !admin.isEmpty {
                DispatchQueue.main.async { m.workText = T("Введите пароль администратора в окне системы…") }
                _ = Uninstaller.removeAsAdmin(admin.map { $0.url.path })
                for it in admin where !fm.fileExists(atPath: it.url.path) {
                    freed += it.size; removed += 1
                }
            }
            let left = failed.filter { fm.fileExists(atPath: $0.url.path) }.map { $0.url.path }
            var reasons: [String: String] = [:]
            for p in left { reasons[p] = Junk.failReason(URL(fileURLWithPath: p), changedEmpty: emptyDirs.contains(p)) }
            DispatchQueue.main.async {
                m.freed = freed
                m.removedCount = removed
                m.failedReason = reasons
                m.failed = left
                m.stage = .done
            }
        }
    }

    // Обслуживание

    func beginMaint() {
        if maint?.running != true { maint = MaintModel() }
        ToolWindows.shared.show(.maint, store: self)
    }
    func beginQuitAll() { quitAll = QuitAllModel() }
    func beginFormat() {
        if fmt == nil || (fmt?.stage != .working && fmt?.speed.running != true) { fmt = FormatModel() }
        ToolWindows.shared.show(.fmt, store: self)
    }
    func beginDisk() { DiskWindowController.shared.show(store: self) }
    func beginDups() { DupWindowController.shared.show(store: self) }
    func beginQR() { QRWindowController.shared.show(store: self) }
    func beginTags(_ urls: [URL] = []) { ATWindowController.shared.show(store: self, urls: urls) }
    func beginAnalyzer(_ urls: [URL] = []) { MAWindowController.shared.show(store: self, urls: urls) }
    func beginReview(_ urls: [URL] = []) { VRWindowController.shared.show(store: self, urls: urls) }
    func beginDrawing(_ urls: [URL] = []) { DrawingLauncher.open(urls) }
    func beginCompare() { CmpWindowController.shared.show(left: CmpModel.shared.left, right: CmpModel.shared.right) }
    func beginUnrar() { UnRarWindowController.shared.show(store: self) }

    func runMaint(_ m: MaintModel) {
        let ids = m.tasks.filter { $0.selected }.map { $0.id }
        guard !ids.isEmpty, !m.running else { return }
        m.running = true
        m.note = T("Выполняю…")
        for id in ids { m.set(id, .running) }
        DispatchQueue.global(qos: .userInitiated).async {
            // 1. то, что не требует пароля
            for id in ids {
                if let result = Maintenance.runUser(id) {
                    DispatchQueue.main.async { m.set(id, result) }
                }
            }
            // 2. всё, что требует администратора, — одним запуском и одним вводом пароля
            let adminIDs = ids.filter { Maintenance.adminCommand($0) != nil }
            if !adminIDs.isEmpty {
                DispatchQueue.main.async { m.note = T("Введите пароль администратора в окне системы…") }
                // вывод каждой команды складываем между метками, чтобы показать причину сбоя
                let script = adminIDs.map { "echo \"@@B:\($0)\"; { \(Maintenance.adminCommand($0)!); } 2>&1; echo \"@@\($0):$?\"" }
                    .joined(separator: "\n")
                let res = Admin.run(tool: "/bin/sh", args: ["-c", script])
                var codes: [String: String] = [:]
                var outputs: [String: String] = [:]
                var current: String?
                for line in res.output.split(separator: "\n", omittingEmptySubsequences: false) {
                    if line.hasPrefix("@@B:") { current = String(line.dropFirst(4)); continue }
                    if line.hasPrefix("@@") {
                        let parts = line.dropFirst(2).split(separator: ":")
                        if parts.count == 2 { codes[String(parts[0])] = String(parts[1]) }
                        current = nil
                        continue
                    }
                    if let c = current { outputs[c, default: ""] += line + "\n" }
                }
                DispatchQueue.main.async {
                    for id in adminIDs {
                        if !res.ok { m.set(id, .failed(Tf("Нет прав администратора: %@", "\(res.detail)"))) }
                        else if codes[id] == "0" { m.set(id, .ok(T("Готово"))) }
                        else { m.set(id, .failed(Maintenance.failure(code: codes[id] ?? "?", output: outputs[id] ?? ""))) }
                    }
                }
            }
            DispatchQueue.main.async {
                m.running = false
                m.note = ""
            }
        }
    }

    // Большие и старые файлы

    func beginBig() {
        if let b = big, b.stage == .working { ToolWindows.shared.show(.big, store: self); return }
        let m = BigFilesModel()
        big = m
        ToolWindows.shared.show(.big, store: self)
        DispatchQueue.global(qos: .userInitiated).async {
            let files = BigFiles.scan { text in
                DispatchQueue.main.async { m.scanText = text }
            }
            DispatchQueue.main.async {
                m.items = files
                m.stage = .review
            }
        }
    }

    func performBig(_ m: BigFilesModel) {
        m.stage = .working
        let selected = m.selectedVisible
        NSWorkspace.shared.recycle(selected.map { $0.url }) { trashed, _ in
            DispatchQueue.main.async {
                let ok = Set(trashed.keys.map { $0.path })
                let done = selected.filter { ok.contains($0.url.path) }
                m.trashedCount = done.count
                m.trashedSize = done.reduce(0) { $0 + $1.size }
                m.failed = selected.filter { !ok.contains($0.url.path) }.map { $0.url.path }
                m.items.removeAll { f in ok.contains(f.url.path) }
                m.stage = .done
            }
        }
    }

    // Иконки

    func icon(for app: AppItem) -> NSImage {
        if let i = iconCache[app.id] { return i }
        let custom = customIconURL(app.id)
        let i = FileManager.default.fileExists(atPath: custom.path) ? (NSImage(contentsOf: custom) ?? NSWorkspace.shared.icon(forFile: app.path))
                                                                   : NSWorkspace.shared.icon(forFile: app.path)
        iconCache[app.id] = i
        return i
    }

    // Свои иконки приложений (только в «Пуске»; сами программы не меняются)

    private var iconsDir: URL { configURL.deletingLastPathComponent().appendingPathComponent("Icons", isDirectory: true) }

    private func customIconURL(_ id: String) -> URL {
        iconsDir.appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".png")
    }

    func hasCustomIcon(_ app: AppItem) -> Bool {
        FileManager.default.fileExists(atPath: customIconURL(app.id).path)
    }

    /// Открывает окно выбора иконки: готовые иконки или картинка с диска
    func chooseIcon(for app: AppItem) {
        IconPickerController.shared.show(
            name: app.name,
            icon: { [weak self] in self?.icon(for: app) ?? NSImage() },
            hasCustom: { [weak self] in self?.hasCustomIcon(app) ?? false },
            apply: { [weak self] img in self?.setCustomIcon(for: app, image: img) },
            reset: { [weak self] in self?.resetIcon(app) },
            store: self)
    }

    func setCustomIcon(for app: AppItem, from url: URL) {
        guard let src = NSImage(contentsOf: url) else { return }
        setCustomIcon(for: app, image: src)
    }

    /// Приводит картинку к квадрату 512×512 (пропорции сохраняются) и возвращает PNG
    static func squarePNG(_ src: NSImage) -> Data? {
        guard src.size.width > 0, src.size.height > 0 else { return nil }
        let side: CGFloat = 512
        let img = NSImage(size: NSSize(width: side, height: side))
        img.lockFocus()
        let k = min(side / src.size.width, side / src.size.height)
        let w = src.size.width * k, h = src.size.height * k
        src.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h),
                 from: .zero, operation: .sourceOver, fraction: 1)
        img.unlockFocus()
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    func setCustomIcon(for app: AppItem, image src: NSImage) {
        guard let png = Store.squarePNG(src) else { return }
        try? FileManager.default.createDirectory(at: iconsDir, withIntermediateDirectories: true)
        try? png.write(to: customIconURL(app.id), options: .atomic)
        iconCache[app.id] = nil
        iconTick += 1
    }

    func resetIcon(_ app: AppItem) {
        try? FileManager.default.removeItem(at: customIconURL(app.id))
        iconCache[app.id] = nil
        iconTick += 1
    }

    // Сканирование

    func rescan() {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Store.scan()
            DispatchQueue.main.async { self.apps = found }
        }
    }

    static func mapCategory(_ type: String) -> String {
        let s = type.replacingOccurrences(of: "public.app-category.", with: "")
        if s.hasSuffix("games") { return "Игры" }
        switch s {
        case "productivity", "business": return "Работа"
        case "developer-tools": return "Разработка"
        case "graphics-design", "photography": return "Графика и фото"
        case "music", "video", "entertainment": return "Медиа"
        case "social-networking": return "Общение"
        case "utilities": return "Утилиты"
        case "education", "reference", "news", "books": return "Образование"
        case "finance": return "Финансы"
        case "lifestyle", "healthcare-fitness", "medical", "food-drink", "travel", "weather", "sports", "navigation":
            return "Образ жизни"
        default: return "Прочее"
        }
    }

    static func scan() -> [AppItem] {
        let fm = FileManager.default
        let roots = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        let myID = Bundle.main.bundleIdentifier
        var result: [String: AppItem] = [:]

        func add(_ url: URL) {
            let info = Bundle(url: url)?.infoDictionary
            let bid = info?["CFBundleIdentifier"] as? String
            if bid != nil && bid == myID { return }
            let id = bid ?? url.path
            if result[id] != nil { return }
            var name = fm.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            if url.lastPathComponent == "AddPrinter.app" { name = "Центр печати" }   // в системе он называется AddPrinter
            var cat: String
            if let t = info?["LSApplicationCategoryType"] as? String { cat = mapCategory(t) }
            else { cat = "Прочее" }
            if cat == "Прочее" && url.path.contains("/Utilities/") { cat = "Утилиты" }
            // у системных программ несколько названий: файл называется по-английски, а показывается русское
            var aliases = Set<String>()
            func addAlias(_ s: String?) {
                guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return }
                if t.hasSuffix(".app") { t = String(t.dropLast(4)) }
                if t != name { aliases.insert(t) }
            }
            addAlias((try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName)
            addAlias(url.deletingPathExtension().lastPathComponent)
            addAlias(info?["CFBundleDisplayName"] as? String)
            addAlias(info?["CFBundleName"] as? String)
            if let res = Bundle(url: url)?.resourceURL {
                for lp in ["ru.lproj", "Russian.lproj", "en.lproj", "English.lproj"] {
                    let f = res.appendingPathComponent(lp).appendingPathComponent("InfoPlist.strings").path
                    if let d = NSDictionary(contentsOfFile: f) as? [String: Any] {
                        addAlias(d["CFBundleDisplayName"] as? String)
                        addAlias(d["CFBundleName"] as? String)
                    }
                }
            }
            if url.lastPathComponent == "Passwords.app" { aliases.formUnion(["Пароли", "Пароль", "Password", "Связка ключей"]) }
            // «Связка ключей» — это и есть менеджер паролей старого образца, ищут её по слову «пароли»
            if url.lastPathComponent == "Keychain Access.app" { aliases.formUnion(["Пароли", "Пароль", "Password", "Passwords", "Keychain"]) }
            if url.lastPathComponent == "AddPrinter.app" { aliases.formUnion(["AddPrinter", "Print Center", "Принтеры", "Printers"]) }
            result[id] = AppItem(id: id, name: name, path: url.path, autoCategory: cat, aliases: Array(aliases))
        }

        func walk(_ dir: URL, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles]) else { return }
            for u in items {
                if u.pathExtension == "app" { add(u) }
                else if depth < 2, (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    walk(u, depth: depth + 1)
                }
            }
        }

        for r in roots { walk(URL(fileURLWithPath: r), depth: 0) }
        // служебные программы лежат в CoreServices (Launchpad их показывает): целиком папка Applications и
        // выбранные программы из самой CoreServices — остальное там фоновые агенты и установщики
        let coreWanted: Set<String> = ["Finder.app", "AddPrinter.app", "Apple Diagnostics.app", "Batteries.app",
                                       "Certificate Assistant.app", "Erase Assistant.app", "Screen Time.app"]
        for r in ["/System/Library/CoreServices/Applications", "/System/Library/CoreServices"] {
            guard let items = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: r), includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for u in items where u.pathExtension == "app" {
                if r.hasSuffix("CoreServices") {
                    if coreWanted.contains(u.lastPathComponent) { add(u) }
                    continue
                }
                let i = Bundle(url: u)?.infoDictionary
                if let v = i?["LSUIElement"], "\(v)" == "1" || "\(v)" == "true" { continue }
                if let v = i?["LSBackgroundOnly"], "\(v)" == "1" || "\(v)" == "true" { continue }
                add(u)
            }
        }
        return result.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Удаление приложений

struct Leftover: Identifiable {
    let id = UUID()
    let url: URL
    let kind: String
    var size: Int64 = 0
    var selected: Bool = true
    var needsAdmin: Bool = false
}

final class UninstallModel: ObservableObject {
    enum Stage { case scanning, review, confirm, working, done }
    let app: AppItem
    @Published var stage: Stage = .scanning
    @Published var items: [Leftover] = []
    @Published var wasRunning = false
    @Published var trashedCount = 0
    @Published var adminRemoved = 0
    @Published var workText = T("Перемещаю в Корзину…")
    @Published var failed: [String] = []
    init(app: AppItem) { self.app = app }
    var selectedItems: [Leftover] { items.filter { $0.selected } }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
}

enum Uninstaller {
    static func bundleID(of app: AppItem) -> String? { Bundle(path: app.path)?.bundleIdentifier }

    static func isRunning(_ app: AppItem) -> Bool {
        guard let bid = bundleID(of: app) else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
    }

    /// Имена, которые никогда не считаем «остатками» по совпадению названия — это данные самой системы
    private static let protectedNames: Set<String> = [
        "mail", "safari", "messages", "calendars", "calendar", "addressbook", "contacts", "photos", "notes",
        "icloud", "clouddocs", "knowledge", "music", "tv", "podcasts", "books", "keychains", "preferences",
        "caches", "logs", "containers", "fonts", "colorsync", "dock", "finder", "mobile documents"
    ]

    static func find(for app: AppItem, installedIDs: Set<String>) -> [Leftover] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let info = Bundle(path: app.path)?.infoDictionary
        let bid = info?["CFBundleIdentifier"] as? String
        let exe = info?["CFBundleExecutable"] as? String
        let fileName = ((app.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let appIsApple = bid?.hasPrefix("com.apple.") ?? false

        let names: Set<String> = Set([app.name, fileName, exe ?? ""]
            .filter { $0.count >= 3 }
            .map { $0.lowercased() }
            .filter { !protectedNames.contains($0) })

        func stem(_ n: String) -> String {
            for suf in [".plist", ".savedState", ".binarycookies", ".binarycookies-journal"] where n.hasSuffix(suf) {
                return String(n.dropLast(suf.count))
            }
            return n
        }
        func idMatch(_ n: String) -> Bool {
            guard let bid = bid else { return false }
            if n.hasPrefix("com.apple.") && !appIsApple { return false }
            let st = stem(n)
            guard st == bid || st.hasPrefix(bid + ".") else { return false }
            // запись принадлежит другому установленному приложению (например, Chrome и Chrome.canary)
            for other in installedIDs where other != app.id && other.count > bid.count && other.hasPrefix(bid + ".") {
                if st == other || st.hasPrefix(other + ".") { return false }
            }
            return true
        }
        func nameMatch(_ n: String) -> Bool { names.contains(n.lowercased()) }
        func reportMatch(_ n: String) -> Bool {
            let l = n.lowercased()
            return names.contains { l.hasPrefix($0 + "_") || l.hasPrefix($0 + "-") }
        }

        struct Spec { let dir: String; let kind: String; let match: (String) -> Bool }
        let U = home + "/Library"
        let S = "/Library"
        let anyMatch: (String) -> Bool = { idMatch($0) || nameMatch($0) }
        let groupMatch: (String) -> Bool = { n in
            guard let bid = bid else { return false }
            return n.contains(bid) && !n.hasPrefix("com.apple.") || (appIsApple && n.contains(bid))
        }
        let specs: [Spec] = [
            Spec(dir: U + "/Application Support", kind: "Данные приложения", match: anyMatch),
            Spec(dir: U + "/Caches", kind: "Кэш", match: anyMatch),
            Spec(dir: U + "/Preferences", kind: "Настройки", match: idMatch),
            Spec(dir: U + "/Preferences/ByHost", kind: "Настройки", match: idMatch),
            Spec(dir: U + "/Containers", kind: "Контейнер", match: idMatch),
            Spec(dir: U + "/Group Containers", kind: "Общие данные", match: groupMatch),
            Spec(dir: U + "/Saved Application State", kind: "Состояние окон", match: idMatch),
            Spec(dir: U + "/Logs", kind: "Логи", match: anyMatch),
            Spec(dir: U + "/Logs/DiagnosticReports", kind: "Отчёты о сбоях", match: reportMatch),
            Spec(dir: U + "/Application Support/CrashReporter", kind: "Отчёты о сбоях", match: reportMatch),
            Spec(dir: U + "/WebKit", kind: "Данные WebKit", match: idMatch),
            Spec(dir: U + "/HTTPStorages", kind: "Сетевое хранилище", match: idMatch),
            Spec(dir: U + "/Cookies", kind: "Cookies", match: idMatch),
            Spec(dir: U + "/Application Scripts", kind: "Скрипты", match: idMatch),
            Spec(dir: U + "/LaunchAgents", kind: "Автозапуск", match: idMatch),
            Spec(dir: S + "/Application Support", kind: "Данные (система)", match: anyMatch),
            Spec(dir: S + "/Caches", kind: "Кэш (система)", match: anyMatch),
            Spec(dir: S + "/Preferences", kind: "Настройки (система)", match: idMatch),
            Spec(dir: S + "/LaunchAgents", kind: "Автозапуск (система)", match: idMatch),
            Spec(dir: S + "/LaunchDaemons", kind: "Службы (система)", match: idMatch),
            Spec(dir: S + "/PrivilegedHelperTools", kind: "Помощник (система)", match: idMatch),
        ]

        var found: [String: Leftover] = [:]
        found[app.path] = Leftover(url: URL(fileURLWithPath: app.path), kind: "Приложение",
                                   needsAdmin: !fm.isDeletableFile(atPath: app.path))
        for spec in specs {
            guard let entries = try? fm.contentsOfDirectory(atPath: spec.dir) else { continue }
            for n in entries where spec.match(n) {
                let p = spec.dir + "/" + n
                if found[p] != nil { continue }
                found[p] = Leftover(url: URL(fileURLWithPath: p), kind: spec.kind,
                                    needsAdmin: !fm.isDeletableFile(atPath: p))
            }
        }
        return found.values.sorted { a, b in
            if (a.kind == "Приложение") != (b.kind == "Приложение") { return a.kind == "Приложение" }
            return a.url.path < b.url.path
        }
    }

    /// Удаляет пути навсегда с правами администратора.
    /// Используется стандартное окно авторизации macOS (то же, что у установщиков): имя пользователя подставляется само.
    static func removeAsAdmin(_ paths: [String]) -> Bool {
        let home = NSHomeDirectory()
        let safe = paths.filter { p in
            let comps = (p as NSString).pathComponents
            return p.hasPrefix("/") && comps.count >= 3 && !comps.contains("..")
                && !p.hasPrefix("/System/") && p != home
        }
        guard !safe.isEmpty else { return false }

        // не удаляем насовсем, а переносим в Корзину пользователя (с правами администратора) и возвращаем файлы пользователю,
        // чтобы Корзина потом очищалась без пароля
        let script = """
        uid="$1"; trash="$2"; shift 2
        for p in "$@"; do
          n=$(/usr/bin/basename "$p"); d="$trash/$n"
          if [ -e "$d" ] || [ -L "$d" ]; then d="$trash/$n $(/bin/date +%H.%M.%S)"; fi
          /bin/mv -f "$p" "$d" && /usr/sbin/chown -R "$uid" "$d"
        done
        """
        return Admin.run(tool: "/bin/sh", args: ["-c", script, "sh", String(getuid()), home + "/.Trash"] + safe).ok
    }

    static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: keys)
            return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        guard let en = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                     errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in en {
            if let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            }
        }
        return total
    }
}

struct UninstallOverlay: View {
    @ObservedObject var model: UninstallModel
    let store: Store

    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
    private func shortDir(_ u: URL) -> String {
        u.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 0) {
                header
                Divider()
                content
            }
            .frame(width: 540, height: 520)
            .mDialog()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: store.icon(for: model.app)).resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(Tf("Удаление «%@»", "\(model.app.name)")).font(.headline)
                Text(T("Приложение и связанные с ним файлы")).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(14)
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .scanning:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(T("Ищу связанные файлы…")).foregroundColor(.secondary)
                Spacer()
                HStack { Spacer(); Button(T("Отмена")) { store.uninstall = nil } }.padding(12)
            }
        case .review:
            review
        case .confirm:
            confirm
        case .working:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(model.workText).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
                Spacer()
            }
        case .done:
            done
        }
    }

    private var review: some View {
        VStack(spacing: 0) {
            if model.wasRunning {
                Label(T("Приложение запущено — оно будет закрыто перед удалением"), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundColor(.orange).padding(.top, 8)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach($model.items) { $item in row($item) }
                }
                .padding(.horizontal, 14)
            }
            Divider()
            HStack {
                Text(Tf("Выбрано: %@ из %@ · %@", "\(model.selectedItems.count)", "\(model.items.count)", "\(fmt(model.selectedSize))"))
                    .font(.callout)
                Spacer()
                Button(T("Отмена")) { store.uninstall = nil }
                Button(T("Удалить…")) { model.stage = .confirm }
                    .disabled(model.selectedItems.isEmpty)
            }
            .padding(12)
        }
    }

    private func row(_ item: Binding<Leftover>) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: item.selected).labelsHidden().toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.wrappedValue.url.lastPathComponent).lineLimit(1)
                Text(shortDir(item.wrappedValue.url))
                    .font(.caption).foregroundColor(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if item.wrappedValue.needsAdmin {
                Image(systemName: "lock").foregroundColor(.secondary).help(T("Могут понадобиться права администратора"))
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(T(item.wrappedValue.kind)).font(.caption).foregroundColor(.secondary)
                Text(fmt(item.wrappedValue.size)).font(.caption)
            }
        }
        .padding(.vertical, 5).padding(.horizontal, 6)
        .hoverHighlight(6)
        .contentShape(Rectangle())
        .onTapGesture { item.wrappedValue.selected.toggle() }
    }

    private var confirm: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 36)).foregroundColor(.orange)
            Text(T("Вы уверены?")).font(.title3.bold())
            Text(Tf("В Корзину будет перемещено объектов: %@ (%@).\n", "\(model.selectedItems.count)", "\(fmt(model.selectedSize))")
                 + (model.wasRunning ? T("Приложение сейчас запущено и будет закрыто.\n") : "")
                 + T("Вернуть файлы можно из Корзины, пока вы её не очистили.\n")
                 + T("Что не удастся переместить в Корзину (нужны права администратора), будет удалено сразу и безвозвратно — система запросит пароль."))
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal, 24)
            Spacer()
            HStack {
                Button(T("Нет, вернуться")) { model.stage = .review }
                Button(T("Да, удалить")) { store.performUninstall(model) }
                    .foregroundColor(.red)
            }
            .padding(.bottom, 16)
        }
    }

    private var done: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: model.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 36))
                .foregroundColor(model.failed.isEmpty ? .green : .orange)
            Text(Tf("Перемещено в Корзину: %@", "\(model.trashedCount)")).font(.title3.bold())
            if model.adminRemoved > 0 {
                Text(Tf("Из них с паролем администратора: %@", "\(model.adminRemoved)"))
                    .font(.callout).foregroundColor(.secondary)
            }
            if !model.failed.isEmpty {
                Text(Tf("Не удалось удалить (%@). Пароль не введён, файл защищён системой или нужен «Полный доступ к диску» для «StartForMac»:", "\(model.failed.count)"))
                    .font(.caption).foregroundColor(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 24)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.failed, id: \.self) { p in
                            Text(p.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .frame(maxHeight: 90)
            }
            Spacer()
            HStack {
                if !model.failed.isEmpty {
                    Button(T("Повторить с паролем")) { store.removeWithAdmin(model, paths: model.failed) }
                }
                Button(T("Закрыть")) { store.uninstall = nil }
            }
            .padding(.bottom, 16)
        }
    }
}

// MARK: - Разрешения

enum Permissions {
    /// Полный доступ к диску: без него системная база TCC не открывается на чтение
    static func hasFullDiskAccess() -> Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return false
    }

    /// Универсальный доступ (Accessibility): нужен для «Свернуть всё»
    static func hasAccessibility() -> Bool { AXIsProcessTrusted() }

    /// «Мониторинг ввода»: функции macOS отвечают «да» и при одном «Универсальном доступе», поэтому читаем базу разрешений.
    /// Она открыта только при полном доступе к диску; иначе статус неизвестен (nil).
    static func inputMonitoringState() -> Bool? {
        let db = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        guard FileManager.default.isReadableFile(atPath: db), let id = Bundle.main.bundleIdentifier else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        p.arguments = ["-readonly", db, "SELECT auth_value FROM access WHERE service='kTCCServiceListenEvent' AND client='\(id)';"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return out.split(separator: "\n").contains("2")
    }

    static func requestInputMonitoring() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilityPane() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openScreenRecordingPane() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openInputMonitoringPane() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openFullDiskAccessPane() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func revealApp() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Bundle.main.bundlePath)])
    }

    /// Запрошенный доступ вступает в силу только после перезапуска приложения
    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

private extension View {
    /// Пункт окна разрешений — отдельная карточка
    func pCard() -> some View { self.padding(10).frame(maxWidth: .infinity, alignment: .leading).mZone() }
}

struct PermissionsOverlay: View {
    @ObservedObject var store: Store

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 0) {
                ToolHeaderCard(symbol: "lock.shield", title: T("Разрешения"), subtitle: T("Что нужно «StartForMac» для работы"))
                    .padding([.top, .horizontal], 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        fullDisk.pCard()
                        accessibilityRow.pCard()
                        permissionRow(T("Запись экрана и системного звука"), store.screenRecording,
                                      T("Нужна только для снимков окон (миниатюры в ⌥Tab и при наведении на значок в Dock) и точной копии обоев для новых чистых столов. Звук не записывается, снимки нигде не сохраняются и никуда не передаются. Без разрешения вместо миниатюр показываются значки приложений."),
                                      red: true,
                                      request: { _ = CGRequestScreenCaptureAccess() },
                                      open: { Permissions.openScreenRecordingPane() }).pCard()
                        permissionRow(T("Мониторинг ввода"), store.inputMonitoring,
                                      T("Обычно не нужен: клавиши «Пуск» принимает с доступом «Управление устройством и доступ к данным». Выдайте и этот, только если автоматический переключатель раскладки, клавиша Globe (fn) или поиск в ⌥Tab не работают. Нажатия нигде не сохраняются и никуда не передаются."),
                                      red: false,
                                      request: { Permissions.requestInputMonitoring() },
                                      open: { Permissions.openInputMonitoringPane() }).pCard()
                        permissionRow(T("Расширение Finder"), store.finderExtension,
                                      T("Нужно для пункта «Создать» в контекстном меню Finder (настройка «Создать» в меню Finder) и для кнопки «Сортировка» на панели Finder. Расширение включается в «Системные настройки → Расширения → Расширения Finder»: поставьте галочку у «StartForMac». Оно работает в песочнице и только сообщает приложению, в какой папке вы щёлкнули; файл создаёт «Пуск». Если статус недоступен, включите настройку и нажмите «Проверить снова»."),
                                      red: false,
                                      request: { FinderNew.shared.requestEnable() },
                                      open: { FinderNew.openManagement() }).pCard()
                        linkInfo("square.stack.3d.up", T("Управление приложениями"),
                                 T("Статус программа прочитать не может. Нужно, чтобы удалять и менять другие программы: полное удаление приложения вместе с ним самим, переименование и перенос. Если macOS спросит или удаление не получается — включите «StartForMac» в списке."),
                                 "Privacy_AppBundles").pCard()
                        linkInfo("power", T("Автоматизация (выключение)"),
                                 T("Статус программа прочитать не может. Нужна только для кнопки «Выключить / Перезагрузить» в меню: «Пуск» просит программу loginwindow показать системное окно выключения. Если macOS спросит разрешение, дайте его; без него кнопка ничего не делает. Если отказали, включите «StartForMac» в разделе «Автоматизация»."),
                                 "Privacy_Automation").pCard()
                        linkInfo("location", T("Геолокация (сканер Wi-Fi)"),
                                 T("Статус программа прочитать не может. Нужна только для сканера Wi-Fi в «Сетевых инструментах»: без неё macOS прячет названия и каналы сетей. Место не определяется и не сохраняется."),
                                 "Privacy_LocationServices").pCard()
                        linkInfo("network", T("Локальная сеть"),
                                 T("Статус программа прочитать не может. Нужна для «Сетевых инструментов»: ping, проверка портов и поиск устройств в вашей сети."),
                                 "Privacy_LocalNetwork").pCard()
                        info("bell", T("Уведомления (таймер и напоминания)"),
                             T("Статус программа прочитать не может. Нужны только для сигналов таймера и напоминаний; звук прозвучит и без них.")).pCard()
                        linkInfo("folder", T("Файлы и папки"),
                                 T("Статус программа прочитать не может. macOS спрашивает доступ к «Рабочему столу», «Документам» и «Загрузкам», когда «Пуск» собирает файлы стола, очищает его или считает мусор. Полный доступ к диску эти вопросы снимает."),
                                 "Privacy_FilesAndFolders").pCard()
                        info("key", T("Права администратора"),
                             T("Заранее не нужны. Окно с паролем появится само, когда понадобится удалить файлы в /Library.")).pCard()
                    }
                    .padding(12)
                }
                HStack {
                    Spacer()
                    Button(T("Закрыть")) { store.showPermissions = false }.buttonStyle(MButtonStyle(prominent: true))
                }
                .padding([.bottom, .horizontal], 12)
            }
            .frame(width: 560, height: 560)
            // окно разрешений — карточка с тонким контуром, бликом и мягкой тенью, как в «Монтаже»
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MTheme.panel))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LinearGradient(colors: [MTheme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75).padding(0.75))
            .shadow(color: MTheme.shadow, radius: 18, y: 4)
        }
        .onAppear { store.refreshPermissions() }
    }

    private var fullDisk: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: store.fullDiskAccess ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundColor(store.fullDiskAccess ? .green : .orange)
                Text(T("Полный доступ к диску")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(store.fullDiskAccess ? T("Выдан") : T("Не выдан"))
                    .font(.caption).foregroundColor(.secondary)
            }
            Text(T("Нужен, чтобы полностью чистить данные приложений: контейнеры, почту, данные Safari и другие защищённые папки. Снимает и вопросы macOS про доступ к данным других приложений."))
                .font(.caption).foregroundColor(.secondary)
            if !store.fullDiskAccess {
                Text(T("1. Нажмите «Открыть настройки».\n2. Нажмите «+» и выберите «StartForMac» (кнопка «Показать в Finder» покажет файл, его можно перетащить в список).\n3. Включите переключатель и нажмите «Перезапустить»."))
                    .font(.caption)
                HStack {
                    Button(T("Открыть настройки")) { Permissions.openFullDiskAccessPane() }
                    Button(T("Показать в Finder")) { Permissions.revealApp() }
                    Button(T("Проверить снова")) { store.refreshPermissions() }
                    Button(T("Перезапустить")) { Permissions.relaunch() }
                }
            } else {
                Button(T("Открыть настройки")) { Permissions.openFullDiskAccessPane() }
            }
        }
    }

    private var accessibilityRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: store.accessibility ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundColor(store.accessibility ? .green : .orange)
                Text(T("Управление устройством и доступ к данным")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(store.accessibility ? T("Выдан") : T("Не выдан"))
                    .font(.caption).foregroundColor(.secondary)
            }
            Text(T("Нужен для «Свернуть всё»: кнопка в строке меню, горячая клавиша и сворачивание кликом по иконке в Dock."))
                .font(.caption).foregroundColor(.secondary)
            HStack {
                if !store.accessibility { Button(T("Запросить")) { Permissions.requestAccessibility() } }
                Button(T("Открыть настройки")) { Permissions.openAccessibilityPane() }
                if !store.accessibility { Button(T("Проверить снова")) { store.refreshPermissions() } }
            }
        }
    }

    private func permissionRow(_ title: String, _ granted: Bool?, _ text: String, red: Bool,
                               request: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: granted == nil ? "questionmark.circle.fill" : (granted! ? "checkmark.circle.fill" : "xmark.circle.fill"))
                    .foregroundColor(granted == nil ? .secondary : (granted! ? .green : .orange))
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(granted == nil ? T("Статус недоступен") : (granted! ? T("Выдан") : T("Не выдан"))).font(.caption).foregroundColor(.secondary)
            }
            Text(text).font(.caption).foregroundColor(.secondary)
            HStack {
                if granted != true { Button(T("Запросить")) { request() } }
                Button(T("Открыть настройки")) { open() }
                if granted != true { Button(T("Проверить снова")) { store.refreshPermissions() } }
            }
        }
    }

    private func linkInfo(_ symbol: String, _ title: String, _ text: String, _ pane: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            info(symbol, title, text)
            Button(T("Открыть настройки")) {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(u) }
            }
        }
    }

    private func info(_ symbol: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundColor(.secondary)
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            Text(text).font(.caption).foregroundColor(.secondary)
        }
    }
}

// MARK: - Очистка мусора (как «Системный мусор» в CleanMyMac)

struct JunkItem: Identifiable {
    let id = UUID()
    let url: URL
    var size: Int64
    var needsAdmin: Bool
    var selected = false
}

struct JunkCategory: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let note: String
    var items: [JunkItem]
    var expanded = false
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedCount: Int { items.filter { $0.selected }.count }
    var selectedSize: Int64 { items.filter { $0.selected }.reduce(0) { $0 + $1.size } }
    var allSelected: Bool { !items.isEmpty && selectedCount == items.count }
    mutating func setAll(_ on: Bool) { for i in items.indices { items[i].selected = on } }
}

final class CleanModel: ObservableObject {
    enum Stage { case scanning, review, confirm, working, done }
    @Published var stage: Stage = .scanning
    @Published var categories: [JunkCategory] = []
    @Published var scanText = T("Начинаю проверку…")
    @Published var workText = T("Удаляю…")
    @Published var freed: Int64 = 0
    @Published var removedCount = 0
    @Published var failed: [String] = []
    @Published var failedReason: [String: String] = [:]
    var selectedItems: [JunkItem] { categories.flatMap { $0.items.filter { $0.selected } } }
    var selectedSize: Int64 { categories.reduce(0) { $0 + $1.selectedSize } }
    var totalSize: Int64 { categories.reduce(0) { $0 + $1.size } }
}

enum Junk {
    private static let skipNames: Set<String> = [".DS_Store", ".localized", ".com.apple.timemachine.donotpresent"]

    static func children(_ dir: String, skip: (String) -> Bool = { _ in false }) -> [URL] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        return names.filter { !skipNames.contains($0) && !skip($0) }.map { URL(fileURLWithPath: dir + "/" + $0) }
    }

    /// Размеры считаем параллельно — кэши бывают огромными
    static func sizes(_ urls: [URL]) -> [Int64] {
        var out = [Int64](repeating: 0, count: urls.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let s = Uninstaller.size(of: urls[i])
            lock.lock(); out[i] = s; lock.unlock()
        }
        return out
    }

    static func isInstalled(_ bid: String, ids: Set<String>) -> Bool {
        if ids.contains(bid) { return true }
        if ids.contains(where: { bid.hasPrefix($0 + ".") || $0.hasPrefix(bid + ".") }) { return true }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) != nil
    }

    static func scan(installedIDs: Set<String>, progress: @escaping (String) -> Void) -> [JunkCategory] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let lib = home + "/Library"
        var result: [JunkCategory] = []

        func make(_ id: String, _ title: String, _ symbol: String, _ note: String,
                  _ urls: [URL], selected: Bool, allowZero: Bool = false) {
            guard !urls.isEmpty else { return }
            progress(title)
            let sz = sizes(urls)
            var items: [JunkItem] = []
            for (i, u) in urls.enumerated() where allowZero || sz[i] > 0 {
                items.append(JunkItem(url: u, size: sz[i], needsAdmin: !fm.isDeletableFile(atPath: u.path)))
            }
            guard !items.isEmpty else { return }
            items.sort { $0.size > $1.size }
            for i in items.indices { items[i].selected = selected }
            result.append(JunkCategory(id: id, title: title, symbol: symbol, note: note, items: items))
        }

        // 1. Пользовательские кэши (данные Apple не трогаем)
        make("caches", T("Кэш приложений"), "internaldrive",
             T("Временные данные программ из ~/Library/Caches. Программы создадут их заново."),
             children(lib + "/Caches", skip: { $0.hasPrefix("com.apple.") }), selected: true)

        // 2. Логи и отчёты о сбоях
        var logs: [URL] = []
        for u in children(lib + "/Logs") {
            if u.lastPathComponent == "DiagnosticReports" { logs += children(u.path) } else { logs.append(u) }
        }
        make("logs", T("Логи и отчёты о сбоях"), "doc.text",
             T("Журналы работы программ и отчёты о сбоях из ~/Library/Logs."), logs, selected: true)

        // 3. Системные кэши и логи (нужен пароль)
        make("syscaches", T("Системные кэши и логи"), "gearshape.2",
             T("Файлы из /Library/Caches и /Library/Logs. Для удаления понадобится пароль администратора."),
             children("/Library/Caches", skip: { $0.hasPrefix("com.apple.") }) + children("/Library/Logs"),
             selected: true)

        // 4. Корзина
        make("trash", T("Корзина"), "trash",
             T("Всё, что лежит в Корзине. Удаляется безвозвратно. Для чтения нужен «Полный доступ к диску»."),
             children(home + "/.Trash"), selected: true)

        // 5. Xcode
        let dev = lib + "/Developer"
        make("xcode", T("Xcode: временные сборки"), "hammer",
             T("DerivedData и кэши симуляторов. Xcode пересоберёт их при следующей сборке."),
             children(dev + "/Xcode/DerivedData") + children(dev + "/CoreSimulator/Caches"), selected: true)
        make("xcodeDevice", T("Xcode: данные устройств"), "iphone",
             T("Файлы поддержки iOS/watchOS/tvOS (DeviceSupport). Xcode скачает их заново при подключении устройства."),
             children(dev + "/Xcode/iOS DeviceSupport") + children(dev + "/Xcode/watchOS DeviceSupport")
                + children(dev + "/Xcode/tvOS DeviceSupport"), selected: false)

        // 6. Установщики в «Загрузках»
        let installers = children(home + "/Downloads").filter {
            ["dmg", "pkg", "iso"].contains($0.pathExtension.lowercased())
        }
        make("installers", T("Установщики в «Загрузках»"), "shippingbox",
             T("Файлы .dmg, .pkg и .iso. Проверьте список: вдруг что-то ещё нужно."), installers, selected: false)

        // Кэши видео монтажа (все пересоберутся сами, проект не затрагивается; по умолчанию не отмечены)
        let montageFiles = children(MontageModel.cacheDir.path)
        make("montage", T("Кэш видео монтажа"), "film",
             T("Собранные куски просмотра инструмента «Видео монтаж». Они соберутся заново, проект не затрагивается."),
             montageFiles, selected: false)
        let thumbsDir = ToolsManager.supportDir.appendingPathComponent("Montage/thumbs", isDirectory: true)
        make("montageThumbs", T("Видео монтаж: миниатюры и звуковые волны"), "photo.on.rectangle",
             T("Миниатюры кадров и волны звука на таймлайне. Нарисуются заново при открытии проекта."),
             children(thumbsDir.path), selected: false)
        make("montageProxy", T("Видео монтаж: прокси-копии"), "film.stack",
             T("Облегчённые копии тяжёлых роликов для плавного просмотра. Делаются заново в фоне; вывод всегда берёт исходники."),
             children(MProxy.dir.path), selected: false)

        // Разбор файлов в каталоге «Монтажа»: у каждого проекта своя папка; файлы прямо в корне — остатки старой версии без проекта
        let reviewRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("StartForMac/VideoReviewMontage", isDirectory: true).path
        let reviewAll = children(reviewRoot)
        let reviewLoose = reviewAll.filter { !((try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false) }
        let reviewDirs = reviewAll.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false }
        make("montageReviewOld", T("Видео монтаж: разбор файлов без проекта"), "text.badge.xmark",
             T("Расшифровки и описания роликов, оставшиеся от старой версии и не привязанные ни к одному проекту. Показать их уже нельзя."),
             reviewLoose, selected: true)
        make("montageReview", T("Видео монтаж: разбор файлов по проектам"), "text.badge.checkmark",
             T("Расшифровки, разделы и визуальный анализ из «Каталога материала» — по папке на проект. Проекты не затрагиваются, разбор можно сделать заново."),
             reviewDirs, selected: false)

        // 7. Остатки удалённых приложений
        progress(T("Остатки удалённых приложений"))
        var orphans: [URL] = []
        // Подробный список установленных программ: идентификаторы (в том числе вложенных помощников и расширений),
        // названия, имена исполняемых файлов и «издатели» (первые две части идентификатора).
        // Файл настроек считается остатком, только если не подходит ни под что из этого.
        let idx = buildAppIndex(installedIDs: installedIDs)
        func belongs(_ bid: String) -> Bool { idx.contains(bid) }
        // Файлами других владельцев (root и т. д.) обычно управляет служба программы, которая сейчас установлена и работает:
        // они не остатки, а чужие системные данные
        func mine(_ u: URL) -> Bool {
            guard let uid = (try? fm.attributesOfItem(atPath: u.path))?[.ownerAccountID] as? NSNumber else { return false }
            return uid.uint32Value == getuid() && fm.isDeletableFile(atPath: u.path)
        }
        for u in children(lib + "/Preferences") where u.pathExtension == "plist" && !u.lastPathComponent.hasPrefix(".") {
            let bid = u.deletingPathExtension().lastPathComponent
            if isOrphanID(bid, ids: installedIDs), !belongs(bid), mine(u) { orphans.append(u) }
        }
        for u in children(lib + "/Saved Application State") where u.pathExtension == "savedState" {
            let bid = u.deletingPathExtension().lastPathComponent
            if isOrphanID(bid, ids: installedIDs), !belongs(bid), mine(u) { orphans.append(u) }
        }
        make("orphans", T("Остатки удалённых приложений"), "puzzlepiece",
             T("Настройки и состояние окон программ, которых уже нет на Маке. Проверьте список перед удалением."),
             orphans, selected: false)

        // 8. Старое и забытое (по умолчанию ничего не отмечено)
        progress(T("Старое и забытое"))
        let downloads = home + "/Downloads"
        let archiveExt: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "tbz"]
        var unpacked: [URL] = []
        for u in children(downloads) where archiveExt.contains(u.pathExtension.lowercased()) {
            var stem = u.deletingPathExtension().lastPathComponent
            if stem.lowercased().hasSuffix(".tar") { stem = String(stem.dropLast(4)) }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: downloads + "/" + stem, isDirectory: &isDir), isDir.boolValue { unpacked.append(u) }
        }
        make("unpacked", T("Архивы, которые уже распакованы"), "doc.zipper",
             T("Архивы в «Загрузках», рядом с которыми лежит папка с тем же названием. Проверьте, что распакованное на месте."),
             unpacked, selected: false)
        let shotPrefixes = ["Снимок экрана", "Запись экрана", "Screenshot", "Screen Shot", "Screen Recording"]
        let shotExt: Set<String> = ["png", "jpg", "jpeg", "heic", "mov", "mp4"]
        let shotLimit = Date().addingTimeInterval(-90 * 86400)
        var shots: [URL] = []
        for dir in [home + "/Desktop", downloads] {
            for u in children(dir) where shotExt.contains(u.pathExtension.lowercased())
                && shotPrefixes.contains(where: { u.lastPathComponent.hasPrefix($0) }) {
                let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                if d < shotLimit { shots.append(u) }
            }
        }
        make("shots", T("Старые снимки и записи экрана"), "camera.viewfinder",
             T("Снимки и записи экрана на Рабочем столе и в «Загрузках», которым больше трёх месяцев."),
             shots, selected: false)

        // 9. Мусор по форме: пустое, битое, служебное (по умолчанию ничего не отмечено)
        progress(T("Пустые папки и лишние файлы"))
        let roots = ["Downloads", "Desktop", "Documents", "Movies", "Music", "Pictures"].map { URL(fileURLWithPath: home + "/" + $0) }
            .filter { fm.fileExists(atPath: $0.path) }
        var empty: [URL] = []
        var service: [URL] = [], zero: [URL] = [], broken: [URL] = []
        let flatKeys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        for root in roots {
            _ = collectEmpty(root, fm, &empty)
            guard let en = fm.enumerator(at: root, includingPropertiesForKeys: flatKeys, options: [.skipsPackageDescendants]) else { continue }
            for case let u as URL in en {
                let n = u.lastPathComponent
                let v = try? u.resourceValues(forKeys: Set(flatKeys))
                if v?.isSymbolicLink == true { if !fm.fileExists(atPath: u.path) { broken.append(u) }; continue }
                if v?.isDirectory == true {
                    if n.hasPrefix(".") || n == "node_modules" { en.skipDescendants() }
                    continue
                }
                guard v?.isRegularFile == true else { continue }
                if serviceNames.contains(n) || n.hasPrefix("._") { service.append(u) }
                else if v?.fileSize == 0, !n.hasPrefix("."), n != "__init__.py" { zero.append(u) }
            }
        }
        make("emptydirs", T("Пустые папки"), "folder",
             T("Папки без файлов (и папки, где внутри только такие же пустые). Из «Загрузок», Рабочего стола, «Документов», «Фильмов», «Музыки» и «Изображений»."),
             empty, selected: false, allowZero: true)
        make("zerofiles", T("Пустые файлы (0 байт)"), "doc",
             T("Файлы нулевого размера. Бывают оставшимися от сбоев, но иногда нужны программе: смотрите список."),
             zero, selected: false, allowZero: true)
        make("brokenlinks", T("Битые ссылки"), "link.badge.plus",
             T("Ссылки на файлы и папки, которых уже нет."), broken, selected: false, allowZero: true)
        make("servicefiles", T("Служебные файлы Mac и Windows"), "eye.slash",
             T("Файлы .DS_Store, ._*, Thumbs.db и desktop.ini. Системы создадут их заново, если понадобится."),
             service, selected: false, allowZero: true)

        return result
    }

    private static let serviceNames: Set<String> = [".DS_Store", "Thumbs.db", "desktop.ini", "ehthumbs.db"]

    private static func ignorable(_ n: String) -> Bool { n == ".DS_Store" || n == ".localized" || n.hasPrefix("._") }

    /// Находит самые верхние папки, внутри которых нет ни одного файла (только такие же пустые папки и служебные файлы).
    /// Возвращает true, если пуста сама папка dir. Скрытые папки и пакеты (.app и подобные) считаются непустыми.
    static func collectEmpty(_ dir: URL, _ fm: FileManager, _ out: inout [URL]) -> Bool {
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return false }
        var blocked = false
        var kids: [URL] = []
        for n in names {
            if ignorable(n) { continue }
            let u = dir.appendingPathComponent(n)
            guard let a = try? fm.attributesOfItem(atPath: u.path), (a[.type] as? FileAttributeType) == .typeDirectory,
                  !n.hasPrefix("."), !NSWorkspace.shared.isFilePackage(atPath: u.path) else { blocked = true; continue }
            if collectEmpty(u, fm, &out) { kids.append(u) } else { blocked = true }
        }
        if !blocked { return true }
        out += kids
        return false
    }

    /// Почему объект не удалился: говорим конкретную причину, а не «возможно, нужен полный доступ»
    static func failReason(_ u: URL, changedEmpty: Bool) -> String {
        let fm = FileManager.default
        if changedEmpty, !wholly(u, fm) { return T("в папке появились файлы, её не тронули") }
        var st = stat()
        if lstat(u.path, &st) == 0 {
            if st.st_flags & UInt32(SF_IMMUTABLE | SF_RESTRICTED) != 0 { return T("защищено системой") }
            if st.st_flags & UInt32(UF_IMMUTABLE) != 0 { return T("файл заблокирован (снимите «Защитить» в свойствах)") }
        }
        if !fm.isDeletableFile(atPath: u.path) {
            return FullDiskAccess.isGranted ? T("нет прав на удаление, нужен пароль администратора") : T("нет прав: возможно, нужен «Полный доступ к диску»")
        }
        return T("занято программой или защищено системой")
    }

    /// Проверка перед удалением: папка всё ещё пустая
    static func wholly(_ dir: URL, _ fm: FileManager) -> Bool {
        var sink: [URL] = []
        return collectEmpty(dir, fm, &sink)
    }

    struct AppIndex {
        var tokens = Set<String>()      // названия, исполняемые файлы, последние части идентификаторов (в нижнем регистре, без пробелов)
        var vendors = Set<String>()     // «издатели»: первые две части идентификатора (com.google, org.amnezia…)

        func contains(_ bid: String) -> Bool {
            let low = bid.lowercased()
            let parts = low.split(separator: ".").map(String.init)
            if parts.count >= 2, vendors.contains(parts[0] + "." + parts[1]) { return true }
            if let last = parts.last, tokens.contains(last) { return true }
            return tokens.contains { ($0.count >= 4 && low.hasSuffix("." + $0)) || ($0.count >= 7 && low.contains($0)) }
        }
    }

    static func buildAppIndex(installedIDs: Set<String>) -> AppIndex {
        let fm = FileManager.default
        var idx = AppIndex()
        func addID(_ id: String) {
            let parts = id.lowercased().split(separator: ".").map(String.init)
            if parts.count >= 2, parts[0] + "." + parts[1] != "com.apple" { idx.vendors.insert(parts[0] + "." + parts[1]) }
            if let l = parts.last { idx.tokens.insert(l) }
        }
        func addName(_ n: String) {
            let t = n.lowercased().replacingOccurrences(of: " ", with: "")
            if t.count >= 3 { idx.tokens.insert(t) }
        }
        for id in installedIDs { addID(id) }
        var apps: [String] = []
        func collect(_ dir: String, _ depth: Int) {
            for n in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
                let p = dir + "/" + n
                if n.hasSuffix(".app") { apps.append(p) }
                else if depth > 0, !n.hasPrefix("."), (try? fm.contentsOfDirectory(atPath: p)) != nil { collect(p, depth - 1) }
            }
        }
        collect("/Applications", 2)
        collect("/System/Applications", 1)
        collect(NSHomeDirectory() + "/Applications", 2)
        func readInfo(_ bundle: String) {
            guard let d = NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist") else { return }
            if let id = d["CFBundleIdentifier"] as? String { addID(id) }
            for k in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
                if let v = d[k] as? String { addName(v) }
            }
        }
        for app in apps {
            addName(((app as NSString).lastPathComponent as NSString).deletingPathExtension)
            readInfo(app)
            // помощники и расширения внутри программы имеют свои идентификаторы
            for sub in ["Contents/Library/LoginItems", "Contents/XPCServices", "Contents/PlugIns", "Contents/Library/LaunchServices"] {
                for n in (try? fm.contentsOfDirectory(atPath: app + "/" + sub)) ?? [] { readInfo(app + "/" + sub + "/" + n) }
            }
        }
        return idx
    }

    private static func isOrphanID(_ bid: String, ids: Set<String>) -> Bool {
        guard bid.split(separator: ".").count >= 3,
              !bid.hasPrefix("com.apple."), !bid.hasPrefix("group."), !bid.hasPrefix(".") else { return false }
        return !isInstalled(bid, ids: ids)
    }
}

struct CleanOverlay: View {
    @ObservedObject var model: CleanModel
    let store: Store

    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        ZStack {
            ToolScrim()
            VStack(spacing: 8) {
                ToolHeaderCard(symbol: "sparkles", title: T("Очистка мусора"), subtitle: T("Кэши, логи, Корзина, Xcode, а также пустое, битое и забытое"))
                content.mZone()
            }
            .padding(10)
            .frame(minWidth: 560, maxWidth: 560, minHeight: 360, maxHeight: .infinity)
            .mDialog()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .scanning:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(T("Ищу мусор…")).foregroundColor(.secondary)
                Text(model.scanText).font(.caption).foregroundColor(.secondary)
                Spacer()
                HStack { Spacer(); Button(T("Отмена")) { store.clean = nil } }.padding(12)
            }
        case .review: review
        case .confirm: confirm
        case .working:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(model.workText).foregroundColor(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 24)
                Spacer()
            }
        case .done: done
        }
    }

    private var review: some View {
        VStack(spacing: 0) {
            if model.categories.isEmpty {
                Spacer()
                Image(systemName: "checkmark.seal.fill").font(.system(size: 36)).foregroundColor(.green)
                Text(T("Мусора не найдено")).font(.title3.bold()).padding(.top, 6)
                Spacer()
                HStack { Spacer(); Button(T("Закрыть")) { store.clean = nil } }.padding(12)
            } else {
                Text(Tf("Найдено: %@", "\(fmt(model.totalSize))")).font(.title3.bold()).padding(.top, 10)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach($model.categories) { $cat in categoryRow($cat); Divider() }
                    }
                    .padding(.horizontal, 14)
                }
                Divider()
                HStack {
                    Text(Tf("Выбрано: %@", "\(fmt(model.selectedSize))")).font(.callout)
                    Spacer()
                    Button(T("Отмена")) { store.clean = nil }
                    Button(T("Очистить…")) { model.stage = .confirm }.disabled(model.selectedItems.isEmpty)
                }
                .padding(12)
            }
        }
    }

    private func categoryRow(_ cat: Binding<JunkCategory>) -> some View {
        let c = cat.wrappedValue
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    cat.wrappedValue.setAll(!c.allSelected)
                } label: {
                    Image(systemName: c.allSelected ? "checkmark.square.fill"
                          : (c.selectedCount > 0 ? "minus.square.fill" : "square"))
                        .font(.system(size: 15))
                        .foregroundColor(c.selectedCount > 0 ? .accentColor : .secondary)
                }
                .buttonStyle(.plain)
                HStack(spacing: 8) {
                    Image(systemName: c.symbol).frame(width: 22).foregroundColor(.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.title).font(.system(size: 13, weight: .medium))
                        Text(c.note).font(.caption).foregroundColor(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(c.size > 0 ? fmt(c.size) : Tf("%@ шт.", "\(c.items.count)")).font(.callout)
                        if c.selectedCount > 0 && !c.allSelected {
                            Text(Tf("выбрано %@", "\(fmt(c.selectedSize))")).font(.caption2).foregroundColor(.accentColor)
                        }
                    }
                    Image(systemName: c.expanded ? "chevron.down" : "chevron.right")
                        .frame(width: 14).foregroundColor(.secondary)
                }
                .padding(.vertical, 3).padding(.horizontal, 4)
                .hoverHighlight(6)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { cat.wrappedValue.expanded.toggle() } }
            }
            if c.expanded {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(cat.items) { $it in
                        HStack(spacing: 8) {
                            Toggle("", isOn: $it.selected).labelsHidden().toggleStyle(.checkbox)
                            Text(it.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            if it.needsAdmin { Image(systemName: "lock").foregroundColor(.secondary) }
                            Spacer()
                            Text(it.size > 0 ? fmt(it.size) : "").foregroundColor(.secondary)
                        }
                        .font(.caption)
                        .padding(.vertical, 2).padding(.horizontal, 4)
                        .hoverHighlight(5)
                        .contentShape(Rectangle())
                        .onTapGesture { it.selected.toggle() }
                    }
                }
                .padding(.leading, 30)
            }
        }
        .padding(.vertical, 7)
    }

    private var confirm: some View {
        let needsPassword = model.selectedItems.contains { $0.needsAdmin }
        return VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 36)).foregroundColor(.orange)
            Text(T("Вы уверены?")).font(.title3.bold())
            Text(Tf("Будет убрано объектов: %@ (%@).\n", "\(model.selectedItems.count)", "\(fmt(model.selectedSize))")
                 + T("Всё, что не требует пароля, уйдёт в Корзину: оттуда это можно вернуть, а место освободится после очистки Корзины. Содержимое самой Корзины удаляется безвозвратно.")
                 + (needsPassword ? T("\nСистемные файлы удаляются сразу и безвозвратно, система запросит пароль.") : ""))
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal, 24)
            Spacer()
            HStack {
                Button(T("Нет, вернуться")) { model.stage = .review }
                Button(T("Да, очистить")) { store.performClean(model) }.foregroundColor(.red)
            }
            .padding(.bottom, 16)
        }
    }

    private var done: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: model.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 36))
                .foregroundColor(model.failed.isEmpty ? .green : .orange)
            Text(Tf("Освобождено: %@", "\(fmt(model.freed))")).font(.title3.bold())
            Text(Tf("Удалено объектов: %@", "\(model.removedCount)")).font(.callout).foregroundColor(.secondary)
            if !model.failed.isEmpty {
                Text(Tf("Не удалось удалить (%@). Причина указана рядом с каждым объектом:", "\(model.failed.count)"))
                    .font(.caption).foregroundColor(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 24)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.failed, id: \.self) { p in
                            Text(p.replacingOccurrences(of: NSHomeDirectory(), with: "~") + " — " + (model.failedReason[p] ?? ""))
                                .font(.caption).lineLimit(2).truncationMode(.middle)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .frame(maxHeight: 80)
            }
            Spacer()
            Button(T("Закрыть")) { store.clean = nil }.padding(.bottom, 16)
        }
    }
}

// MARK: - Права администратора (стандартное окно авторизации macOS)

/// Запрос пароля администратора: показывается внутри окна «Пуск»
final class PasswordRequest: Identifiable {
    let id = UUID()
    let user: String
    let message: String?
    let completion: (String?) -> Void
    init(user: String, message: String?, completion: @escaping (String?) -> Void) {
        self.user = user
        self.message = message
        self.completion = completion
    }
}

enum Admin {
    struct Result {
        var ok: Bool
        var output: String = ""
        /// Короткое пояснение, если что-то пошло не так (попадает в сообщение пользователю)
        var detail: String = ""
    }

    private static var cached: (password: String, date: Date)?
    private static let lock = NSLock()

    /// Спрашиваем пароль в окне «Пуск» и ждём ответа (вызывать только не из главного потока)
    private static func ask(message: String?) -> String? {
        let sem = DispatchSemaphore(value: 0)
        var answer: String?
        DispatchQueue.main.async {
            guard let store = Store.current else { sem.signal(); return }
            store.pwTool = ToolWindows.shared.keyKind()
            store.pwRequest = PasswordRequest(user: NSUserName(), message: message) { pw in
                answer = pw
                sem.signal()
            }
        }
        sem.wait()
        return answer
    }

    /// sudo читает пароль со стандартного входа — в списке процессов он не виден
    private static func sudo(_ password: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-S", "-k", "-p", ""] + args
        let inPipe = Pipe()
        let outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = outPipe
        do { try p.run() } catch { return (-1, "") }
        inPipe.fileHandleForWriting.write((password + "\n").data(using: .utf8) ?? Data())
        try? inPipe.fileHandleForWriting.close()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// Запускает программу с правами администратора. Пароль пользователь вводит в окне «Пуск»;
    /// он держится в памяти 5 минут, чтобы не спрашивать несколько раз подряд.
    static func run(tool: String, args: [String]) -> Result {
        var message: String? = nil
        for _ in 0..<3 {
            let password: String
            lock.lock(); let c = cached; lock.unlock()
            if let c = c, Date().timeIntervalSince(c.date) < 300 {
                password = c.password
            } else {
                guard let asked = ask(message: message) else {
                    return Result(ok: false, detail: T("отменено пользователем"))
                }
                password = asked
            }
            if sudo(password, ["/usr/bin/true"]).0 != 0 {
                lock.lock(); cached = nil; lock.unlock()
                message = T("Неверный пароль, попробуйте ещё раз")
                continue
            }
            lock.lock(); cached = (password, Date()); lock.unlock()
            let (code, out) = sudo(password, [tool] + args)
            return Result(ok: true, output: out, detail: code == 0 ? "" : Tf("код %@", "\(code)"))
        }
        return Result(ok: false, detail: T("неверный пароль"))
    }
}

/// На время ввода пароля переключаем раскладку на английскую, потом возвращаем прежнюю
enum InputSourceSwitcher {
    private static var saved: TISInputSource?

    static func switchToASCII() {
        saved = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        if let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() {
            TISSelectInputSource(ascii)
        }
    }

    static func restore() {
        if let s = saved { TISSelectInputSource(s) }
        saved = nil
    }
}

/// Невидимый элемент, который ловит нажатия клавиш и собирает пароль
struct PasswordCapture: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onCancel: () -> Void

    final class Catcher: NSView {
        var parent: PasswordCapture?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let w = self.window else { return }
                w.makeFirstResponder(self)
            }
        }
        override func keyDown(with event: NSEvent) {
            guard let p = parent else { return }
            switch event.keyCode {
            case 36, 76: p.onSubmit(); return
            case 53: p.onCancel(); return
            case 51:
                if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) { p.text = "" }
                else if !p.text.isEmpty { p.text.removeLast() }
                return
            default: break
            }
            if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) { return }
            if let chars = event.characters {
                let printable = chars.filter { !$0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
                p.text += printable
            }
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard let p = parent else { return false }
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v" {
                if let str = NSPasteboard.general.string(forType: .string) {
                    p.text += str.filter { !$0.isNewline }
                }
                return true
            }
            return false
        }
    }

    func makeNSView(context: Context) -> Catcher {
        let v = Catcher()
        v.parent = self
        return v
    }

    func updateNSView(_ v: Catcher, context: Context) { v.parent = self }
}

struct PasswordOverlay: View {
    let request: PasswordRequest
    let store: Store
    @State private var password = ""
    var body: some View {
        ZStack {
            Color.black.opacity(0.45).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 12) {
                Image(systemName: "lock.shield.fill").font(.system(size: 22, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.7)], startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.black.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                    .shadow(color: MTheme.shadow, radius: 1.5, x: 0, y: 1)
                Text(T("Нужен пароль администратора")).font(.headline)
                Text(Tf("«StartForMac» вносит изменения в систему.\nПользователь: %@", "\(request.user)"))
                    .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
                if let m = request.message {
                    Text(m).font(.callout).foregroundColor(.orange)
                }
                // Своё поле ввода: никаких подсказок менеджеров паролей и пароль никогда не виден
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.clear).mInset(focused: true)   // утопленное поле, как в «Монтаже»
                    if password.isEmpty {
                        Text(T("Пароль")).foregroundColor(.secondary)
                    } else {
                        Text(String(repeating: "●", count: password.count))
                            .lineLimit(1).truncationMode(.head).padding(.horizontal, 8)
                    }
                    PasswordCapture(text: $password, onSubmit: { submit() }, onCancel: {
                        cancel()
                        // Esc закрывает и само окно «Пуск»
                        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
                    })
                }
                .frame(width: 260, height: 26)
                HStack {
                    Button(T("Отмена")) { cancel() }
                    Button(T("Разрешить")) { submit() }.buttonStyle(MButtonStyle(prominent: true)).disabled(password.isEmpty)
                }
            }
            .padding(22)
            .frame(width: 340)
            .mDialog()
        }
        .onAppear {
            InputSourceSwitcher.switchToASCII()
        }
        .onDisappear { InputSourceSwitcher.restore() }
    }

    private func submit() {
        let pw = password
        password = ""
        store.pwRequest = nil
        request.completion(pw)
    }

    private func cancel() {
        password = ""
        store.pwRequest = nil
        request.completion(nil)
    }
}

// MARK: - Обслуживание системы

enum MaintStatus: Equatable {
    case idle, running, ok(String), failed(String)
}

struct MaintTask: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let info: String
    let command: String        // что именно будет выполнено (показываем пользователю)
    let needsAdmin: Bool
    var selected = false
    var status: MaintStatus = .idle
}

final class MaintModel: ObservableObject {
    @Published var tasks: [MaintTask] = Maintenance.allTasks
    @Published var running = false
    @Published var note = ""

    var selectedCount: Int { tasks.filter { $0.selected }.count }

    func set(_ id: String, _ status: MaintStatus) {
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].status = status }
    }
}

enum Maintenance {
    static let allTasks: [MaintTask] = [
        MaintTask(id: "ram", title: T("Освободить оперативную память"), symbol: "memorychip",
                  info: T("Выгружает неиспользуемые данные из памяти, чтобы программы открывались быстрее."),
                  command: "sudo purge",
                  needsAdmin: true),
        MaintTask(id: "ls", title: T("Пересобрать список «Открыть с помощью»"), symbol: "list.bullet.rectangle",
                  info: T("Лечит дубли программ в меню «Открыть с помощью», неверные программы по умолчанию и пропавшие значки файлов. Ничего не удаляет: macOS заново собирает список приложений. Может занять до минуты."),
                  command: "lsregister -kill -r -domain local -domain system -domain user",
                  needsAdmin: false),
        MaintTask(id: "ql", title: T("Очистить кэш просмотра и миниатюр"), symbol: "eye",
                  info: T("Помогает, если пробел в Finder показывает пустой или старый просмотр файла, а миниатюры не обновляются. Кэш создастся заново сам."),
                  command: "qlmanage -r cache; qlmanage -r",
                  needsAdmin: false),
        MaintTask(id: "ui", title: T("Перезапустить Dock, Finder и строку меню"), symbol: "arrow.clockwise",
                  info: T("Лечит зависший Dock, значки, которые не обновляются, и «залипшую» строку меню. Экран на секунду мигнёт, окна Finder закроются и откроются заново; открытые программы и файлы не затрагиваются."),
                  command: "killall Dock; killall Finder; killall SystemUIServer",
                  needsAdmin: false),
        MaintTask(id: "audio", title: T("Перезапустить звуковую службу"), symbol: "speaker.wave.2",
                  info: T("Помогает, если пропал звук, он трещит или не переключается на наушники. Звук на пару секунд пропадёт. Перезагружать Мак не нужно."),
                  command: "sudo killall coreaudiod",
                  needsAdmin: true),
        MaintTask(id: "bt", title: T("Перезапустить Bluetooth"), symbol: "dot.radiowaves.left.and.right",
                  info: T("Помогает, если наушники, мышь или клавиатура не подключаются или «не видны». Bluetooth-устройства на несколько секунд отключатся и подключатся снова."),
                  command: "sudo killall bluetoothd",
                  needsAdmin: true),
        MaintTask(id: "net", title: T("Перезапустить всё, что связано с сетью"), symbol: "arrow.triangle.2.circlepath",
                  info: T("Сбрасывает кэш DNS и на несколько секунд выключает и снова включает все сетевые подключения (Ethernet, Wi-Fi, USB-модемы, VPN-службы системы), адрес в сети получается заново. Помогает, если сеть «зависла», пропал интернет при живом подключении или не открываются сайты. Связь на несколько секунд пропадёт."),
                  command: "dscacheutil -flushcache; killall -HUP mDNSResponder; networksetup -setnetworkserviceenabled <каждая служба> off / on",
                  needsAdmin: true),
        MaintTask(id: "wifi", title: T("Перезапустить Wi-Fi"), symbol: "wifi",
                  info: T("Выключает Wi-Fi адаптер на пару секунд и включает снова, Mac заново подключается к сети. Помогает, если Wi-Fi не видит сети, часто отваливается или подключён, но интернета нет. Остальные подключения (кабель и другие) не затрагиваются."),
                  command: "networksetup -setairportpower <Wi-Fi> off; sleep 2; networksetup -setairportpower <Wi-Fi> on",
                  needsAdmin: true),
        MaintTask(id: "dns", title: T("Сбросить кэш DNS"), symbol: "network",
                  info: T("Помогает, если сайты не открываются или открываются по старым адресам."),
                  command: "dscacheutil -flushcache; killall -HUP mDNSResponder",
                  needsAdmin: true),
        MaintTask(id: "mail", title: T("Ускорить Почту"), symbol: "envelope",
                  info: T("Оптимизирует базу писем в «Почте». Почта должна быть закрыта, нужен «Полный доступ к диску»."),
                  command: "sqlite3 ~/Library/Mail/V*/MailData/\"Envelope Index\" \"VACUUM;\"",
                  needsAdmin: false),
        MaintTask(id: "spotlight", title: T("Переиндексировать Spotlight"), symbol: "magnifyingglass",
                  info: T("Пересоздаёт поисковый индекс, если Spotlight не находит файлы. Индексация займёт какое-то время."),
                  command: "sudo mdutil -E /",
                  needsAdmin: true),
        MaintTask(id: "perms", title: T("Восстановить права доступа"), symbol: "lock.rotation",
                  info: T("Сбрасывает права на файлы вашей домашней папки к стандартным."),
                  command: "diskutil resetUserPermissions / $(id -u)",
                  needsAdmin: false),
        MaintTask(id: "tm", title: T("Прореживание снимков Time Machine"), symbol: "clock.arrow.circlepath",
                  info: T("Удаляет локальные снимки Time Machine и освобождает занятое ими место."),
                  command: "sudo tmutil thinlocalsnapshots / 99999999999 4",
                  needsAdmin: true),
    ]

    /// Понятное объяснение неудачи: код, причина по выводу команды
    static func failure(code: String, output: String) -> String {
        var s = Tf("Не удалось (код %@)", code)
        if code == "127" {
            s += ". " + T("Команда не найдена — на этой версии macOS её нет.")
        } else if let last = output.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).last(where: { !$0.isEmpty }) {
            s += ". " + Tf("Причина: %@", String(last.prefix(140)))
        }
        return s
    }

    /// Команды, которым нужен администратор (выполняются все вместе, пароль спрашивается один раз)
    static func adminCommand(_ id: String) -> String? {
        switch id {
        case "ram": return "/usr/sbin/purge"
        case "audio": return "/usr/bin/killall coreaudiod"
        case "bt": return "/usr/bin/killall bluetoothd"
        case "net":
            // список включённых служб запоминается ОДИН раз до выключения: после него все службы помечены «*»,
            // и повторное чтение списка пропустило бы их — сеть осталась бы выключенной
            let toggle = { (state: String) in
                "printf \"%s\\n\" \"$NSL\" | while IFS= read -r NS; do [ -n \"$NS\" ] && /usr/sbin/networksetup -setnetworkserviceenabled \"$NS\" \(state) </dev/null; done"
            }
            return "NSL=$(/usr/sbin/networksetup -listallnetworkservices | /usr/bin/tail -n +2 | /usr/bin/sed \"/^\\*/d\"); "
                + "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder; "
                + toggle("off") + "; /bin/sleep 3; "
                + toggle("on") + "; /bin/sleep 1; " + toggle("on")
        case "wifi":
            return "WD=$(/usr/sbin/networksetup -listallhardwareports | /usr/bin/awk '/Wi-Fi|AirPort/{f=1;next} f&&/Device/{print $2;exit}'); "
                + "if [ -z \"$WD\" ]; then echo \"Wi-Fi adapter not found\"; false; "
                + "else /usr/sbin/networksetup -setairportpower \"$WD\" off; /bin/sleep 2; /usr/sbin/networksetup -setairportpower \"$WD\" on; fi"
        case "dns": return "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder"
        case "spotlight": return "/usr/bin/mdutil -E /"
        case "tm": return "/usr/bin/tmutil thinlocalsnapshots / 99999999999 4"
        default: return nil
        }
    }

    /// Задачи, которые выполняются от имени пользователя
    static func runUser(_ id: String) -> MaintStatus? {
        switch id {
        case "ls": return rebuildLaunchServices()
        case "ql": return clearQuickLook()
        case "ui": return restartUI()
        case "mail": return speedUpMail()
        case "perms": return resetPermissions()
        default: return nil
        }
    }

    private static func shell(_ path: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private static func speedUpMail() -> MaintStatus {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty {
            return .failed(T("Закройте «Почту» и повторите"))
        }
        let fm = FileManager.default
        let base = NSHomeDirectory() + "/Library/Mail"
        guard let versions = try? fm.contentsOfDirectory(atPath: base) else {
            return .failed(T("Нет доступа к ~/Library/Mail — нужен «Полный доступ к диску»"))
        }
        var done = 0
        for v in versions where v.hasPrefix("V") {
            let db = "\(base)/\(v)/MailData/Envelope Index"
            if fm.fileExists(atPath: db), shell("/usr/bin/sqlite3", [db, "VACUUM;"]).0 == 0 { done += 1 }
        }
        return done > 0 ? .ok(Tf("Оптимизировано баз: %@", "\(done)")) : .failed(T("База «Почты» не найдена или нет доступа"))
    }

    private static func rebuildLaunchServices() -> MaintStatus {
        let ls = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        guard FileManager.default.isExecutableFile(atPath: ls) else { return .failed(T("Утилита lsregister не найдена на этой версии macOS")) }
        let r = shell(ls, ["-kill", "-r", "-domain", "local", "-domain", "system", "-domain", "user"])
        return r.0 == 0 ? .ok(T("Список приложений пересобран")) : .failed(failure(code: "\(r.0)", output: r.1))
    }

    private static func clearQuickLook() -> MaintStatus {
        let a = shell("/usr/bin/qlmanage", ["-r", "cache"])
        let b = shell("/usr/bin/qlmanage", ["-r"])
        return a.0 == 0 && b.0 == 0 ? .ok(T("Кэш очищен")) : .failed(failure(code: "\(a.0 != 0 ? a.0 : b.0)", output: a.0 != 0 ? a.1 : b.1))
    }

    private static func restartUI() -> MaintStatus {
        var bad: [String] = []
        for name in ["Dock", "Finder", "SystemUIServer"] where shell("/usr/bin/killall", [name]).0 != 0 { bad.append(name) }
        return bad.isEmpty ? .ok(T("Перезапущено")) : .failed(Tf("Не удалось перезапустить: %@", bad.joined(separator: ", ")))
    }

    private static func resetPermissions() -> MaintStatus {
        let r = shell("/usr/sbin/diskutil", ["resetUserPermissions", "/", String(getuid())])
        return r.0 == 0 ? .ok(T("Права восстановлены")) : .failed(Tf("Не удалось (код %@)", "\(r.0)"))
    }
}

// MARK: - Анализатор диска (как DaisyDisk)

final class DiskNode: Identifiable {
    let id = UUID()
    let name: String
    let url: URL
    var size: Int64
    let isDir: Bool
    var isBucket = false
    var children: [DiskNode] = []
    weak var parent: DiskNode?

    init(name: String, url: URL, size: Int64, isDir: Bool) {
        self.name = name
        self.url = url
        self.size = size
        self.isDir = isDir
    }
}

enum DiskScanner {
    /// Файлы и папки меньше 1 МБ в дерево не попадают, а суммируются в «Мелкие объекты» — иначе дерево всего диска не поместилось бы в память
    static let threshold: Int64 = 1_048_576
    /// Папки, которые не обходим никогда: iCloud Drive и сторонние файловые провайдеры (обход идёт через сетевой провайдер и подвисает) и служебные дубликаты
    static let skipSuffixes = ["/Library/Mobile Documents", "/Library/CloudStorage"]
    static let skipAlways: Set<String> = ["/.nofollow", "/.vol", "/dev", "/net", "/home", "/Network", "/Volumes", "/System/Volumes", "/private/var/vm", "/.Spotlight-V100", "/.fseventsd", "/.DocumentRevisions-V100"]

    final class State {
        let lock = NSLock()
        var scanned = 0
        var unreadable = 0
        var cancelled = false
        var path = ""
        var links = Set<UInt64>()
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    static func scan(root: URL, skip: Set<String>, state: State) -> DiskNode {
        let path = root.path
        return scanDir(path, name: path == "/" ? "/" : root.lastPathComponent, depth: 0, skip: skip.union(skipAlways), state: state)
    }

    /// Пересканирование одной папки: kept-подпапки из `reuse` берутся готовыми, остальное (мелкое) читается заново
    static func scanNode(_ path: String, name: String, skip: Set<String>, state: State, reuse: [String: DiskNode]?) -> DiskNode {
        scanDir(path, name: name, depth: 0, skip: skip, state: state, reuse: reuse)
    }

    private static func scanDir(_ path: String, name: String, depth: Int, skip: Set<String>, state: State, reuse: [String: DiskNode]? = nil) -> DiskNode {
        let node = DiskNode(name: name, url: URL(fileURLWithPath: path), size: 0, isDir: true)
        if state.isCancelled { return node }
        if depth <= 5 { state.lock.lock(); state.path = path; state.lock.unlock() }
        guard let dir = opendir(path) else {
            state.lock.lock(); state.unreadable += 1; state.lock.unlock()
            return node
        }
        let fd = dirfd(dir)
        var total: Int64 = 0
        var small: Int64 = 0
        var smallCount = 0
        var count = 0
        var kept: [DiskNode] = []
        var dirs: [(String, String)] = []
        var reused: [DiskNode] = []
        var st = stat()
        while let ent = readdir(dir) {
            let nm = withUnsafePointer(to: &ent.pointee.d_name) { p in
                p.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            if nm == "." || nm == ".." { continue }
            count += 1
            var type = ent.pointee.d_type
            if type == UInt8(DT_LNK) { continue }
            var haveStat = false
            if type == UInt8(DT_UNKNOWN) {
                guard fstatat(fd, nm, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                haveStat = true
                switch st.st_mode & S_IFMT {
                case S_IFDIR: type = UInt8(DT_DIR)
                case S_IFREG: type = UInt8(DT_REG)
                default: continue
                }
            }
            if type == UInt8(DT_DIR) {
                let full = path == "/" ? "/" + nm : path + "/" + nm
                if skip.contains(full) { continue }
                if skipSuffixes.contains(where: { full.hasSuffix($0) }) { continue }
                if let r = reuse?[nm] { reused.append(r); continue }
                dirs.append((full, nm))
            } else if type == UInt8(DT_REG) {
                if !haveStat, fstatat(fd, nm, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
                // жёсткие ссылки считаем один раз
                if st.st_nlink > 1, !state.markLink(UInt64(st.st_ino) ^ (UInt64(UInt32(bitPattern: st.st_dev)) << 48)) { continue }
                let sz = Int64(st.st_blocks) * 512
                total += sz
                if sz >= threshold {
                    kept.append(DiskNode(name: nm, url: URL(fileURLWithPath: path == "/" ? "/" + nm : path + "/" + nm), size: sz, isDir: false))
                } else {
                    small += sz
                    smallCount += 1
                }
            }
        }
        closedir(dir)
        state.lock.lock(); state.scanned += count; state.lock.unlock()

        var results = [DiskNode?](repeating: nil, count: dirs.count)
        let rlock = NSLock()
        let work: (Int) -> Void = { i in
            let child = scanDir(dirs[i].0, name: dirs[i].1, depth: depth + 1, skip: skip, state: state)
            rlock.lock(); results[i] = child; rlock.unlock()
        }
        if depth < 4 && dirs.count > 1 {
            DispatchQueue.concurrentPerform(iterations: dirs.count, execute: work)
        } else {
            for i in dirs.indices { work(i) }
        }
        for child in reused + results.compactMap({ $0 }) {
            total += child.size
            if child.size >= threshold { kept.append(child) } else { small += child.size; smallCount += 1 }
        }
        node.size = total
        if total < threshold { return node }
        if small > 0 {
            let b = DiskNode(name: Tf("Мелкие объекты (%@)", "\(smallCount)"), url: node.url, size: small, isDir: false)
            b.isBucket = true
            kept.append(b)
        }
        kept.sort { $0.size > $1.size }
        for c in kept { c.parent = node }
        node.children = kept
        return node
    }
}

extension DiskScanner.State {
    /// true — ссылка встретилась впервые и её размер надо учесть
    func markLink(_ key: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return links.insert(key).inserted
    }
}

struct DiskCacheNode: Codable {
    var n: String
    var s: Int64
    var d: Bool
    var b: Bool
    var c: [DiskCacheNode]
}

struct DiskCache: Codable {
    var root: String
    var event: UInt64
    var date: Date
    var unreadable: Int
    var tree: DiskCacheNode
}

extension DiskNode {
    func cacheNode() -> DiskCacheNode {
        DiskCacheNode(n: name, s: size, d: isDir, b: isBucket, c: children.map { $0.cacheNode() })
    }

    static func from(_ c: DiskCacheNode, url: URL, parent: DiskNode?) -> DiskNode {
        let node = DiskNode(name: c.n, url: url, size: c.s, isDir: c.d)
        node.isBucket = c.b
        node.parent = parent
        node.children = c.c.map { ch in
            DiskNode.from(ch, url: ch.b ? url : url.appendingPathComponent(ch.n), parent: node)
        }
        return node
    }
}

/// Журнал изменений файловой системы (FSEvents): какие папки менялись с момента `since`
final class FSHistory {
    private var paths: [(String, Bool)] = []
    private var bad = false
    private var finished = false
    private var stream: FSEventStreamRef?
    private var done: (([(String, Bool)]?) -> Void)?
    private let queue = DispatchQueue(label: "disk.fshistory")

    func start(root: String, since: UInt64, done: @escaping ([(String, Bool)]?) -> Void) {
        self.done = done
        // поток удерживает объект сам: иначе запоздалый вызов от FSEvents после освобождения FSHistory падал (EXC_BAD_ACCESS)
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: { info in
                                           if let i = info { _ = Unmanaged<FSHistory>.fromOpaque(i).retain() }
                                           return info
                                       },
                                       release: { info in
                                           if let i = info { Unmanaged<FSHistory>.fromOpaque(i).release() }
                                       },
                                       copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info = info else { return }
            let me = Unmanaged<FSHistory>.fromOpaque(info).takeUnretainedValue()
            if me.finished { return }
            let list = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            let droppedMask = UInt32(kFSEventStreamEventFlagUserDropped) | UInt32(kFSEventStreamEventFlagKernelDropped) | UInt32(kFSEventStreamEventFlagEventIdsWrapped)
            for i in 0..<count {
                let f = eventFlags[i]
                if f & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 { me.finish(); return }
                if f & droppedMask != 0 { me.bad = true }
                if i < list.count { me.paths.append((list[i], f & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0)) }
            }
        }
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [root] as CFArray, since, 0.0, FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes)) else {
            done(nil)
            return
        }
        stream = s
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        queue.asyncAfter(deadline: .now() + 60) { [weak self] in self?.finish(timeout: true) }
    }

    private func finish(timeout: Bool = false) {
        if finished { return }
        finished = true
        if let s = stream {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            stream = nil
        }
        let result: [(String, Bool)]? = (bad || timeout) ? nil : paths
        let d = done
        done = nil
        d?(result)
    }
}

struct CollectedItem: Identifiable {
    let url: URL
    let name: String
    let size: Int64
    let isDir: Bool
    var id: String { url.path }
}

/// Предпросмотр файла стандартной утилитой macOS (Quick Look)
enum DiskPreview {
    private static var proc: Process?
    static func show(_ url: URL) {
        proc?.terminate()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        p.arguments = ["-p", url.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        proc = p
    }
}

final class DiskModel: ObservableObject {
    static let shared = DiskModel()

    enum Stage { case choose, scanning, result }
    @Published var stage: Stage = .choose
    @Published var root: DiskNode?
    @Published var current: DiskNode?
    @Published var scanned = 0
    @Published var scanPath = ""
    @Published var unreadable = 0
    @Published var pendingDelete: DiskNode?
    @Published var message: String?
    @Published var refreshing = false
    @Published var scanDate: Date?
    private(set) var whole = false
    /// Папка, выбранная вручную (или брошенная в окно); nil — «Домашняя папка» / «Весь диск»
    private(set) var customPath: String?
    /// Коллектор: объекты, собранные для удаления одним махом
    @Published var collected: [CollectedItem] = []
    @Published var confirmCollector = false
    private var eventId: UInt64 = 0
    private var generation = 0
    private var state: DiskScanner.State?
    private var timer: Timer?
    private var history: FSHistory?

    private struct Target {
        let node: DiskNode
        var full: Bool
        let depth: Int
    }

    private var rootPath: String { customPath ?? (whole ? "/" : NSHomeDirectory()) }
    private var skipSet: Set<String> { whole ? ["/Volumes", "/System/Volumes", "/dev", "/net", "/home"] : [] }

    private static func cacheURL(path: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("StartMenu")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if path == "/" { return dir.appendingPathComponent("disk-whole.json") }
        if path == NSHomeDirectory() { return dir.appendingPathComponent("disk-home.json") }
        var h: UInt64 = 14695981039346656037                      // FNV-1a: имя файла кэша не должно меняться между запусками
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return dir.appendingPathComponent("disk-\(String(h, radix: 16)).json")
    }

    /// «Домашняя папка» или «Весь диск»
    func scan(whole: Bool, fresh: Bool = false) {
        customPath = nil
        self.whole = whole
        begin(fresh: fresh)
    }

    /// Любая папка или диск
    func scan(folder: URL, fresh: Bool = false) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { return }
        if stage == .scanning { cancel() }
        let path = folder.standardizedFileURL.path
        customPath = path
        whole = path == "/"
        begin(fresh: fresh)
    }

    /// Брошенный в окно объект: папку или диск анализируем, у файла берём его папку
    func scanDropped(_ url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        scan(folder: isDir.boolValue ? url : url.deletingLastPathComponent())
    }

    func rescan() { begin(fresh: true) }

    /// Открыть анализ: если есть сохранённый — показать его сразу и обновить только изменения; иначе полный обход
    private func begin(fresh: Bool) {
        message = nil
        collected = []
        confirmCollector = false
        if fresh { fullScan(); return }
        generation += 1
        let gen = generation
        let rp = rootPath
        stage = .scanning
        scanned = 0
        scanPath = T("Загрузка сохранённого анализа…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var cache: DiskCache?
            if let data = try? Data(contentsOf: DiskModel.cacheURL(path: rp)),
               let c = try? JSONDecoder().decode(DiskCache.self, from: data),
               c.root == rp, Date().timeIntervalSince(c.date) < 14 * 86400 {
                cache = c
            }
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation, self.stage == .scanning else { return }
                if let c = cache {
                    self.install(c)
                    self.refresh()
                } else {
                    self.fullScan()
                }
            }
        }
    }

    private func install(_ c: DiskCache) {
        let r = DiskNode.from(c.tree, url: URL(fileURLWithPath: c.root), parent: nil)
        root = r
        current = r
        eventId = c.event
        scanDate = c.date
        unreadable = c.unreadable
        stage = .result
    }

    private func saveCache() {
        guard let root = root else { return }
        let cache = DiskCache(root: rootPath, event: eventId, date: scanDate ?? Date(), unreadable: unreadable, tree: root.cacheNode())
        let url = DiskModel.cacheURL(path: rootPath)
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(cache) { try? data.write(to: url, options: .atomic) }
        }
    }

    private func fullScan() {
        generation += 1
        let gen = generation
        stage = .scanning
        scanned = 0
        scanPath = ""
        message = nil
        refreshing = false
        let ev = FSEventsGetCurrentEventId()
        let st = DiskScanner.State()
        state = st
        let rootURL = URL(fileURLWithPath: rootPath)
        let skip = skipSet
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            st.lock.lock(); let n = st.scanned; let p = st.path; st.lock.unlock()
            self?.scanned = n
            self?.scanPath = p
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let node = DiskScanner.scan(root: rootURL, skip: skip, state: st)
            st.lock.lock(); let bad = st.unreadable; st.lock.unlock()
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation, !st.isCancelled else { return }
                self.timer?.invalidate()
                self.root = node
                self.current = node
                self.unreadable = bad
                self.eventId = ev
                self.scanDate = Date()
                self.stage = .result
                self.saveCache()
            }
        }
    }

    /// Дешёвое обновление: берём из журнала FSEvents только папки, менявшиеся после прошлого анализа, и перечитываем их
    func refresh() {
        guard stage == .result, root != nil, !refreshing else { return }
        refreshing = true
        let gen = generation
        let newEvent = FSEventsGetCurrentEventId()
        let h = FSHistory()
        history = h
        h.start(root: rootPath, since: eventId) { [weak self] events in
            DispatchQueue.main.async { self?.applyChanges(events, newEvent: newEvent, gen: gen) }
        }
    }

    private func applyChanges(_ events: [(String, Bool)]?, newEvent: UInt64, gen: Int) {
        history = nil
        guard gen == generation, stage == .result else { refreshing = false; return }
        guard let events = events, events.count < 50000, let rootNode = root else {
            refreshing = false
            fullScan()
            return
        }
        let rp = rootPath
        let prefix = rp == "/" ? "/" : rp + "/"
        let skip = skipSet.union(DiskScanner.skipAlways)
        var targets: [Target] = []
        for (raw, must) in events {
            var p = raw
            if p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            guard p == rp || p.hasPrefix(prefix) else { continue }
            if skip.contains(where: { p == $0 || p.hasPrefix($0 + "/") }) { continue }
            if DiskScanner.skipSuffixes.contains(where: { p.hasSuffix($0) || p.contains($0 + "/") }) { continue }
            var node = rootNode
            var depth = 0
            if p != rp {
                for comp in p.dropFirst(prefix.count).split(separator: "/") {
                    let name = String(comp)
                    if let ch = node.children.first(where: { $0.isDir && !$0.isBucket && $0.name == name }) {
                        node = ch
                        depth += 1
                    } else { break }
                }
            }
            let exact = node.url.path == p
            if let idx = targets.firstIndex(where: { $0.node === node }) {
                if must && exact { targets[idx].full = true }
            } else {
                targets.append(Target(node: node, full: must && exact, depth: depth))
            }
        }
        targets.sort { $0.depth < $1.depth }
        let curPath = current?.url.path
        let st = DiskScanner.State()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var results: [(DiskNode, DiskNode)] = []
            for t in targets {
                var reuse: [String: DiskNode]? = nil
                if !t.full {
                    var r: [String: DiskNode] = [:]
                    for c in t.node.children where c.isDir && !c.isBucket { r[c.name] = c }
                    reuse = r
                }
                let n = DiskScanner.scanNode(t.node.url.path, name: t.node.name, skip: skip, state: st, reuse: reuse)
                results.append((t.node, n))
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                defer { self.refreshing = false }
                guard gen == self.generation else { return }
                self.objectWillChange.send()
                for (old, new) in results { self.replace(old, with: new) }
                if let cp = curPath, let r = self.root { self.current = self.find(cp, in: r) } else { self.current = self.root }
                self.eventId = newEvent
                self.scanDate = Date()
                self.saveCache()
            }
        }
    }

    private func find(_ path: String, in rootNode: DiskNode) -> DiskNode {
        let rp = rootPath
        let prefix = rp == "/" ? "/" : rp + "/"
        guard path != rp, path.hasPrefix(prefix) else { return rootNode }
        var node = rootNode
        for comp in path.dropFirst(prefix.count).split(separator: "/") {
            let name = String(comp)
            guard let ch = node.children.first(where: { $0.isDir && !$0.isBucket && $0.name == name }) else { return node }
            node = ch
        }
        return node
    }

    private func isAttached(_ n: DiskNode) -> Bool {
        var x = n
        while let p = x.parent {
            if !p.children.contains(where: { $0 === x }) { return false }
            x = p
        }
        return x === root
    }

    private func replace(_ old: DiskNode, with new: DiskNode) {
        guard isAttached(old) else { return }
        guard let parent = old.parent else { root = new; return }
        let delta = new.size - old.size
        parent.children.removeAll { $0 === old }
        if new.size >= DiskScanner.threshold {
            new.parent = parent
            parent.children.append(new)
        } else if let b = parent.children.first(where: { $0.isBucket }) {
            b.size += new.size
        } else {
            let b = DiskNode(name: Tf("Мелкие объекты (%@)", "1"), url: parent.url, size: new.size, isDir: false)
            b.isBucket = true
            b.parent = parent
            parent.children.append(b)
        }
        var p: DiskNode? = parent
        while let q = p {
            q.size += delta
            q.children.sort { $0.size > $1.size }
            p = q.parent
        }
    }

    func cancel() {
        generation += 1
        if let st = state { st.lock.lock(); st.cancelled = true; st.lock.unlock() }
        timer?.invalidate()
        refreshing = false
        stage = .choose
    }

    // MARK: Коллектор

    var collectedSize: Int64 { collected.reduce(0) { $0 + $1.size } }

    func isCollected(_ n: DiskNode) -> Bool {
        let p = n.url.path
        return collected.contains { p == $0.url.path || p.hasPrefix($0.url.path + "/") }
    }

    func collect(_ n: DiskNode) {
        guard !n.isBucket, !isCollected(n) else { return }
        let p = n.url.path
        collected.removeAll { $0.url.path.hasPrefix(p + "/") }          // вложенное уже не нужно: берём папку целиком
        collected.append(CollectedItem(url: n.url, name: n.name, size: n.size, isDir: n.isDir))
    }

    func collect(path: String) {
        if let r = root, let n = nodeAt(path, in: r) { collect(n) }
    }

    func toggleCollect(_ n: DiskNode) {
        if isCollected(n) { collected.removeAll { $0.url.path == n.url.path } } else { collect(n) }
    }

    func uncollect(_ c: CollectedItem) { collected.removeAll { $0.id == c.id } }

    private func nodeAt(_ path: String, in rootNode: DiskNode) -> DiskNode? {
        let rp = rootPath
        let prefix = rp == "/" ? "/" : rp + "/"
        if path == rp { return rootNode }
        guard path.hasPrefix(prefix) else { return nil }
        var node = rootNode
        for comp in path.dropFirst(prefix.count).split(separator: "/") {
            let name = String(comp)
            guard let ch = node.children.first(where: { !$0.isBucket && $0.name == name }) else { return nil }
            node = ch
        }
        return node
    }

    /// Всё из коллектора — в Корзину одним действием
    func trashCollected() {
        let items = collected
        guard !items.isEmpty else { return }
        NSWorkspace.shared.recycle(items.map { $0.url }) { _, _ in
            DispatchQueue.main.async {
                var left: [CollectedItem] = []
                for it in items {
                    if FileManager.default.fileExists(atPath: it.url.path) { left.append(it); continue }
                    if let r = self.root, let n = self.nodeAt(it.url.path, in: r), let par = n.parent {
                        let size = n.size
                        par.children.removeAll { $0 === n }
                        var p: DiskNode? = par
                        while let q = p { q.size -= size; p = q.parent }
                    }
                }
                self.collected = left
                self.message = left.isEmpty ? nil : Tf("Не удалось переместить в Корзину объектов: %@", "\(left.count)")
                self.objectWillChange.send()
                self.saveCache()
            }
        }
    }

    func drill(_ n: DiskNode) { if n.isDir && !n.isBucket { current = n } }
    func up() { if let p = current?.parent { current = p } }

    func trash(_ n: DiskNode) {
        NSWorkspace.shared.recycle([n.url]) { _, error in
            DispatchQueue.main.async {
                if let e = error {
                    self.message = Tf("Не удалось переместить в Корзину: %@", e.localizedDescription)
                    return
                }
                let size = n.size
                var p = n.parent
                p?.children.removeAll { $0 === n }
                while let q = p { q.size -= size; p = q.parent }
                self.objectWillChange.send()
                self.saveCache()
            }
        }
    }
}

struct DiskSeg {
    let node: DiskNode
    let a0: Double
    let a1: Double
    let ring: Int
    let color: Color
}

/// Невидимая прослойка: сообщает положение мыши над видом (координаты сверху вниз, как в SwiftUI); клики пропускает
struct HoverTracker: NSViewRepresentable {
    let onMove: (CGPoint?) -> Void

    func makeNSView(context: Context) -> TrackerView {
        let v = TrackerView()
        v.onMove = onMove
        return v
    }

    func updateNSView(_ v: TrackerView, context: Context) { v.onMove = onMove }

    final class TrackerView: NSView {
        var onMove: ((CGPoint?) -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            for a in trackingAreas { removeTrackingArea(a) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
            super.updateTrackingAreas()
        }
        override func mouseMoved(with e: NSEvent) { onMove?(convert(e.locationInWindow, from: nil)) }
        override func mouseEntered(with e: NSEvent) { onMove?(convert(e.locationInWindow, from: nil)) }
        override func mouseExited(with e: NSEvent) { onMove?(nil) }
    }
}

struct SunburstView: View {
    let current: DiskNode
    let onPick: (DiskNode) -> Void
    let onUp: () -> Void
    private let rings = 3
    @State private var hover: CGPoint?

    private func hit(_ p: CGPoint, _ g: (c: CGPoint, R: CGFloat, hole: CGFloat, ringW: CGFloat), _ segs: [DiskSeg]) -> DiskSeg? {
        let dx = p.x - g.c.x
        let dy = p.y - g.c.y
        let r = (dx * dx + dy * dy).squareRoot()
        guard r > g.hole, r <= g.R else { return nil }
        let ring = Int((r - g.hole) / g.ringW)
        var a = Double(atan2(dy, dx)) + Double.pi / 2
        if a < 0 { a += 2 * Double.pi }
        return segs.first(where: { $0.ring == ring && a >= $0.a0 && a < $0.a1 })
    }

    private func segments() -> [DiskSeg] {
        var out: [DiskSeg] = []
        func walk(_ n: DiskNode, _ a0: Double, _ a1: Double, _ ring: Int, _ hue: Double?) {
            guard ring < rings else { return }
            let total = Double(n.children.reduce(0) { $0 + $1.size })
            guard total > 0 else { return }
            var start = a0
            for c in n.children {
                let span = (a1 - a0) * Double(c.size) / total
                if span >= 0.012 {
                    let h = hue ?? ((start + span / 2) / (2 * Double.pi))
                    let color: Color = c.isBucket
                        ? Color(white: 0.6 - 0.05 * Double(ring))
                        : Color(hue: h, saturation: 0.55 - 0.07 * Double(ring), brightness: 0.95 - 0.07 * Double(ring))
                    out.append(DiskSeg(node: c, a0: start, a1: start + span, ring: ring, color: color))
                    if c.isDir && !c.isBucket { walk(c, start, start + span, ring + 1, h) }
                }
                start += span
            }
        }
        walk(current, 0, 2 * Double.pi, 0, nil)
        return out
    }

    private func geometry(_ size: CGSize) -> (c: CGPoint, R: CGFloat, hole: CGFloat, ringW: CGFloat) {
        let R = max(10, min(size.width, size.height) / 2 - 4)
        let hole = R * 0.28
        return (CGPoint(x: size.width / 2, y: size.height / 2), R, hole, (R - hole) / CGFloat(rings))
    }

    var body: some View {
        GeometryReader { geo in
            let g = geometry(geo.size)
            let segs = segments()
            let hovered: DiskSeg? = hover.flatMap { hit($0, g, segs) }
            ZStack {
                Canvas { ctx, size in
                    for sg in segs {
                        let r0 = g.hole + g.ringW * CGFloat(sg.ring) + 1
                        let r1 = g.hole + g.ringW * CGFloat(sg.ring + 1) - 1
                        var path = Path()
                        let steps = max(2, Int((sg.a1 - sg.a0) / 0.04))
                        for i in 0...steps {
                            let a = sg.a0 + (sg.a1 - sg.a0) * Double(i) / Double(steps) - Double.pi / 2
                            let pt = CGPoint(x: g.c.x + r1 * CGFloat(cos(a)), y: g.c.y + r1 * CGFloat(sin(a)))
                            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                        }
                        for i in stride(from: steps, through: 0, by: -1) {
                            let a = sg.a0 + (sg.a1 - sg.a0) * Double(i) / Double(steps) - Double.pi / 2
                            path.addLine(to: CGPoint(x: g.c.x + r0 * CGFloat(cos(a)), y: g.c.y + r0 * CGFloat(sin(a))))
                        }
                        path.closeSubpath()
                        ctx.fill(path, with: .color(sg.color))
                        if let h = hovered, h.node === sg.node {
                            ctx.stroke(path, with: .color(Color.primary), lineWidth: 2)
                        }
                    }
                    let hole = Path(ellipseIn: CGRect(x: g.c.x - g.hole, y: g.c.y - g.hole, width: g.hole * 2, height: g.hole * 2))
                    ctx.fill(hole, with: .color(Color.primary.opacity(0.08)))
                }
                VStack(spacing: 2) {
                    if let h = hovered {
                        Text(h.node.name).font(.system(size: 11, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
                        Text(ByteCountFormatter.string(fromByteCount: h.node.size, countStyle: .file))
                            .font(.system(size: 12, weight: .medium))
                        Text(String(format: "%.1f%%", 100 * Double(h.node.size) / Double(max(1, current.size))))
                            .font(.system(size: 10)).foregroundColor(.secondary)
                    } else {
                        if current.parent != nil { Image(systemName: "arrow.up").font(.caption).foregroundColor(.secondary) }
                        Text(current.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        Text(ByteCountFormatter.string(fromByteCount: current.size, countStyle: .file))
                            .font(.system(size: 10)).foregroundColor(.secondary)
                    }
                }
                .frame(width: g.hole * 1.7)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .overlay(HoverTracker { hover = $0 })
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                let dx = v.location.x - g.c.x
                let dy = v.location.y - g.c.y
                if (dx * dx + dy * dy).squareRoot() <= g.hole { onUp(); return }
                if let h = hit(v.location, g, segs) { onPick(h.node) }
            })
        }
    }
}

struct DiskPanel: View {
    @ObservedObject var model: DiskModel
    @ObservedObject var store: Store
    @State private var dropTargeted = false
    @State private var collectorTargeted = false

    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
    static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    private func openFullDiskSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(u) }
    }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "chart.pie.fill", title: T("Анализатор диска"),
                           subtitle: T("Что занимает место: нажмите на сектор или папку, чтобы заглянуть внутрь"))
            content.mZone()
        }
        .padding(10)
        .frame(minWidth: 640, minHeight: 440)
        .background(MTheme.window)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in dropFolder(providers) }
        .overlay {
            if dropTargeted {
                ZStack {
                    Color.accentColor.opacity(0.12)
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8]))
                        .padding(10)
                }
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if let d = model.pendingDelete { confirm(d) }
            else if model.confirmCollector { confirmCollected() }
        }
    }

    private func dropFolder(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var url: URL?
            if let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
            else if let u = item as? URL { url = u }
            guard let u = url else { return }
            DispatchQueue.main.async { model.scanDropped(u) }
        }
        return true
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = T("Анализировать")
        panel.message = T("Выберите папку или диск")
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.begin { r in
            if r == .OK, let u = panel.url { model.scan(folder: u) }
        }
    }

    private func dropCollect(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }) else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let ns = obj as? NSString else { return }
            let str = ns as String
            guard str.hasPrefix("disk:") else { return }
            DispatchQueue.main.async { model.collect(path: String(str.dropFirst(5))) }
        }
        return true
    }

    private var collectorBar: some View {
        Group {
            if model.collected.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "tray").foregroundColor(.secondary)
                    Text(T("Коллектор: перетащите сюда лишнее или нажмите значок лотка у объекта"))
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12).frame(height: 40)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "tray.full.fill").foregroundColor(.accentColor)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.collected) { c in
                                HStack(spacing: 4) {
                                    Text(c.name).lineLimit(1).frame(maxWidth: 140)
                                    Text(fmt(c.size)).foregroundColor(.secondary)
                                    Button { model.uncollect(c) } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                                        .buttonStyle(.plain).help(T("Убрать из коллектора"))
                                }
                                .font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                .help(c.url.path)
                            }
                        }
                    }
                    Text(Tf("В коллекторе: %@ (%@)", "\(model.collected.count)", "\(fmt(model.collectedSize))")).font(.callout)
                    Button(T("Очистить")) { model.collected = [] }
                    Button(T("Удалить…")) { model.confirmCollector = true }
                        .disabled(model.refreshing)
                }
                .padding(.horizontal, 12).frame(height: 44)
            }
        }
        .background(collectorTargeted ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.06))
        .onDrop(of: [UTType.plainText], isTargeted: $collectorTargeted) { providers in dropCollect(providers) }
    }

    private func confirmCollected() -> some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 12) {
                Image(systemName: "trash.circle.fill").font(.system(size: 34)).foregroundColor(.orange)
                Text(Tf("Переместить в Корзину объектов: %@?", "\(model.collected.count)")).font(.title3.bold())
                Text(model.collected.prefix(5).map { "\($0.name) (\(fmt($0.size)))" }.joined(separator: "\n")
                     + (model.collected.count > 5 ? "\n…" : ""))
                    .font(.caption).multilineTextAlignment(.center).lineLimit(7)
                Text(Tf("Освободится: %@", "\(fmt(model.collectedSize))")).font(.callout)
                Text(T("Вернуть можно из Корзины, пока вы её не очистили.")).font(.caption).foregroundColor(.secondary)
                HStack {
                    Button(T("Нет, вернуться")) { model.confirmCollector = false }
                    Button(T("Да, в Корзину")) { model.confirmCollector = false; model.trashCollected() }.foregroundColor(.red)
                }
            }
            .padding(20)
            .frame(width: 340)
            .mDialog()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .choose:
            VStack(spacing: 14) {
                Spacer()
                HStack(spacing: 16) {
                    Button { model.scan(whole: false) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "house").font(.system(size: 26))
                            Text(T("Домашняя папка"))
                        }.frame(width: 150, height: 90)
                    }
                    Button { model.scan(whole: true) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "internaldrive").font(.system(size: 26))
                            Text(T("Весь диск"))
                        }.frame(width: 150, height: 90)
                    }
                    Button { chooseFolder() } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "folder.badge.plus").font(.system(size: 26))
                            Text(T("Выбрать папку…"))
                        }.frame(width: 150, height: 90)
                    }
                }
                Text(T("Или перетащите папку или диск в окно")).font(.caption).foregroundColor(.secondary)
                if !store.fullDiskAccess {
                    Text(T("Для анализа всего диска нужен «Полный доступ к диску», иначе часть папок будет недоступна."))
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal, 30)
                    Button(T("Разрешения…")) { openFullDiskSettings() }
                }
                Spacer()
                HStack { Spacer(); Button(T("Закрыть")) { DiskWindowController.shared.close() } }.padding(12)
            }
        case .scanning:
            VStack(spacing: 10) {
                Spacer()
                ProgressView()
                Text(Tf("Просмотрено: %@", "\(model.scanned)")).foregroundColor(.secondary)
                Text(model.scanPath).font(.caption).foregroundColor(.secondary)
                    .lineLimit(1).truncationMode(.middle).padding(.horizontal, 30)
                Spacer()
                HStack { Spacer(); Button(T("Отмена")) { model.cancel() } }.padding(12)
            }
        case .result:
            if let cur = model.current, let root = model.root {
                VStack(spacing: 0) {
                    crumbs(cur)
                    Divider()
                    HStack(spacing: 0) {
                        SunburstView(current: cur, onPick: { model.drill($0) }, onUp: { model.up() })
                            .padding(12)
                            .frame(minWidth: 240)
                        Divider()
                        list(cur, root)
                            .frame(minWidth: 280)
                    }
                    Divider()
                    collectorBar
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Tf("Всего: %@", "\(fmt(root.size))")).font(.callout)
                            if model.refreshing {
                                Text(T("Обновляется…")).font(.caption).foregroundColor(.secondary)
                            } else if let d = model.scanDate {
                                Text(Tf("Данные от %@", DiskPanel.dateFmt.string(from: d))).font(.caption).foregroundColor(.secondary)
                            }
                            if model.unreadable > 0 {
                                if store.fullDiskAccess {
                                    Text(Tf("Защищено macOS и не читается: %@ папок (системные данные)", "\(model.unreadable)"))
                                        .font(.caption).foregroundColor(.secondary)
                                } else {
                                    Text(Tf("Часть папок недоступна: %@. Выдайте «Полный доступ к диску».", "\(model.unreadable)"))
                                        .font(.caption).foregroundColor(.orange)
                                }
                            }
                            if let m = model.message { Text(m).font(.caption).foregroundColor(.orange) }
                        }
                        Spacer()
                        if model.unreadable > 0 && !store.fullDiskAccess { Button(T("Разрешения…")) { openFullDiskSettings() } }
                        Button(T("Пересканировать")) { model.rescan() }
                        Button(T("Новый анализ")) { model.stage = .choose }
                        Button(T("Закрыть")) { DiskWindowController.shared.close() }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func crumbs(_ cur: DiskNode) -> some View {
        var chain: [DiskNode] = []
        var n: DiskNode? = cur
        while let x = n { chain.insert(x, at: 0); n = x.parent }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(chain.enumerated()), id: \.offset) { i, node in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary) }
                    Button { model.current = node } label: {
                        Text(node.name).font(.system(size: 12, weight: node === cur ? .semibold : .regular))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverHighlight(5)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    private func list(_ cur: DiskNode, _ root: DiskNode) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(cur.children.prefix(300)) { c in
                    HStack(spacing: 8) {
                        Image(systemName: c.isBucket ? "ellipsis.circle" : (c.isDir ? "folder.fill" : "doc"))
                            .foregroundColor(c.isDir && !c.isBucket ? .accentColor : .secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).lineLimit(1).truncationMode(.middle)
                            GeometryReader { g in
                                RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.5))
                                    .frame(width: g.size.width * CGFloat(Double(c.size) / Double(max(1, cur.size))), height: 3)
                            }
                            .frame(height: 3)
                        }
                        Text(fmt(c.size)).font(.callout).foregroundColor(.secondary)
                        if !c.isBucket {
                            if !c.isDir {
                                Button { DiskPreview.show(c.url) } label: {
                                    Image(systemName: "eye").foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain).help(T("Предпросмотр"))
                            }
                            Button { model.toggleCollect(c) } label: {
                                Image(systemName: model.isCollected(c) ? "tray.full.fill" : "tray.and.arrow.down")
                                    .foregroundColor(model.isCollected(c) ? .accentColor : .secondary)
                            }
                            .buttonStyle(.plain).help(model.isCollected(c) ? T("Убрать из коллектора") : T("В коллектор"))
                            Button { NSWorkspace.shared.activateFileViewerSelecting([c.url]) } label: {
                                Image(systemName: "magnifyingglass.circle").foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain).help(T("Показать в Finder"))
                            Button { model.pendingDelete = c } label: {
                                Image(systemName: "trash").foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain).disabled(model.refreshing).help(T("В Корзину…"))
                        }
                    }
                    .padding(.vertical, 5).padding(.horizontal, 8)
                    .hoverHighlight(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.isCollected(c) ? Color.accentColor.opacity(0.12) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { model.drill(c) }
                    .onDrag { c.isBucket ? NSItemProvider() : internalDragProvider("disk:" + c.url.path) }
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
        }
    }

    private func confirm(_ d: DiskNode) -> some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 12) {
                Image(systemName: "trash.circle.fill").font(.system(size: 34)).foregroundColor(.orange)
                Text(T("Переместить в Корзину?")).font(.title3.bold())
                Text("\(d.name) (\(fmt(d.size)))").multilineTextAlignment(.center).lineLimit(3)
                Text(T("Вернуть можно из Корзины, пока вы её не очистили.")).font(.caption).foregroundColor(.secondary)
                HStack {
                    Button(T("Нет, вернуться")) { model.pendingDelete = nil }
                    Button(T("Да, в Корзину")) { model.trash(d); model.pendingDelete = nil }.foregroundColor(.red)
                }
            }
            .padding(20)
            .frame(width: 320)
            .mDialog()
        }
    }
}

final class DiskWindowController: NSObject, NSWindowDelegate {
    static let shared = DiskWindowController()
    private var window: NSWindow?

    /// Отдельное окно анализатора: «Пуск» его только запускает, дальше оно живёт само
    func show(store: Store) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = T("Анализатор диска")
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 640, height: 440)
            w.contentView = NSHostingView(rootView: DiskWindowRoot(store: store, model: DiskModel.shared).mToolStyle())
            w.delegate = self
            if !w.setFrameUsingName("DiskAnalyzerWindow") { w.center() }
            w.setFrameAutosaveName("DiskAnalyzerWindow")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    @objc private func languageChanged() { window?.title = T("Анализатор диска") }

    func windowDidBecomeKey(_ notification: Notification) { DiskModel.shared.refresh() }
}

struct DiskWindowRoot: View {
    @ObservedObject var store: Store
    @ObservedObject var model: DiskModel
    var body: some View { DiskPanel(model: model, store: store).id(store.language) }
}

// MARK: - Форматирование флешек

enum FormatKind: String, CaseIterable, Identifiable {
    case fat32, fat16, exfat, hfs, apfs
    var id: String { rawValue }

    var title: String {
        switch self {
        case .fat32: return "FAT32"
        case .fat16: return "FAT16"
        case .exfat: return "exFAT"
        case .hfs: return "Mac OS Extended (HFS+)"
        case .apfs: return "APFS"
        }
    }
    /// Имя формата для diskutil
    var personality: String {
        switch self {
        case .fat32: return "MS-DOS FAT32"
        case .fat16: return "MS-DOS FAT16"
        case .exfat: return "ExFAT"
        case .hfs: return "JHFS+"
        case .apfs: return "APFS"
        }
    }
    var isFAT: Bool { self == .fat32 || self == .fat16 }
    var maxName: Int {
        switch self {
        case .fat32, .fat16: return 11
        case .exfat: return 15
        default: return 27
        }
    }
    var supportsMBR: Bool { self != .apfs }
    var defaultScheme: String { (self == .hfs || self == .apfs) ? "GPT" : "MBR" }
    var maxSize: Int64? {
        switch self {
        case .fat16: return 4_294_967_296
        case .fat32: return 2_199_023_255_552
        default: return nil
        }
    }
    var note: String {
        switch self {
        case .fat32: return T("Самый совместимый: Windows, Mac, Linux, камеры, ТВ, магнитолы. Файлы до 4 ГБ.")
        case .fat16: return T("Для очень старых устройств. Объём до 4 ГБ, файлы до 2 ГБ.")
        case .exfat: return T("Для файлов больше 4 ГБ. Windows, Mac, современный Linux; старая техника может не понять.")
        case .hfs: return T("Только для Mac (журналируемая).")
        case .apfs: return T("Только для Mac, современная файловая система.")
        }
    }
}

struct FormatDrive: Identifiable {
    let id: String          // disk4
    let name: String
    let size: Int64
    let bus: String
    let volumes: [String]
    var fs: String = ""
}

final class FormatModel: ObservableObject {
    enum Stage { case pick, confirm, working, done }
    enum Tab { case format, speed, info }
    @Published var tab: Tab = .format { didSet { if tab == .info { loadInfo() } } }
    @Published var info: [DiskInfoSection] = []
    @Published var infoLoading = false
    let speed = SpeedModel()

    @Published var stage: Stage = .pick
    @Published var drives: [FormatDrive] = []
    @Published var loading = true
    @Published var selectedID: String? { didSet { if tab == .info { loadInfo() } } }
    @Published var kind: FormatKind = .fat32 {
        didSet {
            if !kind.supportsMBR { scheme = "GPT" }
            else if oldValue.defaultScheme != kind.defaultScheme { scheme = kind.defaultScheme }
        }
    }
    @Published var scheme = "MBR"
    @Published var label = "USB"
    @Published var resultOK = false
    @Published var resultText = ""
    @Published var resultFS = ""
    @Published var ejectNote = ""
    private var observers: [NSObjectProtocol] = []
    private var lastDisk = ""

    init() {
        refresh()
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                guard let self = self, self.stage == .pick else { return }
                self.refresh()
            })
        }
    }

    deinit {
        for o in observers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
    }

    var selected: FormatDrive? { drives.first { $0.id == selectedID } }

    var cleanLabel: String {
        let t = label.trimmingCharacters(in: .whitespaces)
        let base = t.isEmpty ? "UNTITLED" : t
        return kind.isFAT ? base.uppercased() : base
    }

    var sizeProblem: String? {
        guard let d = selected, let m = kind.maxSize, d.size > m else { return nil }
        return kind == .fat16 ? T("Диск слишком велик для FAT16 (максимум 4 ГБ)") : T("Диск слишком велик для FAT32 (максимум 2 ТБ)")
    }

    var nameProblem: String? {
        let n = cleanLabel
        if n.count > kind.maxName { return Tf("Имя слишком длинное (максимум %@ символов)", "\(kind.maxName)") }
        let bad: Set<Character> = (kind == .hfs || kind == .apfs) ? ["/", ":"] : Set("*?.,;:/\\|+=<>[]\"")
        if n.contains(where: { bad.contains($0) }) || n.hasPrefix("-") { return T("В имени есть недопустимые символы") }
        // у FAT имя хранится в однобайтной кодировке: кириллица и прочее не латинское diskutil не принимает
        if kind.isFAT && n.contains(where: { !$0.isASCII }) { return T("Для FAT имя только латиницей: буквы, цифры, пробел, - и _") }
        return nil
    }

    var canFormat: Bool { selected != nil && sizeProblem == nil && nameProblem == nil && !speed.running }

    func refresh() {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let list = FormatModel.loadDrives()
            DispatchQueue.main.async {
                self.drives = list
                self.loading = false
                if let s = self.selectedID, !list.contains(where: { $0.id == s }) { self.selectedID = nil }
                if self.selectedID == nil, list.count == 1 { self.selectedID = list[0].id }
                if self.tab == .info { self.loadInfo() }
            }
        }
    }

    // MARK: diskutil

    static func runTool(_ path: String, _ args: [String], mergeErrors: Bool, timeout: TimeInterval = 0) -> (Int32, Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = mergeErrors ? pipe : FileHandle.nullDevice
        do { try p.run() } catch { return (-1, Data()) }
        // зависший диск не должен подвесить операцию навсегда
        var killer: DispatchWorkItem?
        if timeout > 0 {
            let w = DispatchWorkItem { if p.isRunning { p.terminate() } }
            killer = w
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: w)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer?.cancel()
        return (p.terminationStatus, data)
    }

    static func plist(_ args: [String]) -> [String: Any]? {
        let (code, data) = runTool("/usr/sbin/diskutil", args, mergeErrors: false, timeout: 20)
        guard code == 0,
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
        return obj
    }

    static func wholeDisk(_ id: String) -> String {
        guard id.hasPrefix("disk") else { return id }
        return "disk" + String(id.dropFirst(4).prefix(while: { $0.isNumber }))
    }

    /// Только внешние физические диски; тот, с которого загружен Mac, не показываем никогда
    private static func loadDrives() -> [FormatDrive] {
        guard let list = plist(["list", "-plist", "external", "physical"]) else { return [] }
        var boot = Set<String>()
        if let root = plist(["info", "-plist", "/"]) {
            if let stores = root["APFSPhysicalStores"] as? [[String: Any]] {
                for st in stores { if let id = st["APFSPhysicalStore"] as? String { boot.insert(wholeDisk(id)) } }
            }
            if let pw = root["ParentWholeDisk"] as? String { boot.insert(pw) }
        }
        var out: [FormatDrive] = []
        for d in list["AllDisksAndPartitions"] as? [[String: Any]] ?? [] {
            guard let id = d["DeviceIdentifier"] as? String, !boot.contains(id) else { continue }
            guard let info = plist(["info", "-plist", id]) else { continue }
            if (info["Internal"] as? Bool) == true { continue }
            let size = (info["TotalSize"] as? NSNumber)?.int64Value ?? (info["Size"] as? NSNumber)?.int64Value ?? 0
            guard size > 0 else { continue }
            var name = (info["MediaName"] as? String) ?? ""
            if name.isEmpty { name = T("Внешний диск") }
            var vols: [String] = []
            var fsList: [String] = []
            for p in d["Partitions"] as? [[String: Any]] ?? [] {
                if let v = p["VolumeName"] as? String, !v.isEmpty { vols.append(v) }
                let c = (p["Content"] as? String) ?? ""
                if c == "EFI" || c.isEmpty { continue }
                let pi = (p["DeviceIdentifier"] as? String).flatMap { plist(["info", "-plist", $0]) } ?? [:]
                let n = fsName(pi, content: c)
                if !fsList.contains(n) { fsList.append(n) }
            }
            if fsList.isEmpty, let c = d["Content"] as? String, !c.isEmpty, !c.hasSuffix("_partition_scheme") { fsList = [fsName(info, content: c)] }
            out.append(FormatDrive(id: id, name: name, size: size, bus: (info["BusProtocol"] as? String) ?? "", volumes: vols, fs: fsList.joined(separator: ", ")))
        }
        return out
    }

    /// Хотя бы один раздел диска смонтирован (после форматирования macOS обычно монтирует новый том сама)
    private static func volumeMounted(_ disk: String) -> Bool {
        guard let list = plist(["list", "-plist", disk]),
              let first = (list["AllDisksAndPartitions"] as? [[String: Any]])?.first else { return false }
        for p in first["Partitions"] as? [[String: Any]] ?? [] {
            if let mp = p["MountPoint"] as? String, !mp.isEmpty { return true }
        }
        return false
    }

    private static func resultFS(_ disk: String) -> String {
        guard let list = plist(["list", "-plist", disk]),
              let first = (list["AllDisksAndPartitions"] as? [[String: Any]])?.first else { return "" }
        for p in (first["Partitions"] as? [[String: Any]] ?? []).reversed() {
            if let id = p["DeviceIdentifier"] as? String, let n = p["VolumeName"] as? String, !n.isEmpty,
               let info = plist(["info", "-plist", id]) {
                return (info["FilesystemName"] as? String) ?? (info["FilesystemType"] as? String) ?? ""
            }
        }
        return ""
    }

    func run() {
        guard canFormat, let d = selected else { return }
        stage = .working
        let name = cleanLabel
        let scheme = self.scheme
        let kind = self.kind
        lastDisk = d.id
        let args = ["eraseDisk", kind.personality, name, scheme, d.id]
        DispatchQueue.global(qos: .userInitiated).async {
            // сначала размонтируем все тома диска; если они заняты — принудительно
            if FormatModel.runTool("/usr/sbin/diskutil", ["unmountDisk", d.id], mergeErrors: true, timeout: 25).0 != 0 {
                _ = FormatModel.runTool("/usr/sbin/diskutil", ["unmountDisk", "force", d.id], mergeErrors: true, timeout: 25)
            }
            var (code, data) = FormatModel.runTool("/usr/sbin/diskutil", args, mergeErrors: true, timeout: 900)
            var out = String(data: data, encoding: .utf8) ?? ""
            let low = out.lowercased()
            if code != 0 && (low.contains("privilege") || low.contains("authoriz") || low.contains("permission")) {
                let r = Admin.run(tool: "/usr/sbin/diskutil", args: args)
                if r.ok { out = r.output; code = r.detail.isEmpty ? 0 : 1 } else { out = r.detail; code = 1 }
            }
            let fs = code == 0 ? FormatModel.resultFS(d.id) : ""
            // проверяем, что Mac и правда видит новый том; если нет — пробуем смонтировать и честно говорим, если не вышло
            var mountNote = ""
            var fallbackName = ""
            if code == 0 && !FormatModel.volumeMounted(d.id) {
                let r = FormatModel.runTool("/usr/sbin/diskutil", ["mountDisk", d.id], mergeErrors: true, timeout: 30)
                if !FormatModel.volumeMounted(d.id) {
                    let t = (String(data: r.1, encoding: .utf8) ?? "").split(separator: "\n").suffix(2).joined(separator: "\n")
                    mountNote = t.isEmpty ? "—" : String(t.prefix(300))
                    // некоторые имена флешка не принимает (том не монтируется): пробуем то же самое с именем «USB»
                    if name != "USB" {
                        let r2 = FormatModel.runTool("/usr/sbin/diskutil", ["eraseDisk", kind.personality, "USB", scheme, d.id],
                                                     mergeErrors: true, timeout: 900)
                        if r2.0 == 0 && FormatModel.volumeMounted(d.id) { mountNote = ""; fallbackName = name }
                    }
                }
            }
            DispatchQueue.main.async {
                if !fallbackName.isEmpty {
                    self.resultOK = true
                    self.resultFS = fs.isEmpty ? kind.title : fs
                    self.resultText = Tf("Имя «%@» эта флешка не приняла: том не монтировался. Диск отформатирован с именем «USB», его можно переименовать в Finder.", fallbackName)
                    self.ejectNote = ""
                    self.stage = .done
                    return
                }
                if !mountNote.isEmpty {
                    self.resultOK = false
                    self.resultFS = fs.isEmpty ? kind.title : fs
                    self.resultText = Tf("Диск отформатирован, но macOS не смонтировала том: %@", mountNote) + "\n" + T("Попробуйте схему GPT или другой формат.")
                    self.ejectNote = ""
                    self.stage = .done
                    return
                }
                self.resultOK = code == 0
                self.resultFS = fs.isEmpty ? kind.title : fs
                let lines = out.split(separator: "\n").suffix(3).joined(separator: "\n")
                self.resultText = code == 0 ? Tf("Готово: «%@» отформатирована", name)
                    : (lines.isEmpty ? T("Диск не отвечает. Отключите его и подключите заново.")
                       : (out.contains("69888") || out.contains("unmount")
                          ? T("Не удалось размонтировать диск: он занят. Закройте программы, которые с ним работают, или отключите его и подключите заново.")
                          : String(lines.prefix(400))))
                self.ejectNote = ""
                self.stage = .done
            }
        }
    }

    func eject() {
        let id = lastDisk
        DispatchQueue.global(qos: .userInitiated).async {
            let (code, _) = FormatModel.runTool("/usr/sbin/diskutil", ["eject", id], mergeErrors: true, timeout: 30)
            DispatchQueue.main.async { self.ejectNote = code == 0 ? T("Можно вынимать") : T("Не удалось извлечь: диск занят") }
        }
    }

    func again() {
        stage = .pick
        refresh()
    }
}

final class SpeedModel: ObservableObject {
    enum Stage { case idle, writing, reading, done, failed }
    struct Row: Identifiable {
        let id = UUID()
        let name: String
        let mbps: Double
        let mine: Bool
    }

    @Published var stage: Stage = .idle
    @Published var progress = 0.0
    @Published var liveMBps = 0.0
    @Published var writeMBps: Double?
    @Published var readMBps: Double?
    @Published var message = ""
    @Published var linkName = ""
    @Published var linkCeiling: Double?
    @Published var linkMbit: Double?
    @Published var sizeMB = 256
    @Published var phase = ""
    @Published var detecting = false

    private let lock = NSLock()
    private var cancelFlag = false
    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelFlag }
    var running: Bool { stage == .writing || stage == .reading }

    /// Типичные скорости (последовательные, МБ/с): название, чтение, запись — приблизительные
    static var references: [(String, Double, Double)] {
        [(T("Флешка USB 2.0"), 35, 20),
         (T("Карта SD (UHS-I)"), 90, 60),
         (T("Недорогая флешка USB 3.0"), 100, 40),
         (T("Внешний жёсткий диск 2,5″"), 110, 100),
         (T("Внешний SSD (SATA, USB 3)"), 450, 400),
         (T("Внешний NVMe SSD, USB 3.2 Gen 2"), 900, 800),
         (T("Внешний NVMe SSD, Thunderbolt / USB4"), 2500, 2200)]
    }

    /// Строки для сравнения: чтение сравниваем с чтением, запись — с записью
    func rows(read: Bool) -> [Row] {
        var r = SpeedModel.references.map { Row(name: $0.0, mbps: read ? $0.1 : $0.2, mine: false) }
        if let v = read ? readMBps : writeMBps { r.append(Row(name: T("Ваш диск"), mbps: v, mine: true)) }
        return r.sorted { $0.mbps < $1.mbps }
    }

    func closest(read: Bool) -> String? {
        guard let x = read ? readMBps : writeMBps else { return nil }
        let refs = SpeedModel.references.sorted { ($0.1) < ($1.1) }.map { ($0.0, read ? $0.1 : $0.2) }.sorted { $0.1 < $1.1 }
        return (refs.last(where: { $0.1 <= x }) ?? refs.first)?.0
    }

    func reset() {
        guard !running else { return }
        stage = .idle
        writeMBps = nil
        readMBps = nil
        message = ""
        progress = 0
    }

    func cancel() { lock.lock(); cancelFlag = true; lock.unlock() }

    // MARK: подключение

    private static func walkSpeed(_ node: Any, _ inherited: String?, _ disk: String) -> String? {
        if let arr = node as? [Any] {
            for x in arr { if let r = walkSpeed(x, inherited, disk) { return r } }
            return nil
        }
        guard let d = node as? [String: Any] else { return nil }
        let own = (d["device_speed"] as? String) ?? (d["Speed"] as? String) ?? (d["speed"] as? String) ?? inherited
        if let b = d["bsd_name"] as? String, FormatModel.wholeDisk(b) == disk { return own ?? "" }
        for (_, v) in d where v is [Any] || v is [String: Any] {
            if let r = walkSpeed(v, own, disk) { return r }
        }
        return nil
    }

    /// Скорость подключения из системного профиля USB (JSON, затем текстовый вид)
    private static func usbSpeedString(for disk: String) -> String? {
        for type in ["SPUSBDataType", "SPUSBHostDataType"] {
            let (code, data) = FormatModel.runTool("/usr/sbin/system_profiler", [type, "-json"], mergeErrors: false, timeout: 40)
            if code == 0, let root = try? JSONSerialization.jsonObject(with: data),
               let r = walkSpeed(root, nil, disk), !r.isEmpty { return r }
        }
        let (code, data) = FormatModel.runTool("/usr/sbin/system_profiler", ["SPUSBDataType"], mergeErrors: false, timeout: 40)
        guard code == 0 else { return nil }
        let lines = (String(data: data, encoding: .utf8) ?? "").components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("BSD Name:"),
                  FormatModel.wholeDisk(String(t.dropFirst(9)).trimmingCharacters(in: .whitespaces)) == disk else { continue }
            let indent = line.prefix(while: { $0 == " " }).count
            var j = i - 1
            while j >= 0 {
                let l = lines[j]
                let ind = l.prefix(while: { $0 == " " }).count
                let lt = l.trimmingCharacters(in: .whitespaces)
                if ind < indent && lt.hasPrefix("Speed:") {
                    return String(lt.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                }
                j -= 1
            }
        }
        return nil
    }

    /// Название подключения, скорость линка (Мбит/с) и практический предел (МБ/с)
    static func classify(_ raw: String) -> (String, Double, Double)? {
        let s = raw.lowercased()
        if s.contains("40 gb") || s.contains("thunderbolt") { return ("USB4 / Thunderbolt", 40000, 3000) }
        if s.contains("20 gb") { return ("USB 3.2 Gen 2×2", 20000, 1800) }
        if s.contains("10 gb") || s.contains("super_speed_plus") || s.contains("superspeed+") { return ("USB 3.1 Gen 2", 10000, 950) }
        if s.contains("5 gb") || s.contains("super_speed") || s.contains("superspeed") { return ("USB 3.0 (3.2 Gen 1)", 5000, 420) }
        if s.contains("480") || s.contains("high_speed") || s.contains("high speed") { return ("USB 2.0", 480, 38) }
        if s.contains("12 mb") || s.contains("full_speed") { return ("USB 1.1", 12, 1.1) }
        return nil
    }

    func detect(_ d: FormatDrive?) {
        linkName = ""
        linkCeiling = nil
        linkMbit = nil
        guard let d = d else { detecting = false; return }
        detecting = true
        let id = d.id
        DispatchQueue.global(qos: .utility).async {
            let raw = SpeedModel.usbSpeedString(for: id)
            let info = raw.flatMap { SpeedModel.classify($0) }
            DispatchQueue.main.async {
                self.detecting = false
                guard let (name, mbit, ceiling) = info else { return }
                let rate = mbit >= 1000 ? "\(Int(mbit / 1000)) " + T("Гбит/с") : "\(Int(mbit)) " + T("Мбит/с")
                self.linkName = name + " · " + rate
                self.linkCeiling = ceiling
                self.linkMbit = mbit
            }
        }
    }

    // MARK: тест

    /// Точка монтирования тома на этом диске: сначала по его собственным разделам, потом обходом томов (APFS)
    private static func mountPoint(of disk: String) -> String? {
        var best: String?
        if let list = FormatModel.plist(["list", "-plist", disk]),
           let first = (list["AllDisksAndPartitions"] as? [[String: Any]])?.first {
            for p in first["Partitions"] as? [[String: Any]] ?? [] {
                if let mp = p["MountPoint"] as? String, !mp.isEmpty {
                    if FileManager.default.isWritableFile(atPath: mp) { return mp }
                    if best == nil { best = mp }
                }
            }
            if best != nil { return best }
        }
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        for u in urls {
            var st = statfs()
            guard statfs(u.path, &st) == 0 else { continue }
            let from = withUnsafePointer(to: &st.f_mntfromname) { p in
                p.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            guard from.hasPrefix("/dev/") else { continue }
            let dev = String(from.dropFirst(5))
            if FormatModel.wholeDisk(dev) != disk {
                // том APFS живёт на синтезированном диске; физический диск указан в его описании
                guard let info = FormatModel.plist(["info", "-plist", dev]),
                      let stores = info["APFSPhysicalStores"] as? [[String: Any]] else { continue }
                let ids = stores.compactMap { ($0["APFSPhysicalStore"] as? String).map { FormatModel.wholeDisk($0) } }
                guard ids.contains(disk) else { continue }
            }
            if FileManager.default.isWritableFile(atPath: u.path) { return u.path }
            if best == nil { best = u.path }
        }
        return best
    }

    private func setPhase(_ text: String) {
        DispatchQueue.main.async { self.phase = text }
    }

    /// Каждая часть теста (запись, чтение) длится не дольше этого времени — медленная флешка не затянет тест
    private static let maxSeconds = 10.0
    /// Если за это время не записано ни байта, диск считаем не отвечающим
    private static let stallSeconds = 8.0

    /// Общее состояние между потоком ввода-вывода и контролёром (поток может зависнуть в системном вызове)
    private final class IOProbe {
        private let lock = NSLock()
        private var _done: Int64 = 0
        private var _finished = false
        private var _stop = false
        private var _abandoned = false
        private var _flushing = false
        private var _error: String?
        private var _start = 0.0
        private var _end = 0.0

        var done: Int64 { lock.lock(); defer { lock.unlock() }; return _done }
        var finished: Bool { lock.lock(); defer { lock.unlock() }; return _finished }
        var stopRequested: Bool { lock.lock(); defer { lock.unlock() }; return _stop }
        var abandoned: Bool { lock.lock(); defer { lock.unlock() }; return _abandoned }
        var flushing: Bool { lock.lock(); defer { lock.unlock() }; return _flushing }
        func setFlushing(_ v: Bool) { lock.lock(); _flushing = v; lock.unlock() }
        var error: String? { lock.lock(); defer { lock.unlock() }; return _error }
        func add(_ n: Int64) { lock.lock(); _done += n; lock.unlock() }
        func stop() { lock.lock(); _stop = true; lock.unlock() }
        func abandon() { lock.lock(); _stop = true; _abandoned = true; lock.unlock() }
        func fail(_ e: String) { lock.lock(); _error = e; lock.unlock() }
        func begin() { lock.lock(); _start = ProcessInfo.processInfo.systemUptime; lock.unlock() }
        func finish() { lock.lock(); _end = ProcessInfo.processInfo.systemUptime; _finished = true; lock.unlock() }
        func elapsed() -> Double {
            lock.lock(); defer { lock.unlock() }
            let e = _finished ? _end : ProcessInfo.processInfo.systemUptime
            return max(0.001, e - _start)
        }
    }

    private struct Outcome {
        var bytes: Int64
        var seconds: Double
        var stalled: Bool
        var cancelled: Bool
    }

    /// Последовательная запись всего файла мимо кэша системы, в конце сброс на носитель (F_FULLFSYNC).
    /// Время считается вместе со сбросом, поэтому буферы системы и самой флешки скорость не завышают.
    private static func writer(_ path: String, size: Int64, chunk: Int, data: [UInt8], probe: IOProbe) {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else {
            probe.fail(String(cString: strerror(errno)))
            probe.finish()
            return
        }
        // пишем мимо кэша системы, чтобы файл не остался в памяти и чтение потом шло с самого диска
        _ = fcntl(fd, F_NOCACHE, 1)
        probe.begin()
        var done: Int64 = 0
        while done < size && !probe.stopRequested {
            let n = Int(min(Int64(chunk), size - done))
            let w = data.withUnsafeBytes { write(fd, $0.baseAddress, n) }
            if w <= 0 { probe.fail(String(cString: strerror(errno))); break }
            done += Int64(w)
            probe.add(Int64(w))
        }
        if !probe.abandoned && probe.error == nil {
            probe.setFlushing(true)
            _ = fcntl(fd, F_FULLFSYNC)
            probe.setFlushing(false)
        }
        close(fd)
        if probe.abandoned { unlink(path) }
        probe.finish()
    }

    private static func reader(_ path: String, size: Int64, chunk: Int, probe: IOProbe) {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else {
            probe.fail(String(cString: strerror(errno)))
            probe.finish()
            return
        }
        // читаем напрямую с устройства, минуя кэш системы (аналог purge перед чтением в dd)
        _ = fcntl(fd, F_NOCACHE, 1)
        var buf = [UInt8](repeating: 0, count: chunk)
        probe.begin()
        var got: Int64 = 0
        while got < size && !probe.stopRequested {
            let r = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress, chunk) }
            if r < 0 { probe.fail(String(cString: strerror(errno))); break }
            if r == 0 { break }
            got += Int64(r)
            probe.add(Int64(r))
        }
        close(fd)
        probe.finish()
    }

    /// Следит за потоком ввода-вывода: обновляет экран, останавливает по времени, замечает зависание
    private func monitor(_ probe: IOProbe, size: Int64, base: Double, cap: Double?) -> Outcome {
        let t0 = ProcessInfo.processInfo.systemUptime
        var lastBytes: Int64 = 0
        var lastChange = t0
        var lastUI = t0
        var uiBytes: Int64 = 0
        var flushStart: Double?
        while true {
            usleep(100_000)
            let now = ProcessInfo.processInfo.systemUptime
            let b = probe.done
            if b != lastBytes { lastBytes = b; lastChange = now }
            if now - lastUI >= 0.25 {
                let live = Double(b - uiBytes) / 1_048_576 / (now - lastUI)
                let prog = base + max(Double(b) / Double(max(1, size)), cap.map { (now - t0) / $0 } ?? 0) * 0.5
                lastUI = now
                uiBytes = b
                DispatchQueue.main.async { self.liveMBps = live; self.progress = min(base + 0.5, prog) }
            }
            if probe.finished {
                return Outcome(bytes: probe.done, seconds: probe.elapsed(), stalled: false, cancelled: false)
            }
            if isCancelled {
                probe.abandon()
                return Outcome(bytes: probe.done, seconds: probe.elapsed(), stalled: false, cancelled: true)
            }
            // идёт сброс буфера диска на носитель — это не зависание, но ждём не бесконечно
            if probe.flushing {
                if flushStart == nil { flushStart = now }
                if now - (flushStart ?? now) > 900 {
                    probe.abandon()
                    return Outcome(bytes: probe.done, seconds: probe.elapsed(), stalled: true, cancelled: false)
                }
                lastChange = now
                continue
            }
            flushStart = nil
            if let cap = cap, now - t0 >= cap {
                probe.stop()
                let end = now + 4
                while !probe.finished && !probe.flushing && ProcessInfo.processInfo.systemUptime < end { usleep(50_000) }
                if probe.finished {
                    return Outcome(bytes: probe.done, seconds: probe.elapsed(), stalled: false, cancelled: false)
                }
                if probe.flushing { continue }
                probe.abandon()
                return Outcome(bytes: probe.done, seconds: probe.elapsed(), stalled: true, cancelled: false)
            }
            if now - lastChange >= SpeedModel.stallSeconds {
                probe.abandon()
                return Outcome(bytes: probe.done, seconds: probe.elapsed(), stalled: true, cancelled: false)
            }
        }
    }

    func start(_ d: FormatDrive) {
        guard !running else { return }
        lock.lock(); cancelFlag = false; lock.unlock()
        stage = .writing
        progress = 0
        liveMBps = 0
        writeMBps = nil
        readMBps = nil
        message = ""
        phase = T("Ищу том диска…")
        let want = Int64(sizeMB) * 1_048_576
        DispatchQueue.global(qos: .userInitiated).async {
            func fail(_ m: String) { DispatchQueue.main.async { self.message = m; self.stage = .failed; self.phase = "" } }
            func stopped() { DispatchQueue.main.async { self.message = T("Тест остановлен"); self.stage = .idle; self.phase = "" } }
            guard let vol = SpeedModel.mountPoint(of: d.id) else { fail(T("У диска нет подключённого тома — подключите его в Finder")); return }
            guard FileManager.default.isWritableFile(atPath: vol) else { fail(T("Том доступен только для чтения — тест записи невозможен")); return }
            self.setPhase(T("Проверяю свободное место…"))
            var sfs = statfs()
            var avail: Int64 = 0
            if statfs(vol, &sfs) == 0 { avail = Int64(sfs.f_bavail) * Int64(sfs.f_bsize) }
            let size = min(want, avail - 32 * 1_048_576)
            guard size >= 32 * 1_048_576 else { fail(T("Недостаточно свободного места для теста")); return }

            let base = vol + "/.pusk-speedtest-" + UUID().uuidString
            let path1 = base + "-a.tmp"
            let path2 = base + "-b.tmp"
            // удаляем временные файлы в отдельном потоке: если диск завис, тест от этого не зависнет
            func cleanup() { DispatchQueue.global(qos: .utility).async { unlink(path1); unlink(path2) } }

            let chunk = 2 * 1_048_576
            var data = [UInt8](repeating: 0, count: chunk)
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, chunk) }

            // --- запись
            self.setPhase(T("Идёт запись…"))
            let usedPath = path1
            let wProbe = IOProbe()
            Thread.detachNewThread { SpeedModel.writer(path1, size: size, chunk: chunk, data: data, probe: wProbe) }
            let wOut = self.monitor(wProbe, size: size, base: 0, cap: nil)
            if wOut.cancelled { cleanup(); stopped(); return }
            if wOut.bytes == 0 {
                cleanup()
                if let e = wProbe.error { fail(Tf("Ошибка во время теста: %@", e)) }
                else { fail(T("Диск не отвечает на запись. Возможно, он неисправен или защищён от записи.")) }
                return
            }
            let written = wOut.bytes
            let wSpeed = Double(written) / 1_048_576 / wOut.seconds
            DispatchQueue.main.async {
                self.writeMBps = wSpeed
                self.stage = .reading
                self.phase = T("Идёт чтение…")
                self.progress = 0.5
                self.liveMBps = 0
            }

            // --- чтение (в обход кэша)
            let rProbe = IOProbe()
            let readPath = usedPath
            Thread.detachNewThread { SpeedModel.reader(readPath, size: written, chunk: chunk, probe: rProbe) }
            let rOut = self.monitor(rProbe, size: written, base: 0.5, cap: SpeedModel.maxSeconds)
            cleanup()
            if rOut.cancelled { stopped(); return }
            if rOut.bytes == 0 {
                if let e = rProbe.error { fail(Tf("Ошибка во время теста: %@", e)) }
                else { fail(T("Диск не отвечает на чтение.")) }
                return
            }
            let rSpeed = Double(rOut.bytes) / 1_048_576 / rOut.seconds
            DispatchQueue.main.async {
                self.readMBps = rSpeed
                self.liveMBps = 0
                self.progress = 1
                self.phase = ""
                self.stage = .done
            }
        }
    }
}

struct SpeedPanel: View {
    @ObservedObject var model: FormatModel
    @ObservedObject var speed: SpeedModel
    let store: Store

    private func num(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "—" }

    private func stat(_ title: String, _ v: Double?) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(num(v)).font(.system(size: 28, weight: .semibold))
            Text(T("МБ/с")).font(.caption).foregroundColor(.secondary)
        }
        .frame(minWidth: 90)
    }

    private func compare(_ title: String, read: Bool) -> some View {
        let rows = speed.rows(read: read)
        let maxV = max(1, rows.map { $0.mbps }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.bold()).padding(.top, 4)
            ForEach(rows) { r in
                HStack(spacing: 8) {
                    Text(r.name).font(.caption).fontWeight(r.mine ? .semibold : .regular)
                        .frame(width: 200, alignment: .leading).lineLimit(1)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(r.mine ? Color.accentColor : Color.gray.opacity(0.4))
                            .frame(width: max(2, g.size.width * CGFloat((r.mbps / maxV).squareRoot())), height: 10)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: 12)
                    Text(num(r.mbps)).font(.caption).frame(width: 44, alignment: .trailing)
                }
            }
            if let name = speed.closest(read: read) {
                Text(Tf(read ? "По скорости чтения ближе всего к: %@" : "По скорости записи ближе всего к: %@", name))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if speed.detecting {
                Text(T("Определяю подключение…")).font(.caption).foregroundColor(.secondary)
            } else if speed.linkName.isEmpty {
                Text(model.selected.map { $0.bus.isEmpty ? T("Подключение определить не удалось") : Tf("Интерфейс: %@ (скорость подключения определить не удалось)", $0.bus) } ?? T("Подключение определить не удалось"))
                    .font(.caption).foregroundColor(.secondary)
            } else {
                Text(Tf("Подключение: %@", speed.linkName)).font(.callout)
                if let c = speed.linkCeiling {
                    Text(Tf("Практический предел подключения ≈ %@ МБ/с", "\(Int(c))")).font(.caption).foregroundColor(.secondary)
                }
            }
            HStack {
                Text(T("Объём теста")).font(.subheadline.bold())
                Picker("", selection: $speed.sizeMB) {
                    Text("64 " + T("МБ")).tag(64)
                    Text("256 " + T("МБ")).tag(256)
                    Text("512 " + T("МБ")).tag(512)
                    Text("1 " + T("ГБ")).tag(1024)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 300).disabled(speed.running)
                Spacer()
            }
            if speed.running {
                ProgressView(value: speed.progress)
                Text(speed.phase + (speed.liveMBps > 0 ? " " + num(speed.liveMBps) + " " + T("МБ/с") : ""))
                    .font(.callout).foregroundColor(.secondary)
            }
            if !speed.message.isEmpty {
                Text(speed.message).font(.caption).foregroundColor(.orange)
            }
            if speed.writeMBps != nil || speed.readMBps != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 28) {
                            stat(T("Запись"), speed.writeMBps)
                            stat(T("Чтение"), speed.readMBps)
                            Spacer()
                        }
                        if speed.writeMBps != nil {
                            Text(T("Скорость записи у флешек может заметно колебаться — для точности повторите тест."))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Text(T("Сравнение с типичными устройствами (приблизительные значения)"))
                            .font(.caption).foregroundColor(.secondary)
                        if speed.readMBps != nil { compare(T("Чтение"), read: true) }
                        if speed.writeMBps != nil { compare(T("Запись"), read: false) }
                        if let c = speed.linkCeiling, let x = speed.readMBps {
                            Text(Tf("Это %@ практического предела подключения", "\(Int(min(999, x / c * 100)))%"))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        if speed.linkMbit == 480 {
                            Text(T("Диск работает по USB 2.0. Если он умеет быстрее, проверьте кабель и порт."))
                                .font(.caption).foregroundColor(.orange)
                        }
                    }
                }
            } else {
                Text(T("Тест записывает и читает временный файл на диске (до выбранного объёма, но не дольше 10 секунд на каждую часть); файл удаляется."))
                    .font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                Button(T("Закрыть")) { store.fmt = nil }
                if speed.running {
                    Button(T("Остановить")) { speed.cancel() }
                } else {
                    Button(T("Запустить тест")) { if let d = model.selected { speed.start(d) } }.disabled(model.selected == nil)
                }
            }
        }
    }
}

struct FormatOverlay: View {
    @ObservedObject var model: FormatModel
    let store: Store

    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        ZStack {
            ToolScrim()
            VStack(spacing: 8) {
                ToolHeaderCard(symbol: "externaldrive.fill", title: T("Внешние диски"),
                               subtitle: model.tab == .speed
                               ? T("Измеряет последовательную скорость записи и чтения и сравнивает с типичными устройствами")
                               : model.tab == .info
                               ? T("Формат и всё, что известно о диске")
                               : T("Стирает диск и создаёт файловую систему, которую поймут любые устройства"))
                content.mZone()
            }
            .padding(10)
            .frame(width: 540, height: 640)
            .mDialog()
        }
        .onChange(of: model.selectedID) { _ in
            model.speed.reset()
            model.speed.detect(model.selected)
        }
        .onChange(of: model.tab) { t in
            if t == .speed { model.speed.detect(model.selected) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .pick: pick
        case .confirm: confirm
        case .working:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(T("Форматирую… Не отключайте флешку.")).foregroundColor(.secondary)
                Spacer()
            }
        case .done: done
        }
    }

    private var pick: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(T("Диск")).font(.subheadline.bold())
                Spacer()
                Button(T("Обновить")) { model.refresh() }
            }
            Group {
                if model.loading && model.drives.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }.frame(height: 46)
                } else if model.drives.isEmpty {
                    VStack(spacing: 4) {
                        Text(T("Нет подключённых внешних дисков")).foregroundColor(.secondary)
                        Text(T("Вставьте флешку и нажмите «Обновить»")).font(.caption).foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity).frame(height: 46)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.drives) { d in
                                HStack(spacing: 10) {
                                    Image(systemName: model.selectedID == d.id ? "largecircle.fill.circle" : "circle")
                                        .foregroundColor(.accentColor)
                                    Image(systemName: "externaldrive").foregroundColor(.secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(d.name).lineLimit(1)
                                        Text(subtitle(d)).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 6).padding(.horizontal, 8)
                                .hoverHighlight(6)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selectedID = d.id }
                            }
                        }
                    }
                    .frame(height: CGFloat(min(max(model.drives.count, 1), 2)) * 46)
                }
            }
            Picker("", selection: $model.tab) {
                Text(T("Форматирование")).tag(FormatModel.Tab.format)
                Text(T("Скорость")).tag(FormatModel.Tab.speed)
                Text(T("Сведения")).tag(FormatModel.Tab.info)
            }
            .pickerStyle(.segmented).labelsHidden()
            if model.tab == .speed {
                SpeedPanel(model: model, speed: model.speed, store: store)
            } else if model.tab == .info {
                DiskInfoPanel(model: model, store: store)
            } else {
            Text(T("Формат")).font(.subheadline.bold())
            Picker("", selection: $model.kind) {
                ForEach(FormatKind.allCases) { k in
                    Text(k == .fat32 ? k.title + " — " + T("по умолчанию") : k.title).tag(k)
                }
            }
            .pickerStyle(.menu).labelsHidden()
            Text(model.kind.note).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.kind.supportsMBR {
                Text(T("Схема разделов")).font(.subheadline.bold())
                Picker("", selection: $model.scheme) {
                    Text("MBR").tag("MBR")
                    Text("GPT").tag("GPT")
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(model.scheme == "MBR"
                     ? T("MBR — максимальная совместимость: камеры, ТВ, магнитолы, Windows")
                     : T("GPT — современная схема, понимают только компьютеры"))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(T("Имя")).font(.subheadline.bold())
            TextField("USB", text: $model.label).textFieldStyle(MFieldStyle())
            if let e = model.nameProblem ?? model.sizeProblem {
                Text(e).font(.caption).foregroundColor(.orange)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(T("Отмена")) { store.fmt = nil }
                Button(T("Стереть и отформатировать…")) { model.stage = .confirm }.disabled(!model.canFormat)
            }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func subtitle(_ d: FormatDrive) -> String {
        var parts = [fmt(d.size)]
        if !d.bus.isEmpty { parts.append(d.bus) }
        parts.append(d.id)
        if !d.fs.isEmpty { parts.append(Tf("Формат: %@", d.fs)) }
        var s = parts.joined(separator: " · ")
        if !d.volumes.isEmpty { s += " · " + Tf("Тома: %@", d.volumes.joined(separator: ", ")) }
        return s
    }

    private var confirm: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 38)).foregroundColor(.orange)
            if let d = model.selected {
                Text(Tf("Стереть «%@»?", d.name)).font(.title3.bold()).multilineTextAlignment(.center)
                Text(Tf("Все данные на этом диске (%@) будут безвозвратно удалены.", fmt(d.size)))
                    .multilineTextAlignment(.center)
            }
            Text(Tf("Будет создано: %@, схема %@, имя «%@».", model.kind.title, model.kind.supportsMBR ? model.scheme : "GPT", model.cleanLabel))
                .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
            HStack {
                Button(T("Нет, вернуться")) { model.stage = .pick }
                Button(T("Да, стереть")) { model.run() }.foregroundColor(.red)
            }
            Spacer()
        }
        .padding(24)
    }

    private var done: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: model.resultOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .font(.system(size: 40)).foregroundColor(model.resultOK ? .green : .red)
            if model.resultOK {
                Text(model.resultText).font(.title3.bold()).multilineTextAlignment(.center)
                Text(Tf("Формат: %@", model.resultFS)).foregroundColor(.secondary)
                if !model.ejectNote.isEmpty { Text(model.ejectNote).font(.callout).foregroundColor(.secondary) }
            } else {
                Text(T("Не удалось отформатировать")).font(.title3.bold())
                Text(model.resultText).font(.caption).foregroundColor(.secondary).padding(.horizontal, 20)
                    .multilineTextAlignment(.center)
            }
            HStack {
                if model.resultOK { Button(T("Извлечь")) { model.eject() } }
                Button(T("Ещё одну")) { model.again() }
                Button(T("Закрыть")) { store.fmt = nil }
            }
            .padding(.top, 6)
            Spacer()
        }
        .padding(20)
    }
}

// MARK: - Отдельные окна инструментов

private struct InToolWindowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var inToolWindow: Bool {
        get { self[InToolWindowKey.self] }
        set { self[InToolWindowKey.self] = newValue }
    }
}

/// Затемнение под окном-карточкой: в «Пуске» оно нужно, в отдельном окне — нет
struct ToolScrim: View {
    @Environment(\.inToolWindow) private var inWindow
    var body: some View {
        if inWindow {
            Color.clear
        } else {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
        }
    }
}

enum ToolKind: String {
    case clean, big, maint, fmt

    var title: String {
        switch self {
        case .clean: return T("Очистка мусора")
        case .big: return T("Большие и старые файлы")
        case .maint: return T("Обслуживание")
        case .fmt: return T("Внешние диски")
        }
    }
    var size: NSSize {
        switch self {
        case .fmt: return NSSize(width: 540, height: 640)
        default: return NSSize(width: 560, height: 440)
        }
    }
}

struct ToolWindowRoot: View {
    @ObservedObject var store: Store
    let kind: ToolKind

    private var gone: Bool {
        switch kind {
        case .clean: return store.clean == nil
        case .big: return store.big == nil
        case .maint: return store.maint == nil
        case .fmt: return store.fmt == nil
        }
    }

    var body: some View {
        ZStack {
            switch kind {
            case .clean: if let m = store.clean { CleanOverlay(model: m, store: store) }
            case .big: if let m = store.big { BigFilesOverlay(model: m, store: store) }
            case .maint: if let m = store.maint { MaintenanceOverlay(model: m, store: store) }
            case .fmt: if let m = store.fmt { FormatOverlay(model: m, store: store) }
            }
            if let pr = store.pwRequest, store.pwTool == kind { PasswordOverlay(request: pr, store: store) }
        }
        .environment(\.inToolWindow, true)
        .frame(minWidth: kind.size.width, maxWidth: kind.size.width,
               minHeight: kind == .clean ? 360 : kind.size.height, maxHeight: kind == .clean ? .infinity : kind.size.height)
        .id(store.language)
        .onChange(of: gone) { isGone in
            if isGone { ToolWindows.shared.close(kind) }
        }
    }
}

/// Инструменты открываются в своих окнах: «Пуск» их только запускает, дальше они живут независимо
final class ToolWindows: NSObject, NSWindowDelegate {
    static let shared = ToolWindows()
    private var windows: [ToolKind: NSWindow] = [:]
    private weak var store: Store?
    private var observing = false

    func show(_ kind: ToolKind, store: Store) {
        self.store = store
        let w: NSWindow
        if let existing = windows[kind] {
            w = existing
        } else {
            // окно очистки мусора можно растягивать по высоте (ширина фиксирована), размер запоминается
            w = NSWindow(contentRect: NSRect(origin: .zero, size: kind.size),
                         styleMask: kind == .clean ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable, .miniaturizable],
                         backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: ToolWindowRoot(store: store, kind: kind).mToolStyle())
            w.setContentSize(kind.size)
            w.delegate = self
            if kind == .clean {
                w.contentMinSize = NSSize(width: kind.size.width, height: 360)
                w.contentMaxSize = NSSize(width: kind.size.width, height: 4000)
                if !w.setFrameUsingName("ToolWindowClean") { w.center() }
                w.setFrameAutosaveName("ToolWindowClean")
            } else {
                w.center()
            }
            windows[kind] = w
            if !observing {
                observing = true
                NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
            }
        }
        w.title = kind.title
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func close(_ kind: ToolKind) { windows[kind]?.close() }

    func keyKind() -> ToolKind? {
        guard let kw = NSApp.keyWindow else { return nil }
        return windows.first { $0.value === kw }?.key
    }

    /// Esc закрывает окно инструмента, если оно ничего не делает прямо сейчас
    func handleEscape(_ w: NSWindow) -> Bool {
        guard let kind = windows.first(where: { $0.value === w })?.key, let st = store else { return false }
        if st.pwRequest != nil { return false }
        if isBusy(kind, st) { return true }
        w.close()
        return true
    }

    private func isBusy(_ kind: ToolKind, _ st: Store) -> Bool {
        switch kind {
        case .clean: return st.clean?.stage == .working
        case .big: return st.big?.stage == .working
        case .maint: return st.maint?.running == true
        case .fmt: return st.fmt?.stage == .working || st.fmt?.speed.running == true
        }
    }

    @objc private func languageChanged() {
        for (k, w) in windows { w.title = k.title }
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow,
              let kind = windows.first(where: { $0.value === w })?.key, let st = store else { return }
        if isBusy(kind, st) { return }   // операция продолжается; окно можно открыть снова
        switch kind {
        case .clean: st.clean = nil
        case .big: st.big = nil
        case .maint: st.maint = nil
        case .fmt: st.fmt = nil
        }
    }
}

// MARK: - Закрыть все программы

final class QuitAllModel: ObservableObject {
    struct Item: Identifiable {
        let app: NSRunningApplication
        let name: String
        let icon: NSImage
        var selected: Bool
        var id: pid_t { app.processIdentifier }
    }
    enum Stage { case review, working, done }

    private static let keepKey = "quitAll.keep"   // программы, которые пользователь снял с закрытия

    @Published var stage: Stage = .review
    @Published var items: [Item] = []
    @Published var closedCount = 0
    @Published var remaining: [String] = []

    var selectedCount: Int { items.filter { $0.selected }.count }

    init() {
        let keep = Set(UserDefaults.standard.stringArray(forKey: QuitAllModel.keepKey) ?? [])
        let me = Bundle.main.bundleIdentifier
        items = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated
                && $0.bundleIdentifier != me && $0.bundleIdentifier != "com.apple.finder" }
            .map { a in
                Item(app: a, name: a.localizedName ?? a.bundleIdentifier ?? "?",
                     icon: a.icon ?? NSImage(), selected: !keep.contains(a.bundleIdentifier ?? ""))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Вежливо просит выбранные программы завершиться: если есть несохранённое, они сами спросят
    func run() {
        let chosen = items.filter { $0.selected }
        guard !chosen.isEmpty else { return }
        var keep = Set(UserDefaults.standard.stringArray(forKey: QuitAllModel.keepKey) ?? [])
        for it in items {
            guard let bid = it.app.bundleIdentifier else { continue }
            if it.selected { keep.remove(bid) } else { keep.insert(bid) }
        }
        UserDefaults.standard.set(Array(keep), forKey: QuitAllModel.keepKey)
        stage = .working
        for it in chosen { it.app.terminate() }
        DispatchQueue.global(qos: .userInitiated).async {
            var waited = 0
            while waited < 50 && chosen.contains(where: { !$0.app.isTerminated }) {
                usleep(100_000); waited += 1
            }
            DispatchQueue.main.async {
                self.remaining = chosen.filter { !$0.app.isTerminated }.map { $0.name }
                self.closedCount = chosen.count - self.remaining.count
                self.stage = .done
            }
        }
    }
}

struct QuitAllOverlay: View {
    @ObservedObject var model: QuitAllModel
    let store: Store

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 8) {
                ToolHeaderCard(symbol: "xmark.circle.fill", title: T("Закрыть все программы"),
                               subtitle: T("Если в программе есть несохранённые данные, она сама спросит, что делать"))
                content.mZone()
            }
            .padding(10)
            .frame(width: 460, height: 440)
            .mDialog()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .review:
            if model.items.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Text(T("Других запущенных программ нет")).foregroundColor(.secondary)
                    Button(T("Закрыть")) { store.quitAll = nil }
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach($model.items) { $it in
                            HStack(spacing: 10) {
                                Toggle("", isOn: $it.selected).labelsHidden().toggleStyle(.checkbox)
                                Image(nsImage: it.icon).resizable().frame(width: 24, height: 24)
                                Text(it.name).lineLimit(1)
                                Spacer()
                            }
                            .padding(.vertical, 5).padding(.horizontal, 6)
                            .hoverHighlight(6)
                            .contentShape(Rectangle())
                            .onTapGesture { it.selected.toggle() }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 6)
                }
                Divider()
                HStack {
                    Text(Tf("Будет закрыто: %@", "\(model.selectedCount)")).font(.callout).foregroundColor(.secondary)
                    Spacer()
                    Button(T("Отмена")) { store.quitAll = nil }
                    Button(T("Закрыть программы")) { model.run() }.buttonStyle(MButtonStyle(prominent: true)).disabled(model.selectedCount == 0)
                }
                .padding(12)
            }
        case .working:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(T("Закрываю…")).foregroundColor(.secondary)
                Spacer()
            }
        case .done:
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: model.remaining.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 36))
                    .foregroundColor(model.remaining.isEmpty ? .green : .orange)
                Text(Tf("Закрыто: %@", "\(model.closedCount)")).font(.title3.bold())
                if !model.remaining.isEmpty {
                    Text(T("Эти программы ждут вашего ответа (например, сохранить документ):"))
                        .font(.callout).foregroundColor(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 24)
                    Text(model.remaining.joined(separator: ", "))
                        .font(.callout).multilineTextAlignment(.center).padding(.horizontal, 24)
                }
                Spacer()
                HStack { Spacer(); Button(T("Закрыть")) { store.quitAll = nil } }.padding(12)
            }
        }
    }
}

struct MaintenanceOverlay: View {
    @ObservedObject var model: MaintModel
    let store: Store

    var body: some View {
        ZStack {
            ToolScrim()
            VStack(spacing: 8) {
                ToolHeaderCard(symbol: "wrench.and.screwdriver.fill", title: T("Обслуживание"),
                               subtitle: T("Отметьте нужные задачи — каждая выполняется отдельно"))
                VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach($model.tasks) { $t in row($t); Divider() }
                    }
                    .padding(.horizontal, 14)
                }
                Divider()
                HStack {
                    Text(model.running ? model.note : Tf("Выбрано: %@", "\(model.selectedCount)"))
                        .font(.callout).foregroundColor(.secondary)
                    Spacer()
                    Button(T("Закрыть")) { store.maint = nil }.disabled(model.running)
                    Button(T("Выполнить")) { store.runMaint(model) }
                        .disabled(model.running || model.selectedCount == 0)
                }
                .padding(12)
                }
                .mZone()
            }
            .padding(10)
            .frame(width: 560, height: 440)
            .mDialog()
        }
    }

    private func row(_ t: Binding<MaintTask>) -> some View {
        let task = t.wrappedValue
        return HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: t.selected).labelsHidden().toggleStyle(.checkbox).disabled(model.running)
            Image(systemName: task.symbol).frame(width: 24).foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(task.title).font(.system(size: 13, weight: .medium))
                    if task.needsAdmin {
                        Image(systemName: "lock").font(.caption).foregroundColor(.secondary)
                            .help(T("Потребуется пароль администратора"))
                    }
                }
                Text(task.info).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(T("Команда:") + " " + task.command)
                    .font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                switch task.status {
                case .ok(let m): Text(m).font(.caption).foregroundColor(.green)
                case .failed(let m): Text(m).font(.caption).foregroundColor(.orange)
                default: EmptyView()
                }
            }
            Spacer(minLength: 8)
            switch task.status {
            case .running: ProgressView().controlSize(.small)
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundColor(.orange)
            case .idle: EmptyView()
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
        .hoverHighlight(6)
        .contentShape(Rectangle())
        .onTapGesture { if !model.running { t.wrappedValue.selected.toggle() } }
    }
}

// MARK: - Большие и старые файлы

struct BigFile: Identifiable {
    let id = UUID()
    let url: URL
    let size: Int64
    let date: Date          // когда последний раз открывали или меняли
    var selected = false
}

final class BigFilesModel: ObservableObject {
    enum Stage { case scanning, review, confirm, working, done }
    @Published var stage: Stage = .scanning
    @Published var items: [BigFile] = []
    @Published var scanText = ""
    @Published var minMB = 100
    @Published var ageDays = 0
    @Published var sortBySize = true
    @Published var trashedCount = 0
    @Published var trashedSize: Int64 = 0
    @Published var failed: [String] = []

    static var sizeOptions: [(String, Int)] { [(T("100 МБ"), 100), (T("500 МБ"), 500), (T("1 ГБ"), 1024), (T("5 ГБ"), 5120)] }
    static var ageOptions: [(String, Int)] { [(T("любое время"), 0), (T("3 месяца"), 90), (T("6 месяцев"), 180), (T("1 год"), 365)] }

    var visible: [BigFile] {
        let minBytes = Int64(minMB) * 1_048_576
        let cutoff: Date? = ageDays > 0 ? Date().addingTimeInterval(-Double(ageDays) * 86_400) : nil
        var r = items.filter { f in
            f.size >= minBytes && (cutoff == nil || f.date < cutoff!)
        }
        if !sortBySize { r.sort { $0.date < $1.date } }
        return r
    }
    var selectedVisible: [BigFile] { visible.filter { $0.selected } }
    var selectedSize: Int64 { selectedVisible.reduce(0) { $0 + $1.size } }

    func setSelected(_ id: UUID, _ on: Bool) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].selected = on }
    }
}

enum BigFiles {
    /// Ищем в домашней папке (кроме Библиотеки) файлы от 50 МБ; фильтры по размеру и возрасту применяются потом
    static func scan(progress: @escaping (String) -> Void) -> [BigFile] {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .totalFileAllocatedSizeKey,
                                      .fileAllocatedSizeKey, .contentAccessDateKey, .contentModificationDateKey]
        guard let en = fm.enumerator(at: home, includingPropertiesForKeys: keys,
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                     errorHandler: { _, _ in true }) else { return [] }
        let minSize: Int64 = 50 * 1_048_576
        var out: [BigFile] = []
        var counter = 0
        for case let u as URL in en {
            let name = u.lastPathComponent
            if (name == "Library" && u.deletingLastPathComponent().path == home.path) || name == "node_modules" {
                en.skipDescendants()
                continue
            }
            counter += 1
            if counter % 1500 == 0 { progress(u.deletingLastPathComponent().path.replacingOccurrences(of: home.path, with: "~")) }
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
            let date = [v.contentAccessDate, v.contentModificationDate].compactMap { $0 }.max() ?? .distantPast
            if v.isPackage == true {
                if u.pathExtension.lowercased() == "app" { continue }
                let size = Uninstaller.size(of: u)
                if size >= minSize { out.append(BigFile(url: u, size: size, date: date)) }
                continue
            }
            guard v.isRegularFile == true else { continue }
            let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            if size >= minSize { out.append(BigFile(url: u, size: size, date: date)) }
        }
        out.sort { $0.size > $1.size }
        return Array(out.prefix(1000))
    }
}

struct BigFilesOverlay: View {
    @ObservedObject var model: BigFilesModel
    let store: Store

    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
    private func shortDir(_ u: URL) -> String {
        u.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    var body: some View {
        ZStack {
            ToolScrim()
            VStack(spacing: 8) {
                ToolHeaderCard(symbol: "archivebox", title: T("Большие и старые файлы"), subtitle: T("Домашняя папка, кроме Библиотеки"))
                content.mZone()
            }
            .padding(10)
            .frame(width: 560, height: 440)
            .mDialog()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .scanning:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(T("Ищу большие файлы…")).foregroundColor(.secondary)
                Text(model.scanText).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 24)
                Spacer()
                HStack { Spacer(); Button(T("Отмена")) { store.big = nil } }.padding(12)
            }
        case .review: review
        case .confirm: confirm
        case .working:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(T("Перемещаю в Корзину…")).foregroundColor(.secondary)
                Spacer()
            }
        case .done: done
        }
    }

    private var filters: some View {
        HStack(spacing: 6) {
            Text(T("Размер от")).font(.caption).foregroundColor(.secondary)
            Picker("", selection: $model.minMB) {
                ForEach(BigFilesModel.sizeOptions, id: \.1) { Text($0.0).tag($0.1) }
            }
            .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
            Text(T("Не открывались")).font(.caption).foregroundColor(.secondary)
            Picker("", selection: $model.ageDays) {
                ForEach(BigFilesModel.ageOptions, id: \.1) { Text($0.0).tag($0.1) }
            }
            .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
            Spacer()
            Picker("", selection: $model.sortBySize) {
                Text(T("По размеру")).tag(true)
                Text(T("Сначала старые")).tag(false)
            }
            .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private var review: some View {
        VStack(spacing: 0) {
            filters
            Divider()
            let list = model.visible
            if list.isEmpty {
                Spacer()
                Text(T("Ничего не найдено по этим условиям")).foregroundColor(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(list) { f in row(f); Divider() }
                    }
                    .padding(.horizontal, 14)
                }
            }
            Divider()
            HStack {
                Text(Tf("Выбрано: %@ · %@", "\(model.selectedVisible.count)", "\(fmt(model.selectedSize))")).font(.callout)
                Spacer()
                Button(T("Закрыть")) { store.big = nil }
                Button(T("В Корзину…")) { model.stage = .confirm }.disabled(model.selectedVisible.isEmpty)
            }
            .padding(12)
        }
    }

    private func row(_ f: BigFile) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { f.selected }, set: { model.setSelected(f.id, $0) }))
                .labelsHidden().toggleStyle(.checkbox)
            Image(nsImage: NSWorkspace.shared.icon(forFile: f.url.path)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(f.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(shortDir(f.url)).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(fmt(f.size)).font(.callout)
                Text(f.date, style: .date).font(.caption).foregroundColor(.secondary)
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([f.url])
            } label: {
                Image(systemName: "magnifyingglass.circle").foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help(T("Показать в Finder"))
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .hoverHighlight(6)
        .contentShape(Rectangle())
        .onTapGesture { model.setSelected(f.id, !f.selected) }
    }

    private var confirm: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 36)).foregroundColor(.orange)
            Text(T("Вы уверены?")).font(.title3.bold())
            Text(Tf("В Корзину будет перемещено файлов: %@ (%@).\nВернуть их можно из Корзины, пока вы её не очистили.", "\(model.selectedVisible.count)", "\(fmt(model.selectedSize))"))
                .multilineTextAlignment(.center).foregroundColor(.secondary).padding(.horizontal, 24)
            Spacer()
            HStack {
                Button(T("Нет, вернуться")) { model.stage = .review }
                Button(T("Да, в Корзину")) { store.performBig(model) }.foregroundColor(.red)
            }
            .padding(.bottom, 16)
        }
    }

    private var done: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: model.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 36))
                .foregroundColor(model.failed.isEmpty ? .green : .orange)
            Text(Tf("Перемещено в Корзину: %@ (%@)", "\(model.trashedCount)", "\(fmt(model.trashedSize))")).font(.title3.bold())
            if !model.failed.isEmpty {
                Text(Tf("Не удалось переместить (%@):", "\(model.failed.count)")).font(.caption).foregroundColor(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.failed, id: \.self) { p in
                            Text(p.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .frame(maxHeight: 80)
            }
            Spacer()
            Button(T("Закрыть")) { store.big = nil }.padding(.bottom, 16)
        }
    }
}

// MARK: - Интерфейс

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Зона, за которую можно перетаскивать окно без рамки
/// Запоминает рамку вью в координатах окна (для проверки, куда кликнули)
final class FrameBox { var r = CGRect.zero }

/// Перетаскивание внутри «Пуска»: данные видны только самому «Пуску». Если отпустить значок в Finder, на рабочем столе
/// или в другой программе, ничего не создаётся (раньше там появлялся файл-вырезка с текстом).
func internalDragProvider(_ text: String) -> NSItemProvider {
    let p = NSItemProvider()
    p.registerObject(text as NSString, visibility: .ownProcess)
    return p
}
struct FrameReader: View {
    let box: FrameBox
    var body: some View {
        GeometryReader { g -> Color in
            box.r = g.frame(in: .global)
            return Color.clear
        }
    }
}

struct DragArea: NSViewRepresentable {
    final class V: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

/// Полоса сверху окна с «ручкой»: за неё окно двигается
struct DragBar: View {
    var body: some View {
        ZStack {
            DragArea()
            Capsule().fill(Color.secondary.opacity(0.45))
                .frame(width: 44, height: 4)
                .allowsHitTesting(false)
        }
        .frame(height: 22)
        .help(T("Потяните, чтобы переместить окно"))
    }
}

/// Подсветка строки или значка при наведении мыши (как у значков приложений)
struct HoverHighlight: ViewModifier {
    var radius: CGFloat
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .background(RoundedRectangle(cornerRadius: radius)
                .fill(hover ? Color.primary.opacity(0.12) : Color.clear))
    }
}

extension View {
    func hoverHighlight(_ radius: CGFloat = 7) -> some View { modifier(HoverHighlight(radius: radius)) }
}

struct ToolRow: View {
    let title: String
    let symbol: String
    var open = false                 // раскрытая папка: заголовок выделен
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundColor(.accentColor)
            Text(title).fontWeight(open ? .bold : .regular)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.accentColor.opacity(0.25) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { action() }
    }
}

// MARK: - Быстрый ответ в поиске: калькулятор, единицы измерения, валюты

struct QuickItem {
    let expr: String      // что распознано
    let result: String    // как показать
    let copy: String      // что попадёт в буфер обмена
    var note: String? = nil
}

func copyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

/// Безопасный разбор арифметики (без NSExpression, который падает на неверном вводе)
private struct MathParser {
    let chars: [Character]
    var i = 0
    var sawOp = false
    var failed = false

    init(_ s: String) { chars = Array(s) }

    private func isDigit(_ c: Character) -> Bool { c >= "0" && c <= "9" }

    mutating func skipSpaces() { while i < chars.count, chars[i] == " " { i += 1 } }

    mutating func expression() -> Double {
        var v = term().0
        while true {
            skipSpaces()
            guard i < chars.count, chars[i] == "+" || chars[i] == "-" else { break }
            let op = chars[i]
            i += 1
            sawOp = true
            let (r0, pct) = term()
            let r = pct ? v * r0 : r0          // «8400 + 15%» — процент от 8400
            v = (op == "+") ? v + r : v - r
        }
        return v
    }

    mutating func term() -> (Double, Bool) {
        var (v, pct) = power()
        while true {
            skipSpaces()
            guard i < chars.count else { break }
            let c = chars[i]
            if c == "*" || c == "×" || c == "/" || c == "÷" {
                i += 1
                sawOp = true
                let (r, _) = power()
                if c == "/" || c == "÷" {
                    if r == 0 { failed = true; return (0, false) }
                    v /= r
                } else { v *= r }
                pct = false
            } else { break }
        }
        return (v, pct)
    }

    mutating func power() -> (Double, Bool) {
        let (b, pct) = unary()
        skipSpaces()
        if i < chars.count, chars[i] == "^" || (chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "*") {
            i += (chars[i] == "^") ? 1 : 2
            sawOp = true
            let (e, _) = power()
            return (pow(b, e), false)
        }
        return (b, pct)
    }

    mutating func unary() -> (Double, Bool) {
        skipSpaces()
        if i < chars.count, chars[i] == "-" { i += 1; let (v, p) = unary(); return (-v, p) }
        if i < chars.count, chars[i] == "+" { i += 1; return unary() }
        return primary()
    }

    mutating func primary() -> (Double, Bool) {
        skipSpaces()
        guard i < chars.count else { failed = true; return (0, false) }
        var v = 0.0
        let c = chars[i]
        if c == "(" {
            i += 1
            v = expression()
            skipSpaces()
            if i < chars.count, chars[i] == ")" { i += 1 } else { failed = true }
        } else if isDigit(c) || c == "." || c == "," {
            v = number()
        } else if c == "π" {
            i += 1
            v = Double.pi
        } else if c.isLetter {
            var w = ""
            while i < chars.count, chars[i].isLetter { w.append(chars[i]); i += 1 }
            switch w.lowercased() {
            case "pi":
                v = Double.pi
            case "sqrt", "корень":
                sawOp = true
                skipSpaces()
                guard i < chars.count, chars[i] == "(" else { failed = true; return (0, false) }
                i += 1
                let x = expression()
                skipSpaces()
                if i < chars.count, chars[i] == ")" { i += 1 } else { failed = true }
                if x < 0 { failed = true }
                v = x.squareRoot()
            default:
                failed = true
                return (0, false)
            }
        } else {
            failed = true
            return (0, false)
        }
        skipSpaces()
        if i < chars.count, chars[i] == "%" { i += 1; sawOp = true; return (v / 100, true) }
        return (v, false)
    }

    mutating func number() -> Double {
        var s = ""
        var sep = false
        while i < chars.count {
            let c = chars[i]
            if isDigit(c) {
                s.append(c)
                i += 1
            } else if (c == "." || c == ",") && !sep, i + 1 < chars.count, isDigit(chars[i + 1]) {
                s.append(".")
                sep = true
                i += 1
            } else { break }
        }
        guard let d = Double(s) else { failed = true; return 0 }
        return d
    }
}

enum QuickUnits {
    static let table: [String: Dimension] = {
        var t: [String: Dimension] = [:]
        func add(_ u: Dimension, _ names: [String]) { for n in names { t[n] = u } }
        // длина
        add(UnitLength.millimeters, ["мм", "mm", "миллиметр", "миллиметра", "миллиметров", "millimeter", "millimeters"])
        add(UnitLength.centimeters, ["см", "cm", "сантиметр", "сантиметра", "сантиметров", "centimeter", "centimeters"])
        add(UnitLength.meters, ["м", "m", "метр", "метра", "метров", "meter", "meters", "metre", "metres"])
        add(UnitLength.kilometers, ["км", "km", "километр", "километра", "километров", "kilometer", "kilometers"])
        add(UnitLength.inches, ["дюйм", "дюйма", "дюймов", "in", "inch", "inches"])
        add(UnitLength.feet, ["фут", "фута", "футов", "ft", "foot", "feet"])
        add(UnitLength.yards, ["ярд", "ярда", "ярдов", "yd", "yard", "yards"])
        add(UnitLength.miles, ["миля", "мили", "миль", "mi", "mile", "miles"])
        // масса
        add(UnitMass.milligrams, ["мг", "mg", "миллиграмм", "миллиграмма", "миллиграммов"])
        add(UnitMass.grams, ["г", "гр", "грамм", "грамма", "граммов", "g", "gram", "grams"])
        add(UnitMass.kilograms, ["кг", "kg", "килограмм", "килограмма", "килограммов", "kilogram", "kilograms"])
        add(UnitMass.metricTons, ["т", "тонна", "тонны", "тонн", "ton", "tons", "tonne", "tonnes"])
        add(UnitMass.pounds, ["фунт", "фунта", "фунтов", "lb", "lbs", "pound", "pounds"])
        add(UnitMass.ounces, ["унция", "унции", "унций", "oz", "ounce", "ounces"])
        // объём
        add(UnitVolume.milliliters, ["мл", "ml", "миллилитр", "миллилитра", "миллилитров"])
        add(UnitVolume.liters, ["л", "литр", "литра", "литров", "l", "liter", "liters", "litre", "litres"])
        add(UnitVolume.gallons, ["галлон", "галлона", "галлонов", "gal", "gallon", "gallons"])
        add(UnitVolume.pints, ["пинта", "пинты", "пинт", "pint", "pints"])
        // температура
        add(UnitTemperature.celsius, ["°c", "°с", "c", "цельсий", "цельсия", "градус цельсия", "градусов цельсия", "градуса цельсия"])
        add(UnitTemperature.fahrenheit, ["°f", "°ф", "f", "фаренгейт", "фаренгейта", "градус фаренгейта", "градусов фаренгейта", "градуса фаренгейта"])
        add(UnitTemperature.kelvin, ["k", "кельвин", "кельвина", "кельвинов"])
        // скорость
        add(UnitSpeed.kilometersPerHour, ["км/ч", "km/h", "kmh", "kph"])
        add(UnitSpeed.metersPerSecond, ["м/с", "m/s"])
        add(UnitSpeed.milesPerHour, ["миль/ч", "mph"])
        add(UnitSpeed.knots, ["узел", "узла", "узлов", "kn", "knot", "knots"])
        // время
        add(UnitDuration.seconds, ["с", "сек", "секунда", "секунды", "секунд", "s", "sec", "second", "seconds"])
        add(UnitDuration.minutes, ["мин", "минута", "минуты", "минут", "min", "minute", "minutes"])
        add(UnitDuration.hours, ["ч", "час", "часа", "часов", "h", "hr", "hour", "hours"])
        add(UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86400)),
            ["сут", "сутки", "суток", "день", "дня", "дней", "d", "day", "days"])
        add(UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604800)),
            ["нед", "неделя", "недели", "недель", "week", "weeks"])
        // данные
        add(UnitInformationStorage.bytes, ["байт", "байта", "байтов", "byte", "bytes"])
        add(UnitInformationStorage.kilobytes, ["кб", "kb", "килобайт", "килобайта", "килобайтов"])
        add(UnitInformationStorage.megabytes, ["мб", "mb", "мегабайт", "мегабайта", "мегабайтов"])
        add(UnitInformationStorage.gigabytes, ["гб", "gb", "гигабайт", "гигабайта", "гигабайтов"])
        add(UnitInformationStorage.terabytes, ["тб", "tb", "терабайт", "терабайта", "терабайтов"])
        add(UnitInformationStorage.kibibytes, ["kib", "кибибайт"])
        add(UnitInformationStorage.mebibytes, ["mib", "мебибайт"])
        add(UnitInformationStorage.gibibytes, ["gib", "гибибайт"])
        // площадь
        add(UnitArea.squareMeters, ["м2", "м²", "m2", "m²", "кв.м", "кв м"])
        add(UnitArea.squareKilometers, ["км2", "км²", "km2", "km²"])
        add(UnitArea.hectares, ["га", "гектар", "гектара", "гектаров", "ha", "hectare", "hectares"])
        add(UnitArea.acres, ["акр", "акра", "акров", "acre", "acres"])
        return t
    }()

    static func convert(_ v: Double, from: Dimension, to: Dimension) -> Double? {
        guard type(of: from) == type(of: to) else { return nil }
        let base = from.converter.baseUnitValue(fromValue: v)
        return to.converter.value(fromBaseUnitValue: base)
    }
}

/// Курсы валют: свежие берём из интернета (не чаще раза в час), без связи — последние сохранённые
final class Rates {
    static let shared = Rates()
    private(set) var rates: [String: Double] = [:]     // единиц валюты за 1 USD
    private(set) var date: Date?
    private var fetching = false
    private var waiters: [(Bool, Bool) -> Void] = []

    private init() {
        if let d = UserDefaults.standard.data(forKey: "pusk.rates"),
           let r = try? JSONDecoder().decode([String: Double].self, from: d) {
            rates = r
            date = UserDefaults.standard.object(forKey: "pusk.rates.date") as? Date
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(rates) { UserDefaults.standard.set(d, forKey: "pusk.rates") }
        UserDefaults.standard.set(date, forKey: "pusk.rates.date")
    }

    /// done(есть ли курсы, свежие ли они) вызывается на главном потоке
    func ensure(_ done: @escaping (Bool, Bool) -> Void) {
        if !rates.isEmpty, let d = date, Date().timeIntervalSince(d) < 3600 { done(true, true); return }
        waiters.append(done)
        if fetching { return }
        fetching = true
        fetch { newRates, newDate in
            DispatchQueue.main.async {
                self.fetching = false
                var fresh = false
                if let r = newRates, !r.isEmpty {
                    self.rates = r
                    self.date = newDate ?? Date()
                    self.save()
                    fresh = true
                }
                let has = !self.rates.isEmpty
                let ws = self.waiters
                self.waiters = []
                ws.forEach { $0(has, fresh) }
            }
        }
    }

    private func fetch(_ done: @escaping ([String: Double]?, Date?) -> Void) {
        func get(_ url: String, _ cb: @escaping (Data?) -> Void) {
            guard let u = URL(string: url) else { cb(nil); return }
            var req = URLRequest(url: u)
            req.timeoutInterval = 6
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                if let h = resp as? HTTPURLResponse, h.statusCode == 200 { cb(data) } else { cb(nil) }
            }.resume()
        }
        get("https://open.er-api.com/v6/latest/USD") { data in
            if let data = data,
               let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (j["result"] as? String) == "success",
               let r = j["rates"] as? [String: Any] {
                var out: [String: Double] = [:]
                for (k, v) in r { if let d = (v as? NSNumber)?.doubleValue, d > 0 { out[k] = d } }
                var date: Date? = nil
                if let t = (j["time_last_update_unix"] as? NSNumber)?.doubleValue { date = Date(timeIntervalSince1970: t) }
                if !out.isEmpty { done(out, date); return }
            }
            // запасной источник — Банк России (курсы к рублю)
            get("https://www.cbr-xml-daily.ru/daily_json.js") { data in
                guard let data = data,
                      let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let vals = j["Valute"] as? [String: Any] else { done(nil, nil); return }
                var rubPer: [String: Double] = ["RUB": 1]
                for (k, v) in vals {
                    if let o = v as? [String: Any],
                       let val = (o["Value"] as? NSNumber)?.doubleValue,
                       let nom = (o["Nominal"] as? NSNumber)?.doubleValue, nom > 0 { rubPer[k] = val / nom }
                }
                guard let usd = rubPer["USD"], usd > 0 else { done(nil, nil); return }
                var out: [String: Double] = [:]
                for (k, v) in rubPer where v > 0 { out[k] = usd / v }
                done(out, nil)
            }
        }
    }
}

struct CurrencyRequest {
    let value: Double
    let from: String
    let to: String
}

/// Опорная пара валют для конвертера в поиске (выбирается в настройках)
enum QuickCurrency {
    static let baseKey = "quick.base"
    static let altKey = "quick.alt"
    static var base: String { UserDefaults.standard.string(forKey: baseKey) ?? "RUB" }
    static var alt: String { UserDefaults.standard.string(forKey: altKey) ?? "USD" }
    static let choices = ["RUB", "USD", "EUR", "GBP", "CNY", "JPY", "TRY", "KZT", "UAH", "BYN", "CHF",
                          "AED", "THB", "INR", "KRW", "GEL", "AMD", "AZN", "UZS", "KGS", "PLN"]

    static func title(_ code: String) -> String {
        let n = Locale.current.localizedString(forCurrencyCode: code) ?? ""
        return n.isEmpty ? code : code + " — " + n
    }

    /// Во что переводить, если в запросе одна валюта без «в …»: в основную, а основную — во вторую
    static func target(for code: String) -> String {
        let b = base
        var a = alt
        if a == b { a = (b == "USD") ? "EUR" : "USD" }
        return code == b ? a : b
    }
}

enum QuickCalc {
    // MARK: форматирование

    static func format(_ v: Double, maxFrac: Int, minFrac: Int = 0, grouping: Bool = true) -> String {
        if v == 0 { return "0" }
        if abs(v) >= 1e15 || abs(v) < 1e-9 { return String(format: "%.6g", v) }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale.current
        f.usesGroupingSeparator = grouping
        f.maximumFractionDigits = maxFrac
        f.minimumFractionDigits = minFrac
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    private static func unitFrac(_ v: Double) -> Int { abs(v) >= 1000 ? 2 : (abs(v) >= 1 ? 4 : 6) }

    // MARK: разбор

    private static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    private static func number(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "."))
    }

    private static func token(_ s: String) -> String {
        var t = s.lowercased().trimmingCharacters(in: .whitespaces)
        while t.hasSuffix(".") { t.removeLast() }
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        return t
    }

    private static func calc(_ s: String, needOp: Bool) -> Double? {
        var p = MathParser(s)
        let v = p.expression()
        p.skipSpaces()
        guard !p.failed, p.i == p.chars.count, v.isFinite, !needOp || p.sawOp else { return nil }
        return v
    }

    private static let num = "([-+]?(?:\\d[\\d ]*(?:[.,]\\d+)?|[.,]\\d+))"

    /// «100 usd в rub» → (100, "usd", "rub"); «100 usd» → (100, "usd", nil); «$100» тоже понимаем
    private static func parseConversion(_ q: String) -> (Double, String, String?)? {
        var s = q
        if let m = match("^\\s*([$€£¥₽])\\s*" + num + "(.*)$", s) {
            s = m[2] + " " + m[1] + m[3]
        }
        if let m = match("^\\s*" + num + "\\s*([^\\d\\s=→\\-.,][^=→]*?)\\s+(?:в|во|to|in|into|->|=>|→|=)\\s+(.+?)\\s*$", s),
           let v = number(m[1]) {
            return (v, token(m[2]), token(m[3]))
        }
        if let m = match("^\\s*" + num + "\\s*([^\\d\\s=→\\-.,][^=→]*?)\\s*$", s), let v = number(m[1]) {
            return (v, token(m[2]), nil)
        }
        return nil
    }

    // MARK: ответы без сети: арифметика и единицы

    static func answer(_ q: String) -> QuickItem? {
        // даты и похожие записи не считаем
        if match("^\\d{1,4}[-./]\\d{1,2}[-./]\\d{1,4}$", q) != nil { return nil }

        // «15% от 8400»
        if let m = match("^\\s*(.+?)\\s*%\\s*(?:от|of)\\s+(.+?)\\s*$", q),
           let a = calc(m[1], needOp: false), let b = calc(m[2], needOp: false) {
            let r = a / 100 * b
            return QuickItem(expr: q, result: format(r, maxFrac: 10), copy: format(r, maxFrac: 10, grouping: false))
        }
        // арифметика
        if let r = calc(q, needOp: true) {
            return QuickItem(expr: q, result: format(r, maxFrac: 10), copy: format(r, maxFrac: 10, grouping: false))
        }
        // единицы измерения
        if let conv = parseConversion(q), let toTok = conv.2,
           let uf = QuickUnits.table[conv.1], let ut = QuickUnits.table[toTok],
           let r = QuickUnits.convert(conv.0, from: uf, to: ut) {
            let fr = unitFrac(r)
            return QuickItem(expr: format(conv.0, maxFrac: 6) + " " + conv.1 + " → " + toTok,
                             result: format(r, maxFrac: fr) + " " + toTok,
                             copy: format(r, maxFrac: fr, grouping: false))
        }
        return nil
    }

    // MARK: валюты

    private static let currencyAliases: [String: String] = {
        var t: [String: String] = [:]
        func add(_ code: String, _ names: [String]) { for n in names { t[n] = code } }
        add("USD", ["usd", "$", "доллар", "доллара", "долларов", "доллары", "доллар сша", "dollar", "dollars", "бакс", "баксов"])
        add("EUR", ["eur", "€", "евро", "euro", "euros"])
        add("RUB", ["rub", "₽", "руб", "рубль", "рубля", "рублей", "рубли", "ruble", "rubles"])
        add("GBP", ["gbp", "£", "фунт стерлингов", "фунта стерлингов", "фунтов стерлингов", "pound sterling"])
        add("CNY", ["cny", "rmb", "юань", "юаня", "юаней", "yuan"])
        add("JPY", ["jpy", "¥", "иена", "иены", "иен", "yen"])
        add("TRY", ["try", "лира", "лиры", "лир", "турецкая лира", "турецких лир"])
        add("KZT", ["kzt", "тенге"])
        add("UAH", ["uah", "гривна", "гривны", "гривен"])
        add("BYN", ["byn", "белорусский рубль", "белорусских рублей"])
        add("CHF", ["chf", "франк", "франка", "франков"])
        add("AED", ["aed", "дирхам", "дирхама", "дирхамов"])
        add("THB", ["thb", "бат", "бата", "батов"])
        add("INR", ["inr", "рупия", "рупии", "рупий"])
        add("KRW", ["krw", "вона", "воны", "вон"])
        add("GEL", ["gel", "лари"])
        add("AMD", ["amd", "драм", "драма", "драмов"])
        add("AZN", ["azn", "манат", "маната", "манатов"])
        add("UZS", ["uzs", "сум", "сума", "сумов"])
        add("KGS", ["kgs", "сом", "сома", "сомов"])
        add("PLN", ["pln", "злотый", "злотого", "злотых"])
        return t
    }()

    private static func currencyCode(_ tok: String) -> String? {
        if let c = currencyAliases[tok] { return c }
        if tok.count == 3, tok.allSatisfy({ $0 >= "a" && $0 <= "z" }) {
            let u = tok.uppercased()
            if Rates.shared.rates[u] != nil { return u }
        }
        return nil
    }

    /// Похоже ли на просьбу конвертировать валюту (курсы подтянутся отдельно)
    static func currencyRequest(_ q: String) -> CurrencyRequest? {
        guard let conv = parseConversion(q), QuickUnits.table[conv.1] == nil,
              let cf = currencyCode(conv.1) else { return nil }
        if let toTok = conv.2 {
            guard let ct = currencyCode(toTok) else { return nil }
            return CurrencyRequest(value: conv.0, from: cf, to: ct)
        }
        // «100 долларов» без «в …»: переводим в основную валюту из настроек (а основную — во вторую)
        return CurrencyRequest(value: conv.0, from: cf, to: QuickCurrency.target(for: cf))
    }

    static func currencyAnswer(_ r: CurrencyRequest, fresh: Bool) -> QuickItem? {
        let rates = Rates.shared.rates
        guard let rf = rates[r.from], let rt = rates[r.to], rf > 0 else { return nil }
        let out = r.value * rt / rf
        let frac = abs(out) < 1 ? 4 : 2
        var note: String? = nil
        if let d = Rates.shared.date {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            let ds = f.string(from: d)
            note = fresh ? Tf("Курс на %@", ds) : Tf("Нет связи — последний сохранённый курс на %@", ds)
        }
        return QuickItem(expr: format(r.value, maxFrac: 6) + " " + r.from + " → " + r.to,
                         result: format(out, maxFrac: frac, minFrac: 2) + " " + r.to,
                         copy: format(out, maxFrac: frac, minFrac: 2, grouping: false),
                         note: note)
    }
}

final class QuickAnswer: ObservableObject {
    @Published var item: QuickItem?
    private var gen = 0

    func update(_ raw: String) {
        gen += 1
        let g = gen
        let q = raw.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, q.count <= 80 else { item = nil; return }
        if let it = QuickCalc.answer(q) { item = it; return }
        if let cur = QuickCalc.currencyRequest(q) {
            item = nil
            Rates.shared.ensure { [weak self] has, fresh in
                guard let self = self, g == self.gen else { return }
                self.item = has ? QuickCalc.currencyAnswer(cur, fresh: fresh) : nil
            }
            return
        }
        item = nil
    }
}

struct QuickAnswerCard: View {
    let item: QuickItem
    let onCopied: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.expr).font(.callout).foregroundColor(.secondary).lineLimit(1)
                Text(item.result).font(.system(size: 28, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.5)
                if let n = item.note { Text(n).font(.caption).foregroundColor(.secondary) }
            }
            Spacer(minLength: 8)
            VStack(spacing: 2) {
                Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc").font(.system(size: 16))
                Text(copied ? T("Скопировано") : T("Копировать")).font(.caption)
            }
            .foregroundColor(copied ? .green : .secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.07)))
        .contentShape(Rectangle())
        .onTapGesture {
            copyToPasteboard(item.copy)
            copied = true
            onCopied()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        }
        .help(T("Нажмите, чтобы скопировать результат"))
    }
}

// MARK: - Поиск файлов и папок через системный Spotlight (как в Spotlight на iPhone)

struct FileHit: Identifiable {
    let id: String      // полный путь
    let name: String
    let dir: String
    let kind: String
    let byContent: Bool   // найден по тексту внутри файла, а не по имени
    let inCloud: Bool     // лежит в облаке и не скачан на этот Мак
    let icon: NSImage
    var used: Date? = nil // когда открывали последний раз (для вкладки «Недавние»)
}

final class FileSearch: ObservableObject {
    @Published var hits: [FileHit] = []
    private var mdq: NSMetadataQuery?
    private var pending: DispatchWorkItem?
    private var tokens: [NSObjectProtocol] = []

    /// Вызывается при каждом изменении строки поиска (с небольшой задержкой, чтобы не искать на каждую букву)
    func update(_ raw: String) {
        pending?.cancel()
        stop()
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { if !hits.isEmpty { hits = [] }; return }
        let w = DispatchWorkItem { [weak self] in self?.run(t) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    private func stop() {
        mdq?.stop()
        mdq = nil
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
    }

    /// Домашняя папка и подключённые внешние тома (системные папки и загрузочный том не ищем)
    static func scopes() -> [Any] {
        var r: [Any] = [NSMetadataQueryUserHomeScope]
        let keys: [URLResourceKey] = [.volumeIsInternalKey, .volumeIsLocalKey]
        for u in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
            guard u.path.hasPrefix("/Volumes/") else { continue }
            let v = try? u.resourceValues(forKeys: Set(keys))
            if v?.volumeIsInternal == true { continue }
            r.append(u.path)
        }
        // iCloud Drive и облачные папки (Dropbox, Google Drive…) лежат в ~/Library — добавляем явно
        let home = NSHomeDirectory()
        for sub in ["/Library/Mobile Documents/com~apple~CloudDocs", "/Library/CloudStorage"]
        where FileManager.default.fileExists(atPath: home + sub) { r.append(home + sub) }
        return r
    }

    private func run(_ t: String) {
        let q = NSMetadataQuery()
        // по имени и по тексту внутри файлов (то, что Spotlight проиндексировал)
        q.predicate = NSPredicate(format: "%K CONTAINS[cd] %@ OR %K CONTAINS[cd] %@",
                                  NSMetadataItemDisplayNameKey, t, "kMDItemTextContent", t)
        q.searchScopes = FileSearch.scopes()
        q.notificationBatchingInterval = 0.2
        for n in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            tokens.append(NotificationCenter.default.addObserver(forName: n, object: q, queue: .main) { [weak self, weak q] _ in
                guard let self = self, let q = q else { return }
                self.collect(q, t)
            })
        }
        mdq = q
        q.start()
    }

    static let skipPrefixes = ["/System/", "/Library/", "/private/", "/usr/", "/opt/", "/bin/", "/sbin/", "/cores/", "/Applications/"]

    static func skip(_ path: String, home: String) -> Bool {
        if path.hasSuffix(".app") || path.contains(".app/") { return true }    // приложения ищутся отдельно
        if skipPrefixes.contains(where: { path.hasPrefix($0) }) { return true }
        if path.hasPrefix(home + "/Library/") {
            // из Library нужны только iCloud Drive и облачные папки
            let ok = [home + "/Library/Mobile Documents/com~apple~CloudDocs/", home + "/Library/CloudStorage/"]
            if !ok.contains(where: { path.hasPrefix($0) }) { return true }
        }
        for c in path.split(separator: "/") where c == "node_modules" { return true }
        for c in path.split(separator: "/") where c.hasPrefix(".") && !(c.hasSuffix(".icloud")) { return true }
        return false
    }

    /// Файл числится в iCloud, но его содержимое ещё не скачано на этот Мак
    static func notDownloaded(_ path: String) -> Bool {
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        guard let st = v?.ubiquitousItemDownloadingStatus else { return false }
        return st != .current
    }

    private func collect(_ q: NSMetadataQuery, _ t: String) {
        q.disableUpdates()
        defer { q.enableUpdates() }
        let home = NSHomeDirectory()
        let lower = t.lowercased()
        var seen = Set<String>()
        var items: [(path: String, name: String, type: String, used: Date, placeholder: Bool)] = []
        for i in 0..<min(q.resultCount, 5000) {
            guard let it = q.result(at: i) as? NSMetadataItem,
                  var path = it.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if FileSearch.skip(path, home: home) { continue }
            // старый вид незагруженного файла iCloud: «.Имя.icloud» — показываем настоящее имя
            var placeholder = false
            let last = (path as NSString).lastPathComponent
            if last.hasPrefix(".") && last.hasSuffix(".icloud") && last.count > 8 {
                path = (path as NSString).deletingLastPathComponent + "/" + String(last.dropFirst().dropLast(7))
                placeholder = true
            }
            if !seen.insert(path).inserted { continue }
            let name = placeholder ? (path as NSString).lastPathComponent
                : ((it.value(forAttribute: NSMetadataItemDisplayNameKey) as? String) ?? (path as NSString).lastPathComponent)
            let type = (it.value(forAttribute: NSMetadataItemContentTypeKey) as? String) ?? ""
            let used = (it.value(forAttribute: "kMDItemLastUsedDate") as? Date)
                ?? (it.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date) ?? .distantPast
            items.append((path, name, type, used, placeholder))
        }
        // порядок: имя начинается с запроса → имя содержит запрос → найдено только в тексте; внутри группы — недавние выше
        func group(_ n: String) -> Int {
            let l = n.lowercased()
            return l.hasPrefix(lower) ? 0 : (l.contains(lower) ? 1 : 2)
        }
        items.sort {
            let a = group($0.name), b = group($1.name)
            if a != b { return a < b }
            return $0.used > $1.used
        }
        hits = items.prefix(40).map { i in
            FileHit(id: i.path, name: i.name,
                    dir: ((i.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath,
                    kind: UTType(i.type)?.localizedDescription ?? "",
                    byContent: group(i.name) == 2,
                    inCloud: i.placeholder || FileSearch.notDownloaded(i.path),
                    icon: NSWorkspace.shared.icon(forFile: i.path))
        }
    }
}

/// Вкладка «Недавние»: 100 последних документов, открытых на этом Маке любой программой.
/// Берётся из Spotlight (дата последнего открытия), как в «Недавних» Finder; для Рабочего стола, Документов и Загрузок нужен полный доступ к диску.
final class RecentDocs: ObservableObject {
    /// сколько документов показывать (выбирается на самой вкладке)
    static var limit: Int {
        let v = UserDefaults.standard.integer(forKey: "recent.limit")
        return v > 0 ? v : 100
    }

    /// Раздел списка по дате: Сегодня / Вчера / На этой неделе / Раньше
    static func section(_ d: Date?) -> Int {
        guard let d = d else { return 3 }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return 0 }
        if cal.isDateInYesterday(d) { return 1 }
        if d > Date().addingTimeInterval(-7 * 86400) { return 2 }
        return 3
    }
    static func sectionTitle(_ i: Int) -> String {
        [T("Сегодня"), T("Вчера"), T("На этой неделе"), T("Раньше")][i]
    }
    @Published var hits: [FileHit] = []
    @Published var loaded = false
    private var mdq: NSMetadataQuery?
    private var token: NSObjectProtocol?

    func refresh() {
        stop()
        let q = NSMetadataQuery()
        let since = Date().addingTimeInterval(-180 * 86400)
        q.predicate = NSPredicate(format: "%K > %@", NSMetadataItemLastUsedDateKey, since as NSDate)
        q.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        q.searchScopes = FileSearch.scopes()
        token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self, weak q] _ in
            guard let self = self, let q = q else { return }
            self.collect(q)
            self.stop()
        }
        mdq = q
        q.start()
    }

    private func stop() {
        mdq?.stop()
        mdq = nil
        if let t = token { NotificationCenter.default.removeObserver(t); token = nil }
    }

    private func collect(_ q: NSMetadataQuery) {
        q.disableUpdates()
        defer { q.enableUpdates() }
        let home = NSHomeDirectory()
        var seen = Set<String>()
        var out: [FileHit] = []
        for i in 0..<min(q.resultCount, 8000) {
            if out.count >= RecentDocs.limit { break }
            guard let it = q.result(at: i) as? NSMetadataItem,
                  var path = it.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { continue }
            if FileSearch.skip(path, home: home) { continue }
            var placeholder = false
            let last = (path as NSString).lastPathComponent
            if last.hasPrefix(".") && last.hasSuffix(".icloud") && last.count > 8 {
                path = (path as NSString).deletingLastPathComponent + "/" + String(last.dropFirst().dropLast(7))
                placeholder = true
            }
            if !seen.insert(path).inserted { continue }
            if !placeholder && !FileManager.default.fileExists(atPath: path) { continue }   // файл уже удалён
            let type = (it.value(forAttribute: NSMetadataItemContentTypeKey) as? String) ?? ""
            if let ut = UTType(type), ut.conforms(to: .folder) || ut.conforms(to: .application) { continue }
            let name = placeholder ? (path as NSString).lastPathComponent
                : ((it.value(forAttribute: NSMetadataItemDisplayNameKey) as? String) ?? (path as NSString).lastPathComponent)
            out.append(FileHit(id: path, name: name,
                               dir: ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath,
                               kind: UTType(type)?.localizedDescription ?? "",
                               byContent: false,
                               inCloud: placeholder || FileSearch.notDownloaded(path),
                               icon: NSWorkspace.shared.icon(forFile: path),
                               used: it.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date))
        }
        hits = out
        loaded = true
    }

    /// «2 ч. назад», «вчера»… на языке интерфейса Пуска
    static func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Loc.english ? "en" : "ru")
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
}

/// Строка стикера в результатах поиска: цвет, строка с найденным текстом, приклеен или нет; клик открывает инструмент «Стикеры» на нём
struct StickerSearchRow: View {
    let sticker: Sticker
    let query: String
    let onOpen: () -> Void
    @State private var hover = false

    private var matched: String {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return sticker.items.first { $0.text.lowercased().contains(q) }?.text ?? sticker.title
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3).fill(StickerPalette.paperColor(sticker.color))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.15)))
                    .frame(width: 22, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(matched).font(.system(size: 13)).lineLimit(1)
                    Text(StickerPalette.name(sticker.color)).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let at = sticker.remindAt {
                    Label(at.formatted(date: .abbreviated, time: .shortened), systemImage: "bell")
                        .font(.caption).foregroundColor(sticker.alertActive ? .red : .secondary).lineLimit(1)
                }
                Label(sticker.onScreen ? T("Приклеен") : T("Не приклеен"), systemImage: sticker.onScreen ? "pin.fill" : "pin.slash")
                    .font(.caption).foregroundColor(sticker.onScreen ? .accentColor : .secondary).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.secondary.opacity(0.15) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(T("Открыть в инструменте «Стикеры»"))
    }
}

struct FileRow: View {
    let hit: FileHit
    let onOpen: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: hit.icon).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(hit.name).font(.system(size: 13)).lineLimit(1)
                Text(hit.dir).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            if hit.inCloud {
                Image(systemName: "icloud").font(.caption).foregroundColor(.secondary)
                    .help(T("Лежит в iCloud, не скачан на этот Мак — откроется после загрузки"))
            }
            if hit.byContent {
                Text(T("в тексте")).font(.caption).foregroundColor(.accentColor).lineLimit(1)
            }
            if let d = hit.used {
                Text(RecentDocs.relative(d)).font(.caption).foregroundColor(.secondary).lineLimit(1)
                    .help(DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .short))
            }
            Text(hit.kind).font(.caption).foregroundColor(.secondary).lineLimit(1)
            // справа: показать файл в Finder (появляется при наведении)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: hit.id)])
            } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help(T("Показать в Finder"))
            .opacity(hover ? 1 : 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.primary.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { onOpen() }
        // перетаскивание файла из результатов поиска в любое приложение или в Finder: уходит копия, оригинал остаётся на месте
        .onDrag { makeFileDragProvider(URL(fileURLWithPath: hit.id)) }
        .contextMenu {
            Button(T("Показать в Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: hit.id)])
            }
            Button(T("Копировать файл")) {
                // как ⌘C в Finder: потом ⌘V вставит копию файла куда угодно
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([URL(fileURLWithPath: hit.id) as NSURL])
            }
            Button(T("Копировать путь")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hit.id, forType: .string)
            }
        }
    }
}

struct AppCell: View {
    let app: AppItem
    let icon: NSImage
    let onOpen: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: icon).resizable().frame(width: 52, height: 52)
            Text(app.name)
                .font(.system(size: 12))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 32, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.primary.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { onOpen() }
    }
}

struct LinkCell: View {
    let link: WebLink
    let icon: NSImage?
    var custom = false
    let onOpen: () -> Void
    @State private var hover = false

    private static let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green, .red]
    private var color: Color {
        let n = link.title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return LinkCell.palette[n % LinkCell.palette.count]
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if custom, let icon = icon {
                    // своя иконка из банка или с диска — на всю плитку, без белой подложки
                    Image(nsImage: icon).resizable().interpolation(.high).scaledToFill()
                } else if let icon = icon {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white)
                    Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                        .padding(icon.size.width >= 100 ? 4 : 11)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.softGradient())
                    Text(String(link.title.prefix(1)).uppercased())
                        .font(.system(size: 24, weight: .semibold)).foregroundColor(.white)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(icon == nil ? 0 : 0.12), lineWidth: 1))
            Text(link.title)
                .font(.system(size: 12))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 32, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.primary.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { onOpen() }
        .help(link.url)
    }
}

extension Color {
    func softGradient() -> LinearGradient {
        LinearGradient(colors: [self.opacity(0.85), self], startPoint: .top, endPoint: .bottom)
    }
}

struct AddLinkCell: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                Image(systemName: "plus").font(.system(size: 20)).foregroundColor(.secondary)
            }
            .frame(width: 52, height: 52)
            Text(T("Добавить сайт"))
                .font(.system(size: 12)).foregroundColor(.secondary)
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 32, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.primary.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { action() }
    }
}

struct FolderCell: View {
    let folder: WebFolder
    let previews: [(WebLink, NSImage?)]
    let onOpen: () -> Void
    let onDropLink: ([NSItemProvider]) -> Bool
    @State private var hover = false
    @State private var targeted = false

    private func mini(_ l: WebLink, _ icon: NSImage?) -> some View {
        ZStack {
            if let icon = icon {
                RoundedRectangle(cornerRadius: 4).fill(Color.white)
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit().padding(2)
            } else {
                RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.7))
                Text(String(l.title.prefix(1)).uppercased()).font(.system(size: 9, weight: .bold)).foregroundColor(.white)
            }
        }
        .frame(width: 20, height: 20)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(targeted ? 0.22 : 0.10))
                if previews.isEmpty {
                    Image(systemName: "folder").font(.system(size: 22)).foregroundColor(.secondary)
                } else {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            if previews.indices.contains(0) { mini(previews[0].0, previews[0].1) } else { Color.clear.frame(width: 20, height: 20) }
                            if previews.indices.contains(1) { mini(previews[1].0, previews[1].1) } else { Color.clear.frame(width: 20, height: 20) }
                        }
                        HStack(spacing: 4) {
                            if previews.indices.contains(2) { mini(previews[2].0, previews[2].1) } else { Color.clear.frame(width: 20, height: 20) }
                            if previews.indices.contains(3) { mini(previews[3].0, previews[3].1) } else { Color.clear.frame(width: 20, height: 20) }
                        }
                    }
                }
            }
            .frame(width: 52, height: 52)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.accentColor, lineWidth: targeted ? 2 : 0))
            Text(folder.title)
                .font(.system(size: 12))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 32, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.primary.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { onOpen() }
        .onDrop(of: [UTType.plainText], isTargeted: $targeted) { providers in onDropLink(providers) }
    }
}

struct AddFolderCell: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                Image(systemName: "folder.badge.plus").font(.system(size: 20)).foregroundColor(.secondary)
            }
            .frame(width: 52, height: 52)
            Text(T("Новая папка"))
                .font(.system(size: 12)).foregroundColor(.secondary)
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 32, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.primary.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { action() }
    }
}

struct FolderEditorOverlay: View {
    let draft: FolderDraft
    let store: Store
    @State private var title: String

    init(draft: FolderDraft, store: Store) {
        self.draft = draft
        self.store = store
        _title = State(initialValue: draft.title)
    }

    private var valid: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 12) {
                Text(draft.id == nil ? T("Новая папка") : T("Переименовать папку")).font(.headline)
                TextField(T("Название"), text: $title)
                    .textFieldStyle(MFieldStyle())
                    .onSubmit { save() }
                HStack {
                    Button(T("Отмена")) { store.folderDraft = nil }
                    Button(T("Сохранить")) { save() }.buttonStyle(MButtonStyle(prominent: true)).disabled(!valid)
                }
            }
            .padding(20)
            .frame(width: 320)
            .mDialog()
        }
    }

    private func save() {
        guard valid else { return }
        store.saveFolder(FolderDraft(id: draft.id, title: title))
        store.folderDraft = nil
    }
}

/// Окно выбора значка и цвета своей категории
struct CategoryStyleOverlay: View {
    let name: String
    let store: Store
    @State private var st: CatStyle

    init(name: String, store: Store) {
        self.name = name
        self.store = store
        _st = State(initialValue: store.catStyles[name] ?? CatStyle(symbol: "folder.fill", color: 0))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 12) {
                Text(T("Значок и цвет")).font(.headline)
                HStack(spacing: 8) {
                    CategoryIconView(name: name, colored: true, style: st)
                    Text(name).lineLimit(1)
                }
                Text(T("Значок")).font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 6), count: 7), spacing: 6) {
                    ForEach(categorySymbols, id: \.self) { sym in
                        Image(systemName: sym).font(.system(size: 14))
                            .frame(width: 34, height: 30)
                            .background(RoundedRectangle(cornerRadius: 7).fill(st.symbol == sym ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.06)))
                            .contentShape(Rectangle())
                            .onTapGesture { st.symbol = sym }
                    }
                }
                Text(T("Цвет")).font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                    ForEach(0..<categoryPalette.count, id: \.self) { i in
                        Circle().fill(categoryPalette[i]).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.primary, lineWidth: st.color == i ? 2 : 0).padding(-3))
                            .contentShape(Circle())
                            .onTapGesture { st.color = i }
                    }
                }
                HStack {
                    Button(T("Отмена")) { store.styleEditing = nil }
                    Button(T("Сохранить")) { store.setCatStyle(name, st); store.styleEditing = nil }.buttonStyle(MButtonStyle(prominent: true))
                }
            }
            .padding(20)
            .frame(width: 320)
            .mDialog()
        }
    }
}

/// Окно добавления и правки ссылки (внутри окна «Пуск», без системных листов)
struct LinkEditorOverlay: View {
    let draft: LinkDraft
    let store: Store
    @State private var title: String
    @State private var url: String
    @State private var showError = false

    init(draft: LinkDraft, store: Store) {
        self.draft = draft
        self.store = store
        _title = State(initialValue: draft.title)
        _url = State(initialValue: draft.url)
    }

    private var valid: Bool { Store.normalizedURL(url) != nil }

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { }
            VStack(spacing: 12) {
                Text(draft.id == nil ? T("Новый сайт") : T("Изменить сайт")).font(.headline)
                TextField(T("Название"), text: $title).textFieldStyle(MFieldStyle())
                TextField(T("Адрес"), text: $url)
                    .textFieldStyle(MFieldStyle())
                    .onSubmit { save() }
                if showError && !valid {
                    Text(T("Некорректный адрес")).font(.caption).foregroundColor(.orange)
                }
                HStack {
                    Button(T("Отмена")) { store.linkDraft = nil }
                    Button(T("Сохранить")) { save() }.buttonStyle(MButtonStyle(prominent: true)).disabled(url.isEmpty)
                }
            }
            .padding(20)
            .frame(width: 340)
            .mDialog()
        }
    }

    private func save() {
        guard valid else { showError = true; return }
        store.saveLink(LinkDraft(id: draft.id, title: title, url: url))
        store.linkDraft = nil
    }
}

/// Настройки «Пуска»: язык, горячие клавиши, жест, функции «Свернуть всё» и запуск (всё, что раньше было в меню строки меню)
enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0"
    }
    static var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© 2026 Andy Khristoforov"
    }
}

struct SettingsView: View {
    let store: Store
    @ObservedObject var mc: MinimizeController
    let resetPlacement: () -> Void
    @State private var confirmReset = false
    private func scrollTo(_ proxy: ScrollViewProxy, _ id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation { proxy.scrollTo(id, anchor: .bottom) }
        }
    }
    @AppStorage("ui.coloredIcons") private var coloredIcons = true
    @State private var confirmPinch = false
    @State private var confirmPin = false
    @AppStorage(QuickCurrency.baseKey) private var quickBase = "RUB"
    @AppStorage(QuickCurrency.altKey) private var quickAlt = "USD"

    private func currencyPicker(_ sel: Binding<String>) -> some View {
        Picker("", selection: sel) {
            ForEach(QuickCurrency.choices, id: \.self) { Text(QuickCurrency.title($0)).tag($0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 240)
    }

    private func languageTitle(_ l: AppLanguage) -> String {
        switch l {
        case .system: return T("Как в системе")
        case .ru: return "Русский"
        case .en: return "English"
        }
    }

    private func themeTitle(_ t: AppTheme) -> String {
        switch t {
        case .system: return T("Как в системе")
        case .light: return T("Светлая")
        case .dark: return T("Тёмная")
        }
    }

    private func sep() -> some View {
        Divider().opacity(0.35)
    }

    /// Раздел настроек: заголовок и карточка, как зоны «Монтажа»
    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 8) { content() }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mZone()
        }
        .id("sec:" + title)
    }

    private func hotkeyRow(_ title: String, combo: String, forStart: Bool) -> some View {
        let active = mc.recordingFor == (forStart ? 2 : 1)
        return HStack {
            Text(title)
            Spacer()
            Button {
                if active { mc.cancelRecording() } else { mc.record(forStart: forStart) }
            } label: {
                Text(active ? T("Нажмите сочетание…") : combo)
                    .frame(minWidth: 110)
            }
        }
    }

    private func layoutHotkeyRow() -> some View {
        let active = mc.recordingFor == 3
        return HStack {
            Text(T("Исправить слово или выделенный текст"))
            Spacer()
            Button {
                if active { mc.cancelRecording() } else { mc.record(slot: 3) }
            } label: {
                Text(active ? T("Нажмите сочетание…") : mc.layoutComboTitle).frame(minWidth: 110)
            }
        }
    }

    private func layoutSwitchKeyRow() -> some View {
        HStack {
            Text(T("Клавиша переключения раскладки"))
            Spacer()
            Picker("", selection: Binding(get: { ["fn", "ctrlshift"].contains(mc.switchKind) ? mc.switchKind : "off" }, set: { mc.setSwitchKind($0) })) {
                Text(T("Системная")).tag("off")
                Text(T("Globe (fn)")).tag("fn")
                Text(T("Control+Shift")).tag("ctrlshift")
            }
            .labelsHidden()
            .frame(width: 150)
        }
    }

    @State private var clipRemember = ClipboardHistory.remember
    @AppStorage(WinKeys.key) private var winInsert = false
    @State private var updateAuto = AppUpdater.auto
    @State private var montageIcon = MontageInstall.isInstalled
    @State private var drawingIcon = DrawingInstall.isInstalled
    @State private var convertIcon = ConvertInstall.isInstalled
    @State private var filesIcon = FilesInstall.isInstalled
    @State private var officeApart = OfficeInstall.isInstalled
    @ObservedObject private var updater = AppUpdater.shared

    private func toggleRow(_ title: String, _ on: Bool, disabled: Bool = false, _ set: @escaping (Bool) -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if disabled {
                // заблокированный выключатель — отдельный вид, чтобы блокировка не «залипала» после разблокировки
                Toggle("", isOn: .constant(on))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(true)
            } else {
                Toggle("", isOn: Binding(get: { on }, set: set))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        .opacity(disabled ? 0.55 : 1)
    }

    private enum Tab: String, CaseIterable, Identifiable {
        case interface, assistant, control, windows, finder, layout, updates, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .interface: return T("Интерфейс")
            case .assistant: return T("Помощник ИИ")
            case .control: return T("Управление")
            case .windows: return T("Окна")
            case .finder: return T("Finder и рабочий стол")
            case .layout: return T("Раскладка")
            case .updates: return T("Обновления")
            case .about: return T("О программе")
            }
        }
        var symbol: String {
            switch self {
            case .interface: return "paintbrush"
            case .assistant: return "sparkles"
            case .control: return "keyboard"
            case .windows: return "macwindow.on.rectangle"
            case .finder: return "folder"
            case .layout: return "globe"
            case .updates: return "arrow.down.circle"
            case .about: return "info.circle"
            }
        }
    }

    @State private var tab: Tab = .interface
    @State private var settingsQuery = ""

    /// Результаты поиска по настройкам поверх содержимого вкладки
    private var settingsResults: some View {
        let hits = SettingsIndex.hits(settingsQuery)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if hits.isEmpty {
                    Text(T("Ничего не найдено")).foregroundColor(.secondary).padding(20)
                }
                ForEach(hits) { st in
                    Button {
                        settingsQuery = ""
                        SettingsNavigator.shared.go(tab: st.tab, section: st.section)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(st.title).font(.system(size: 13)).lineLimit(2)
                            Text(st.tabTitle + " ▸ " + st.section).font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainButtonStyle())
                    Divider().opacity(0.4)
                }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MTheme.window)
    }
    @ObservedObject private var nav = SettingsNavigator.shared

    private var assistantTab: some View {
        ScrollView {
            AIAssistantSettingsView().padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var interfaceTab: some View {
        VStack(alignment: .leading, spacing: 18) {
                        section(T("Оформление")) {
                            Text(T("Язык")).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                            Picker("", selection: Binding(get: { store.language }, set: { store.setLanguage($0) })) {
                                ForEach(AppLanguage.allCases, id: \.self) { Text(languageTitle($0)).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            Divider().opacity(0.5)
                            Text(T("Тема")).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                            Picker("", selection: Binding(get: { store.theme }, set: { store.setTheme($0) })) {
                                ForEach(AppTheme.allCases, id: \.self) { Text(themeTitle($0)).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            Divider().opacity(0.5)
                            Text(T("Значки")).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                            Picker("", selection: $coloredIcons) {
                                Text(T("Обычные")).tag(false)
                                Text(T("Цветные")).tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        sep()
                        section(T("Запуск")) {
                            toggleRow(T("Перезапускать «Пуск», если он закрылся сам"), mc.watchOn) { mc.setWatch($0) }
                            Text(T("«Пуск» запускается системой и поднимается заново после сбоя или принудительного завершения; обычное закрытие («Закрыть «Пуск»») остаётся закрытием. Он же запускается при входе в систему. При включении и выключении «Пуск» один раз перезапускается."))
                                .font(.caption).foregroundColor(.secondary)
                            toggleRow(T("Запускать при входе в систему"), mc.loginOn || mc.watchOn, disabled: mc.watchOn) { mc.setLogin($0) }
                            toggleRow(T("Значок в верхней панели"), mc.trayOn) { mc.setTray($0) }
                        }
                        sep()
                        section(T("Значки в «Программах»")) {
                            toggleRow(T("Значок «Монтаж» в «Программах»"), montageIcon) { on in
                                montageIcon = on
                                MontageInstall.setEnabled(on) { err in
                                    montageIcon = MontageInstall.isInstalled
                                    if let err = err {
                                        let al = NSAlert(); al.alertStyle = .warning
                                        al.messageText = T("Не получилось"); al.informativeText = err
                                        al.runModal()
                                    }
                                }
                            }
                            Text(T("Копия «Монтажа» кладётся в «Программы»: он появляется в «Медиа», Launchpad и поиске, «Видео монтаж» запускает её, а при обновлении «Пуска» она обновляется сама. Выключили — копия уходит в Корзину, и всё работает как раньше. Настройки и проекты не затрагиваются."))
                                .font(.caption).foregroundColor(.secondary)
                            Divider().opacity(0.5)
                            toggleRow(T("Значок «Рисунок» в «Программах»"), drawingIcon) { on in
                                drawingIcon = on
                                DrawingInstall.setEnabled(on) { err in
                                    drawingIcon = DrawingInstall.isInstalled
                                    if let err = err {
                                        let al = NSAlert(); al.alertStyle = .warning
                                        al.messageText = T("Не получилось"); al.informativeText = err
                                        al.runModal()
                                    }
                                }
                            }
                            Text(T("Копия «Рисунка» кладётся в «Программы»: он появляется в «Графике и фото», Launchpad и поиске со своим значком, а «Рисунок» в меню «Инструменты» запускает её. При обновлении «Пуска» копия обновляется сама. Выключили — копия уходит в Корзину, и «Рисунок» снова открывается окном внутри «Пуска». Рисунок и настройки запоминаются при закрытии и не затрагиваются."))
                                .font(.caption).foregroundColor(.secondary)
                            Divider().opacity(0.5)
                            toggleRow(T("Значок «Загрузка и конвертация» в «Программах»"), convertIcon) { on in
                                convertIcon = on
                                ConvertInstall.setEnabled(on) { err in
                                    convertIcon = ConvertInstall.isInstalled
                                    if let err = err {
                                        let al = NSAlert(); al.alertStyle = .warning
                                        al.messageText = T("Не получилось"); al.informativeText = err
                                        al.runModal()
                                    }
                                }
                            }
                            Text(T("«Загрузка и конвертация» работает как отдельное приложение со своим значком: долгие загрузки и конвертации не зависят от «Пуска». Копия в «Программах» появляется в «Видео», Launchpad и поиске, обновляется вместе с «Пуском» и открывается из меню «Инструменты». Выключили — копия уходит в Корзину, а приложение по-прежнему запускается из «Пуска»."))
                                .font(.caption).foregroundColor(.secondary)
                            Divider().opacity(0.5)
                            toggleRow(T("Значок «Файл менеджер» в «Программах»"), filesIcon) { on in
                                filesIcon = on
                                FilesInstall.setEnabled(on) { err in
                                    filesIcon = FilesInstall.isInstalled
                                    if let err = err {
                                        let al = NSAlert(); al.alertStyle = .warning
                                        al.messageText = T("Не получилось"); al.informativeText = err
                                        al.runModal()
                                    }
                                }
                            }
                            Text(T("«Файл менеджер» работает как отдельное приложение со своим значком: долгое копирование не зависит от «Пуска». Копия в «Программах» появляется в «Утилитах», Launchpad и поиске, обновляется вместе с «Пуском» и открывается из меню «Инструменты». Выключили — копия уходит в Корзину, а приложение по-прежнему запускается из «Пуска»."))
                                .font(.caption).foregroundColor(.secondary)
                            Divider().opacity(0.5)
                            toggleRow(T("Отделить офис"), officeApart) { on in
                                officeApart = on
                                OfficeInstall.setEnabled(on) { err in
                                    officeApart = OfficeInstall.isInstalled
                                    if let err = err { OfficeApp.alert(err) }
                                }
                            }
                            Text(T("«Документ», «Таблица» и «Презентация» кладутся в «Программы» отдельными приложениями: они появляются в «Работе», Launchpad и поиске, а раздел «Офис» в «Инструментах» открывает уже их. Обновляются вместе с «Пуском». Выключили — копии уходят в Корзину, а программы по-прежнему запускаются из «Пуска». Документы и настройки не затрагиваются."))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        sep()
                        section(T("Окно «Пуска»")) {
                            HStack { Spacer(); Button(T("Вернуть размер и положение окна по умолчанию…")) { confirmReset = true }.frame(width: 340); Spacer() }
                            if confirmReset {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(T("Вернуть размер и положение окна?")).font(.system(size: 13, weight: .semibold))
                                    Text(T("Окно «StartForMac» станет стандартного размера и встанет у Dock."))
                                        .font(.caption).foregroundColor(.secondary)
                                    HStack {
                                        Button(T("Отмена")) { confirmReset = false }
                                        Button(T("Вернуть")) { confirmReset = false; resetPlacement() }
                                    }
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                                .id("confirmReset")
                            }
                            HStack { Spacer(); Button(T("Закрепить в Dock первым (справа от Finder)…")) { confirmPin = true }.frame(width: 340); Spacer() }
                            if confirmPin {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(T("Закрепить «StartForMac» в Dock?")).font(.system(size: 13, weight: .semibold))
                                    Text(T("Иконка встанет первой справа от Finder. Dock на секунду перезапустится. Делайте это, когда «StartForMac» лежит на своём постоянном месте."))
                                        .font(.caption).foregroundColor(.secondary)
                                    HStack {
                                        Button(T("Отмена")) { confirmPin = false }
                                        Button(T("Закрепить")) { confirmPin = false; mc.pinToDock() }
                                    }
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                                .id("confirmPin")
                            }
                        }
                        sep()
                        section(T("Конвертер валют в поиске")) {
                            Text(T("Если в поиске указана одна валюта без «в …», например «100 долларов», она переводится в основную, а основная — во вторую."))
                                .font(.caption).foregroundColor(.secondary)
                            HStack {
                                Text(T("Основная валюта"))
                                Spacer()
                                currencyPicker(Binding(get: { quickBase },
                                                       set: { v in if v == quickAlt { quickAlt = quickBase }; quickBase = v }))
                            }
                            HStack {
                                Text(T("Вторая валюта"))
                                Spacer()
                                currencyPicker(Binding(get: { quickAlt },
                                                       set: { v in if v == quickBase { quickBase = quickAlt }; quickAlt = v }))
                            }
                        }
                        sep()
                        section(T("Кнопки внизу меню")) {
                            Text(T("Какие кнопки показывать под списком категорий в меню «Пуска». «Новая категория» есть всегда."))
                                .font(.caption).foregroundColor(.secondary)
                            toggleRow(T("Свернуть все окна"), store.menuShowMinimize) { store.menuShowMinimize = $0 }
                            toggleRow(T("Показать стикеры"), store.menuShowStickers) { store.menuShowStickers = $0 }
                            toggleRow(T("Горячие клавиши программы"), store.menuShowHotkeys) { store.menuShowHotkeys = $0 }
                            toggleRow(T("Заблокировать экран"), store.menuShowLock) { store.menuShowLock = $0 }
                            toggleRow(T("Выключить / Перезагрузить"), store.menuShowPower) { store.menuShowPower = $0 }
                        }
                        sep()
                        section(T("Кнопки в верхней строке")) {
                            Text(T("Кнопки справа от заголовка списка, рядом с шестерёнкой. Скрытая кнопка не отключает саму функцию: чашка продолжает работать, если «Не давать компьютеру уснуть» уже включено, а умный буфер обмена по-прежнему вызывается по ⇧⌘V."))
                                .font(.caption).foregroundColor(.secondary)
                            toggleRow(T("Не давать компьютеру уснуть"), store.headerShowAwake) { store.headerShowAwake = $0 }
                            toggleRow(T("Таймер, секундомер и напоминания"), store.headerShowTimer) { store.headerShowTimer = $0 }
                            toggleRow(T("Калькулятор"), store.headerShowCalc) { store.headerShowCalc = $0 }
                            toggleRow(T("Умный буфер обмена"), store.headerShowClip, disabled: !mc.clipOn) { store.headerShowClip = $0 }
                        }
                        sep()
                        section(T("Значок «Пуска»")) {
                            HStack {
                                Picker("", selection: Binding(
                                    get: { !mc.dockButtonOn ? 0 : (mc.dockButtonMode == 0 ? 1 : 2) },
                                    set: { v in
                                        if v == 0 { mc.setDockButton(false); return }
                                        mc.setDockButtonMode(v == 1 ? 0 : 1)
                                        if !mc.dockButtonOn { mc.setDockButton(true) }
                                    })) {
                                    Text(T("В Dock")).tag(0)
                                    Text(T("Рядом с Dock")).tag(1)
                                    Text(T("На экране")).tag(2)
                                }
                                .pickerStyle(.segmented).labelsHidden().fixedSize()
                                Spacer()
                            }
                            Text(T("«В Dock» — обычный значок программы, как всегда. «Рядом с Dock» — «Пуск» рисует свою кнопку из четырёх квадратов вплотную к Dock (слева от него, а если Dock сбоку, то под ним) и двигает её вслед за Dock; для этого нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»), программа запросит его при выборе. «На экране» — та же кнопка стоит там, где её оставили, поверх всех окон, и за Dock не следит; её можно перетащить мышью. В двух последних режимах обычный значок «Пуска» убирается из Dock, а при возврате в режим «В Dock» возвращается на место. Клик по кнопке открывает и закрывает «Пуск», правый клик — меню. Размер и расстояние от Dock относятся только к кнопке."))
                                .font(.caption).foregroundColor(.secondary)
                            if mc.dockButtonOn {
                                // настройки кнопки слева, а справа от них по середине образец кнопки: меняется сразу
                                HStack(alignment: .center, spacing: 0) {
                                    VStack(alignment: .leading, spacing: 8) {
                                    if mc.dockButtonMode == 0 {
                                        HStack {
                                            Text(T("Расстояние от Dock"))
                                            Slider(value: Binding(get: { mc.dockButtonGap }, set: { mc.setDockButtonGap($0) }), in: 0...1)
                                                .frame(width: 180)
                                        }
                                    }
                                    HStack {
                                        Text(T("Размер кнопки"))
                                        Slider(value: Binding(get: { mc.dockButtonSize }, set: { mc.setDockButtonSize($0) }), in: 0.6...1.6)
                                            .frame(width: 180)
                                        Text("\(Int((mc.dockButtonSize * 100).rounded())) %")
                                            .monospacedDigit().foregroundColor(.secondary).frame(width: 44, alignment: .trailing)
                                    }
                                    HStack(spacing: 8) {
                                        Text(T("Цвет фона значка"))
                                        ForEach(0..<DockButton.iconPalette.count, id: \.self) { i in
                                            let c = DockButton.iconPalette[i]
                                            Button { mc.setDockIconColor(i) } label: {
                                                Circle().fill(Color(NSColor(calibratedHue: c.hue, saturation: c.sat, brightness: c.bri, alpha: 1)))
                                                    .frame(width: 18, height: 18)
                                                    .overlay(Circle().stroke(mc.dockIconColor == i ? Color.accentColor : Color.gray.opacity(0.6), lineWidth: mc.dockIconColor == i ? 2.5 : 1))
                                            }
                                            .buttonStyle(.plain).help(T(c.name))
                                        }
                                    }
                                    HStack {
                                        Text(T("Прозрачность фона значка"))
                                        Slider(value: Binding(get: { 1 - mc.dockIconAlpha }, set: { mc.setDockIconAlpha(1 - $0) }), in: 0...1)
                                            .frame(width: 180)
                                        Text("\(Int(((1 - mc.dockIconAlpha) * 100).rounded())) %")
                                            .monospacedDigit().foregroundColor(.secondary).frame(width: 44, alignment: .trailing)
                                    }
                                    HStack {
                                        Text(T("Насыщенность фона значка"))
                                        Slider(value: Binding(get: { mc.dockIconSaturation }, set: { mc.setDockIconSaturation($0) }), in: 0...1)
                                            .frame(width: 180)
                                            .disabled(DockButton.iconPalette[mc.dockIconColor].sat == 0)
                                        Text("\(Int((mc.dockIconSaturation * 100).rounded())) %")
                                            .monospacedDigit().foregroundColor(.secondary).frame(width: 44, alignment: .trailing)
                                    }
                                    }
                                    .fixedSize(horizontal: true, vertical: false)
                                    Spacer()
                                    DockButtonPreview(key: "\(mc.dockButtonSize)|\(mc.dockIconColor)|\(mc.dockIconAlpha)|\(mc.dockIconSaturation)|\(mc.dockIconOutline)|\(mc.dockIconStyle)|\(mc.dockGlyphColor)")
                                        .frame(width: DockButton.buttonSide(), height: DockButton.buttonSide())
                                    Spacer()
                                }
                                toggleRow(T("Увеличение вместе с Dock"), mc.dockMagnify) { mc.setDockMagnify($0) }
                                HStack {
                                    Text(T("Высота увеличения"))
                                    Slider(value: Binding(get: { mc.dockMagnifyLevel }, set: { mc.setDockMagnifyLevel($0) }), in: 0...1)
                                        .frame(width: 180)
                                    Text("\(Int((mc.dockMagnifyLevel * 100).rounded())) %")
                                        .monospacedDigit().foregroundColor(.secondary).frame(width: 44, alignment: .trailing)
                                }
                                .disabled(!mc.dockMagnify)
                                .opacity(mc.dockMagnify ? 1 : 0.55)
                                toggleRow(T("Окантовка значка"), mc.dockIconOutline) { mc.setDockIconOutline($0) }
                                HStack(spacing: 8) {
                                    Text(T("Рисунок значка"))
                                    ForEach(0..<DockButton.iconStyleNames.count, id: \.self) { i in
                                        Button { mc.setDockIconStyle(i) } label: {
                                            Image(nsImage: DockButton.iconThumbnail(style: i, side: 34))
                                                .padding(2)
                                                .background(RoundedRectangle(cornerRadius: 9).fill(Color.gray.opacity(0.12)))
                                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(mc.dockIconStyle == i ? Color.accentColor : Color.clear, lineWidth: 2))
                                        }
                                        .buttonStyle(.plain).help(T(DockButton.iconStyleNames[i]))
                                    }
                                    Spacer()
                                }
                                HStack(spacing: 8) {
                                    Text(T("Цвет рисунка значка"))
                                    ForEach(0..<DockButton.glyphPalette.count, id: \.self) { i in
                                        let c = DockButton.glyphPalette[i]
                                        Button { mc.setDockGlyphColor(i) } label: {
                                            Circle().fill(Color(NSColor(calibratedHue: c.hue, saturation: c.sat, brightness: c.bri, alpha: 1)))
                                                .frame(width: 18, height: 18)
                                                .overlay(Circle().stroke(mc.dockGlyphColor == i ? Color.accentColor : Color.gray.opacity(0.6), lineWidth: mc.dockGlyphColor == i ? 2.5 : 1))
                                        }
                                        .buttonStyle(.plain).help(T(c.name))
                                    }
                                    Spacer()
                                }
                            }
                        }
        }
    }

    private var controlTab: some View {
        VStack(alignment: .leading, spacing: 18) {
                        section(T("Горячие клавиши")) {
                            hotkeyRow(T("Открыть или скрыть «StartForMac»"), combo: mc.startComboTitle, forStart: true)
                            hotkeyRow(T("Свернуть все окна"), combo: mc.minimizeComboTitle, forStart: false)
                            if mc.recordingFor != nil {
                                Text(T("Нужен хотя бы один модификатор (⌃ ⌥ ⌘ ⇧). Esc — отмена."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                        sep()
                        section(T("Жест")) {
                            toggleRow(T("Открывать «StartForMac» жестом: большой + три пальца"), mc.pinchOn) { on in
                                if on { confirmPinch = true } else { mc.setPinch(false) }
                            }
                            if mc.pinchOn {
                                TimelineView(.periodic(from: Date(), by: 1)) { _ in
                                    Text(mc.pinchDiagnostic()).font(.caption).foregroundColor(.secondary)
                                }
                            }
                            if confirmPinch {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(T("Включить жест «большой + три пальца»?")).font(.system(size: 13, weight: .semibold))
                                    Text(T("Чтобы системный жест не открывал своё приложение одновременно с «StartForMac», ")
                                         + T("сначала отключите его: Настройки → Трекпад → Другие жесты → «Launchpad» («Приложения»)."))
                                        .font(.caption).foregroundColor(.secondary)
                                    HStack {
                                        Button(T("Отмена")) { confirmPinch = false }
                                        Button(T("Включить")) { mc.setPinch(true); confirmPinch = false }
                                    }
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                                .id("confirmPinch")
                            }
                        }
                        sep()
                        section(T("Буфер обмена")) {
                            toggleRow(T("Умный буфер обмена — ⇧⌘V"), mc.clipOn) { mc.setClip($0) }
                            Text(T("История последних копирований (текст, картинки, файлы). ⇧⌘V открывает список у курсора: выбор стрелками или цифрами, Enter вставляет, P закрепляет запись, ⌫ убирает. Значок буфера на верхней панели «Пуска» открывает тот же список — клик копирует запись. Закреплённые записи не вытесняются и не считаются в лимите. Пароли не сохраняются (скрытые копии и менеджеры паролей пропускаются), по умолчанию история хранится только в памяти; запоминать её между запусками можно отдельной настройкой (хранится на диске без шифрования). Для автоматической вставки нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»)."))
                                .font(.caption).foregroundColor(.secondary)
                            if mc.clipOn {
                                toggleRow(T("Запоминать историю между запусками"), clipRemember) {
                                    clipRemember = $0
                                    ClipboardHistory.shared.setRemember($0)
                                }
                                Text(T("Выключено: история живёт только в памяти и исчезает при выходе. Включено: она сохраняется на диске без шифрования (текст, картинки, пути файлов) и возвращается после запуска; пароли по-прежнему не сохраняются. Если выключить, сохранённая копия стирается."))
                                    .font(.caption).foregroundColor(.secondary)
                                HStack {
                                    Text(T("Сколько записей хранить"))
                                    Spacer()
                                    Picker("", selection: Binding(get: { mc.clipLimit }, set: { mc.setClipLimit($0) })) {
                                        Text("3").tag(3)
                                        Text("5").tag(5)
                                        Text("10").tag(10)
                                    }
                                    .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                                }
                            }
                        }
                        sep()
                        section(T("Запись экрана")) {
                            toggleRow(T("Отправлять новые записи экрана в конвертор"), mc.screenRecAutoOn) { mc.setScreenRecAuto($0) }
                            toggleRow(T("Начинать конвертацию сразу, без кнопки «Старт»"), mc.screenRecStartOn, disabled: !mc.screenRecAutoOn) { mc.setScreenRecStart($0) }
                            if mc.screenRecAutoOn {
                                // за какой папкой следим: её задаёт стандартная утилита (⇧⌘5), рабочий стол по умолчанию
                                let path = ScreenRecAuto.systemFolder().path
                                HStack(spacing: 8) {
                                    Text(T("Папка слежения:"))
                                    Text((path as NSString).abbreviatingWithTildeInPath)
                                        .foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                                        .help(path)
                                    Spacer(minLength: 8)
                                }
                            }
                            Text(T("Новая запись, сделанная стандартной утилитой (⇧⌘5), сама попадает в «Загрузку и конвертацию» (раздел «Видео») и конвертируется с теми настройками, что там стоят сейчас. Если второй переключатель выключен, запись только встаёт в очередь, а «Старт» вы нажимаете сами. Результат ложится в «Загрузки», оригинал остаётся на месте. Следим за папкой, куда утилита сохраняет записи (рабочий стол или выбранная в её параметрах); записи, которые уже лежали там, не трогаем. Работает, пока «Пуск» запущен; нужны компоненты конвертора (ffmpeg), их можно скачать в «Загрузке и конвертации»."))
                                .font(.caption).foregroundColor(.secondary)
                        }
        }
    }

    private var windowsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
                        section(T("Свернуть всё")) {
                            toggleRow(T("Возвращать окна, если экран пуст"), mc.restoreOn) { mc.setRestore($0) }
                            toggleRow(T("Сворачивать по клику в Dock"), mc.dockOn) { mc.setDock($0) }
                            toggleRow(T("Не сворачивать «Пуск» и его программы"), mc.selfOn) { mc.setSelf($0) }
                            Text(T("Выключено: «Свернуть всё» сворачивает и «Пуск» с его программами (калькулятор, диспетчер задач, файловый менеджер, игры и другие окна), и они так же возвращаются, если включено «Возвращать окна, если экран пуст». Главное окно «Пуска» при этом закрывается, если свернуть значком на верхней панели или горячей клавишей, и остаётся на месте, если свернуть кнопкой внутри «Пуска». Включено: «Пуск» и его программы не трогаются."))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        sep()
                        section(T("Окна")) {
                            toggleRow(T("Окна по ⌃⌥ + стрелки"), mc.snapOn) { mc.setSnap($0) }
                            Text(T("Активное окно любого приложения: ⌃⌥← и ⌃⌥→ — в левую или правую половину экрана (если размер окна не меняется, окно просто сдвигается до края), ⌃⌥↑ — на весь экран, ⌃⌥↓ — свернуть в Dock. Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»)."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Переключение окон по ⌥Tab"), mc.switcherOn) { mc.setSwitcher($0) }
                            Text(T("Option + Tab показывает окна (а не приложения целиком) с миниатюрами. Пока Option зажат: Tab или ⇧Tab, стрелки — выбор окна; можно печатать название окна или программы — список сужается (⌫ стирает); Enter или отпустить Option — выбранное окно выходит вперёд, Esc — отмена; на плитке под курсором есть кнопки «закрыть», «свернуть» и «на весь экран». Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»)."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Миниатюры окон"), mc.thumbsOn) { mc.setThumbs($0) }
                            Text(T("Запись экрана и системного звука запрашивается только для того, чтобы сделать снимок каждого окна и показать его миниатюрой в ⌥Tab и при наведении на значок в Dock. Звук не записывается, снимки нигде не сохраняются и никуда не передаются. Разрешение можно не давать: тогда вместо миниатюр показываются значки приложений."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Окна при наведении на значок в Dock"), mc.dockPreviewOn) { mc.setDockPreview($0) }
                            Text(T("Если задержать курсор на значке запущенного приложения в Dock (около 0,3 с), над значком появятся его окна (в том числе свёрнутые). Клик по окну выводит его вперёд, на плитке есть кнопки «закрыть», «свернуть» и «на весь экран». Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»). Миниатюры включаются выключателем выше."))
                                .font(.caption).foregroundColor(.secondary)
                        }
        }
    }

    private var finderTab: some View {
        VStack(alignment: .leading, spacing: 18) {
                        section(T("Finder и рабочий стол")) {
                            if ActivityIcon.available {
                                toggleRow(T("Убрать «Эфир активности» из строки меню"), mc.activityIconOn) { mc.setActivityIcon($0) }
                                Text(T("macOS 27.3 и новее показывает в строке меню синюю плашку и белую иконку для программ с разрешением «Обход защиты системы и приложений» (раньше «Универсальный доступ»), и выключить их в настройках нельзя. «Пуск» прячет обе и держит их скрытыми после перезагрузки, сна и разблокировки. Разрешения программ не меняются. При первом включении macOS может попросить доступ к папке настроек строки меню. Белая иконка пропадает и возвращается сразу, а синяя плашка — только после выхода из системы и повторного входа (и при включении, и при выключении)."))
                                    .font(.caption).foregroundColor(.secondary)
                                sep()
                            }
                            toggleRow(T("Кнопка «+» — новый чистый рабочий стол"), mc.cleanDeskOn) { mc.setCleanDesk($0) }
                            Text(T("Справа от замка на верхней панели появляется «+»: он создаёт новый рабочий стол macOS и переходит на него. Новый стол совершенно чистый: на нём своё окно со своими значками (файлы лежат в папке «Рабочие столы» в домашней папке, не в iCloud), файлы основного стола не затрагиваются и ничего не перекачивается. Файлы можно перетащить на новый стол из Finder и обратно, работают ⌘C, ⌘V и (если включено) ⌘X, двойной щелчок открывает файл. Если новый стол удалить (в Mission Control), программа спросит, что сделать с его файлами: в Корзину, на основной стол или оставить папку; то же при запуске, если стола уже нет."))
                                .font(.caption).foregroundColor(.secondary)
                            Text(T("Нужно разрешение «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»; программа сама нажимает «+» в Mission Control). Запись экрана и системного звука нужна только для точной копии обоев нового стола (разовый снимок экрана; звук не записывается); без неё берётся файл обоев (у динамических и «живых» обоев macOS он может оказаться старым)."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("⌘X в Finder — вырезать"), mc.finderCutOn) { mc.setFinderCut($0) }
                            Text(T("⌘X в Finder копирует выделенные файлы и помечает их вырезанными: следующая вставка ⌘V в Finder переместит их, а не скопирует. ⌘C отменяет вырезание. В полях ввода ⌘X работает как обычно. Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»)."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Enter в Finder — открыть файл"), mc.finderEnterOn) { mc.setFinderEnter($0) }
                            Text(T("В Finder Enter запускает выделенные файлы и открывает папки (как в Windows), а не включает переименование. Переименовать можно по ⇧Enter, через контекстное меню или щелчком по имени. В полях ввода, в диалогах и листах («Заменить?», «Подключение к серверу») Enter остаётся обычным. Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»): программа запросит его при включении."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Delete в Finder — в Корзину"), mc.finderDeleteOn) { mc.setFinderDelete($0) }
                            Text(T("В Finder клавиша Delete (⌫, ⌦ и Del на цифровой клавиатуре) отправляет выделенные файлы в Корзину, как в Windows, без ⌘. Файлы не удаляются насовсем: их можно вернуть из Корзины. В полях ввода (переименование, поиск), в диалогах и листах Delete остаётся обычным. Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»): программа запросит его при включении."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("⇧Delete в Finder — удалить мимо Корзины"), mc.finderDeleteNowOn) { mc.setFinderDeleteNow($0) }
                            Text(T("В Finder ⇧Delete удаляет выделенные файлы сразу, минуя Корзину (как ⇧Del в Windows и ⌥⌘⌫ в macOS). Finder сам спросит подтверждение, вернуть такие файлы будет нельзя. В полях ввода, диалогах и листах ⇧Delete остаётся обычным. Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»): программа запросит его при включении."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("⌃Insert — копировать, ⇧Insert — вставить"), winInsert) { winInsert = $0; WinKeys.syncFinder() }
                            Text(T("Как в Windows, во всём «Пуске», в его программах и в Finder. Клавиша Insert есть на клавиатуре для PC. Для Finder нужен доступ «Управление устройством и доступ к данным»."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("«Создать» в контекстном меню Finder"), mc.finderNewOn) { mc.setFinderNew($0) }
                            Text(T("Правый клик по пустому месту окна Finder показывает пункт «Создать»: текстовый документ, Markdown, пустой файл, HTML, JSON, CSV, RTF, а также документ, таблица и презентация для установленных офисных программ (Word, Excel, PowerPoint, Pages, Numbers, Keynote, LibreOffice…). Новый файл сразу выделяется в Finder. Так работает на рабочем столе, только если у вас выключена синхронизация «Рабочий стол и документы» в iCloud: внутри iCloud Drive Finder не показывает такие пункты. Поэтому то же меню есть по сочетанию клавиш ниже и в меню значка «Пуска» (строка меню и Dock, правая кнопка): оно создаёт файл в папке активного окна Finder, а если окна нет, на рабочем столе. Расширение Finder нужно включить в «Системных настройках → Расширения»: программа попросит об этом при включении, статус виден на вкладке «Разрешения»."))
                                .font(.caption).foregroundColor(.secondary)
                            if mc.finderNewOn {
                                HStack {
                                    Text(T("Меню «Создать» по сочетанию"))
                                    Spacer()
                                    Button {
                                        if mc.recordingFor == 4 { mc.cancelRecording() } else { mc.record(slot: 4) }
                                    } label: {
                                        Text(mc.recordingFor == 4 ? T("Нажмите сочетание…") : mc.finderNewComboTitle).frame(minWidth: 110)
                                    }
                                }
                                if mc.recordingFor == 4 {
                                    Text(T("Нужен хотя бы один модификатор (⌃ ⌥ ⌘ ⇧). Esc — отмена."))
                                        .font(.caption).foregroundColor(.secondary)
                                }
                            }
                            sep()
                            toggleRow(T("«Анализ аудио и видео» в контекстном меню Finder"), mc.finderAnalyzeOn) { mc.setFinderAnalyze($0) }
                            Text(T("Правый клик по выбранным аудио- и видеофайлам в Finder показывает пункт «Анализ аудио и видео»: откроется «Анализатор медиафайлов» с этими файлами (дорожки, кодеки, битрейт, громкость, ошибки). По умолчанию выключено. Нужно расширение Finder: его включают в «Системных настройках → Расширения → Расширения Finder», программа попросит об этом при включении, статус виден на вкладке «Разрешения». Расширение не читает и не меняет файлы, а только передаёт «Пуску» пути выбранных файлов; читает их сам «Пуск». ffmpeg при первом анализе скачивается автоматически."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("«Конвертировать в Пуске» в правом клике по файлам"), mc.finderConvertOn) { mc.setFinderConvert($0) }
                            Text(T("Правый клик по выбранным видео, аудио и картинкам (в Finder и других программах) показывает пункт «Конвертировать в «Пуске»»: файлы откроются в «Загрузке и конвертации». Пункт может лежать в подменю «Службы». По умолчанию выключено. Если пункта не видно: «Системные настройки → Клавиатура → Сочетания клавиш → Службы → Файлы и папки», там поставьте галочку."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("«Разобрать ИИ в Пуске» в правом клике по файлам"), mc.finderReviewOn) { mc.setFinderReview($0) }
                            Text(T("Правый клик по выбранным видео и аудио (в Finder и других программах) показывает пункт «Разобрать ИИ в «Пуске»»: один файл открывается в «Разборке медиафайлов (ИИ)», несколько — попадают в «Каталог материала». Пункт может лежать в подменю «Службы». По умолчанию выключено. Если пункта не видно: «Системные настройки → Клавиатура → Сочетания клавиш → Службы → Файлы и папки», там поставьте галочку."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("«Теги аудио» в контекстном меню Finder"), mc.finderTagsOn) { mc.setFinderTags($0) }
                            Text(T("Правый клик по выбранным mp3, FLAC, M4A и OGG в Finder показывает пункт «Теги аудио»: откроется редактор тегов с этими файлами (название, исполнитель, альбом, обложка, кодировка). По умолчанию выключено. Нужно расширение Finder: его включают в «Системных настройках → Расширения → Расширения Finder», программа попросит об этом при включении, статус виден на вкладке «Разрешения». Расширение не читает и не меняет файлы, а только передаёт «Пуску» пути выбранных файлов; теги читает и пишет сам «Пуск»."))
                                .font(.caption).foregroundColor(.secondary)
                            if #available(macOS 26.0, *) {
                                sep()
                                toggleRow(T("Кнопка «Сортировка» на панели Finder"), mc.finderSortOn) { mc.setFinderSort($0) }
                                Text(T("В Finder в «Вид» → «Настроить панель инструментов» появится кнопка «Сортировка»: она сортирует значки окна по имени, виду, дате изменения, дате создания, размеру или тегам без групп. Нужна, потому что в macOS 26 и новее прокрутка в режиме значков может залипать на заголовках групп. Работает через расширение Finder (его надо включить в «Системные настройки → Расширения → Расширения Finder») и доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»): «Пуск» нажимает в Finder то же сочетание, что и пункт меню «Вид → Сортировать по …». В режиме колонок и галереи сортировка зависит от самого Finder."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
        }
    }

    private var updatesTab: some View {
        VStack(alignment: .leading, spacing: 18) {
                        section(T("Обновления")) {
                            toggleRow(T("Проверять обновления автоматически"), updateAuto) {
                                updateAuto = $0
                                AppUpdater.shared.setAuto($0)
                            }
                            if let v = updater.availableVersion {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Image(systemName: "arrow.down.circle.fill").foregroundColor(.accentColor)
                                        Text(Tf("Доступна новая версия %@ (у вас %@)", v, AppUpdater.currentVersion)).fontWeight(.semibold)
                                        Spacer()
                                        Button(T("Обновить")) { AppUpdater.shared.installAvailable() }
                                            .buttonStyle(MButtonStyle(prominent: true))
                                            .disabled(updater.busy)
                                    }
                                    if !updater.availableNotes.isEmpty {
                                        ScrollView {
                                            Text(updater.availableNotes)
                                                .font(.caption).foregroundColor(.secondary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .textSelection(.enabled)
                                        }
                                        .frame(maxHeight: 180)
                                    }
                                    if updater.busy {
                                        // ход обновления: полоса по скачиванию, затем бегущая полоса (распаковка, проверка, установка)
                                        if let f = updater.progress { ProgressView(value: f).progressViewStyle(.linear) }
                                        else { ProgressView().progressViewStyle(.linear) }
                                    }
                                }
                                .padding(10)
                                // мягкая плашка: лёгкий оттенок акцента и тонкая рамка вместо яркого оранжевого
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.06)))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.75))
                            }
                            HStack {
                                Text(updater.status.isEmpty ? Tf("Версия %@", AppUpdater.currentVersion) : updater.status)
                                    .font(.caption).foregroundColor(.secondary)
                                Spacer()
                                Button(T("Проверить сейчас")) { AppUpdater.shared.check(manual: true) }
                                    .disabled(updater.busy)
                            }
                        }
        }
    }

    private var aboutTab: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("StartForMac").font(.title2).fontWeight(.semibold)
                    Text(Tf("Версия %@", AppUpdater.currentVersion)).foregroundColor(.secondary)
                    Text((Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String) ?? "")
                        .font(.caption).foregroundColor(.secondary)
                    if let gh = URL(string: "https://github.com/TheBat1972/StartForMac") {
                        Link(T("Перейти на GitHub"), destination: gh).font(.caption)
                    }
                }
                Spacer()
            }
            FullBackupSection()
            ReadmeView().frame(height: 380)
        }
    }

    private var layoutTab: some View {
        VStack(alignment: .leading, spacing: 18) {
                        section(T("Раскладка")) {
                            toggleRow(T("Автоматический переключатель раскладки"), mc.layoutOn) { mc.setLayout($0) }
                            Text(T("Слово, набранное не в той раскладке («ghbdtn»), после пробела, Tab или Enter заменяется на правильное («привет»), и раскладка переключается. Решает системная проверка орфографии (нужны русский и английский словари в macOS); всё считается на этом Mac, набранный текст нигде не сохраняется и никуда не передаётся. Сочетание ниже исправляет слово, которое набираете сейчас, выделенный текст или последнее слово. Нужен доступ «Управление устройством и доступ к данным» (в ранних версиях macOS: «Универсальный доступ»): программа запросит его при включении."))
                                .font(.caption).foregroundColor(.secondary)
                            if mc.layoutOn {
                                toggleRow(T("Исправлять автоматически"), mc.layoutAutoOn) { mc.setLayoutAuto($0) }
                                layoutHotkeyRow()
                                if mc.recordingFor == 3 {
                                    Text(T("Нужен хотя бы один модификатор (⌃ ⌥ ⌘ ⇧). Esc — отмена."))
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Text(T("Программы, в которых переключатель не работает:"))
                                    .font(.caption).foregroundColor(.secondary)
                                ForEach(mc.layoutExcluded, id: \.self) { id in
                                    HStack {
                                        Text(mc.layoutAppTitle(id))
                                        Spacer()
                                        Button(T("Убрать")) { mc.removeLayoutExcluded(id) }
                                    }
                                }
                                Button(T("Добавить программу…")) { mc.addLayoutExcluded() }
                                sep()
                                LayoutDictionaryEditor()
                            }
                            sep()
                            layoutSwitchKeyRow()
                            if mc.switchKind == "fn" {
                                Text(T("Для Globe (fn) отключите системное действие: Системные настройки → Клавиатура → «Нажатие 🌐 для» → «Ничего не делать»."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            if mc.switchKind == "ctrlshift" {
                                Text(T("Раскладка переключается, когда вы нажали Control и Shift вместе и отпустили их, не нажимая других клавиш. Сочетания вроде ⌃⇧Буква работают как обычно."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            sep()
                            toggleRow(T("Скрыть системную плашку раскладки у курсора"), mc.hideIndicatorOn) { mc.setHideIndicator($0) }
                            Text(T("Маленькая плашка с буквой («A», «Р») под текстовым курсором, которую macOS показывает при смене раскладки (Sonoma и новее). Она часто глючит: запаздывает, показывает не ту раскладку, а иногда переключение в поле ввода вообще «теряется» и нужно нажимать дважды. Флаги «Пуска» берут раскладку напрямую из системы и проверяют переключение, поэтому плашка не нужна. Если она не исчезла сразу, перезапустите программу, в которой печатаете, или выйдите из системы и войдите снова."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Флажок раскладки в строке меню"), mc.layoutStatusFlagOn) { mc.setLayoutStatusFlag($0) }
                            Text(T("Маленький флажок текущей раскладки в строке меню macOS, рядом с часами. Клик — следующая раскладка, правая кнопка — убрать флажок. Разрешений не требует."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Флаг раскладки на экране"), mc.layoutFlagOn) { mc.setLayoutFlag($0) }
                            Text(T("Маленький флаг поверх окон показывает текущую раскладку. Клик по флагу — следующая раскладка, перетаскивание — двигает флаг, правая кнопка — размер и возврат в угол экрана. Разрешений не требует."))
                                .font(.caption).foregroundColor(.secondary)
                            sep()
                            toggleRow(T("Точка и запятая на клавише /?"), mc.dotKeyOn) { mc.setDotKey($0) }
                            Text(T("Только в русской раскладке: клавиша «/ ?» печатает точку, а с ⇧ — запятую; косая черта набирается ⇧7, вопрос — ⇧6. Латинская раскладка не меняется. Нужен доступ «Управление устройством и доступ к данным»."))
                                .font(.caption).foregroundColor(.secondary)
                        }
        }
    }

    @ViewBuilder private var currentTab: some View {
        switch tab {
        case .interface: interfaceTab
        case .assistant: assistantTab
        case .control: controlTab
        case .windows: windowsTab
        case .finder: finderTab
        case .layout: layoutTab
        case .updates: updatesTab
        case .about: aboutTab
        }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                            let on = tab == t
                            let tints: [MTint] = [.blue, .purple, .orange, .green, .teal, .red, .sky, .brown, .gray]
                            Button { mc.cancelRecording(); tab = t } label: {
                                HStack(spacing: 8) {
                                    MIconTile(t.symbol, tints[i % tints.count])
                                    Text(t.title).fontWeight(.semibold).lineLimit(2).hidden()      // место под жирный вариант: от выбора пункт не меняет ширину и перенос строки
                                        .overlay(Text(t.title).fontWeight(on ? .semibold : .regular).lineLimit(2), alignment: .leading)
                                    Spacer(minLength: 0)
                                    if t == .updates && updater.availableVersion != nil {      // найдено обновление — загорается точка, как на шестерёнке
                                        Circle().fill(Color.orange).frame(width: 8, height: 8)
                                    }
                                }
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(Group {
                                    if on {       // выбранная вкладка приподнята, как сегмент в «Монтаже»
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(LinearGradient(colors: [MTheme.raisedTop, MTheme.raisedBottom], startPoint: .top, endPoint: .bottom))
                                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75))
                                            .shadow(color: MTheme.shadow, radius: 1, x: 0, y: 0.8)
                                    }
                                })
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .mHover(7)
                        }
                        Spacer()
                        Button(T("Разрешения…")) { store.showPermissions = true }
                    }
                    .padding(10)
                    .frame(width: 210)
                    .frame(maxHeight: .infinity)
                    .background(MTheme.fieldFill)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MTheme.hairline, lineWidth: 0.75))
                    VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                        TextField(T("Поиск по настройкам"), text: $settingsQuery)
                            .textFieldStyle(PlainTextFieldStyle())
                        if !settingsQuery.isEmpty {
                            Button { settingsQuery = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                                .buttonStyle(PlainButtonStyle())
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .mInset()
                    .padding(.horizontal, 10).padding(.top, 2)
                    ZStack(alignment: .top) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            currentTab
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 14)
                        }
                        // плашка подтверждения появляется внизу списка — прокручиваем к ней, чтобы она была сразу видна
                        .onReceive(nav.$token) { _ in
                            // переход из общего поиска: нужная вкладка и прокрутка к разделу
                            guard nav.pending else { return }
                            nav.pending = false
                            if let t = Tab(rawValue: nav.tab) { tab = t }
                            let sec = "sec:" + nav.section
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { proxy.scrollTo(sec, anchor: .top) }
                        }
                        .onChange(of: confirmReset) { on in if on { scrollTo(proxy, "confirmReset") } }
                        .onChange(of: confirmPin) { on in if on { scrollTo(proxy, "confirmPin") } }
                        .onChange(of: confirmPinch) { on in if on { scrollTo(proxy, "confirmPinch") } }
                    }
                    if !settingsQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        settingsResults
                    }
                    }
                    }
                }
                .padding([.top, .horizontal], 10)
                HStack {
                    Spacer()
                    Button(T("Готово")) { mc.cancelRecording(); SettingsWindowController.shared.close() }
                        .keyboardShortcut(.defaultAction).buttonStyle(MButtonStyle(prominent: true))
                }
                .padding(12)
            }
            if store.showPermissions { PermissionsOverlay(store: store).mToolStyle() }
        }
        .onAppear { mc.syncSettings() }
    }
}

struct SettingsWindowRoot: View {
    @ObservedObject var store: Store
    @ObservedObject var mc: MinimizeController
    let resetPlacement: () -> Void
    var body: some View {
        SettingsView(store: store, mc: mc, resetPlacement: resetPlacement).id(store.language)
    }
}

/// Образец кнопки «Пуска» в настройках; key меняется при любой настройке, и вид обновляется
struct DockButtonPreview: NSViewRepresentable {
    let key: String
    func makeNSView(context: Context) -> DockButtonPreviewView { DockButtonPreviewView() }
    func updateNSView(_ v: DockButtonPreviewView, context: Context) { v.update() }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    private var mc: MinimizeController?

    /// Настройки — отдельное окно с вкладками (раньше были плашкой внутри «Пуска»)
    func show(store: Store, mc: MinimizeController, resetPlacement: @escaping () -> Void) {
        self.mc = mc
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 700, height: 480)
            w.contentView = NSHostingView(rootView: SettingsWindowRoot(store: store, mc: mc, resetPlacement: resetPlacement).mToolStyle())
            w.delegate = self
            if !w.setFrameUsingName("SettingsWindow") { w.center() }
            w.setFrameAutosaveName("SettingsWindow")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Настройки StartForMac")
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    /// Окно настроек, если оно сейчас открыто: над ним по центру показываем сообщения программы
    var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

    @objc private func languageChanged() { window?.title = T("Настройки StartForMac") }

    func windowWillClose(_ notification: Notification) { mc?.cancelRecording() }
}

struct RootView: View {
    @ObservedObject var store: Store
    let close: () -> Void
    let resetPlacement: () -> Void

    @State private var query = ""
    /// Меняется при очистке поиска: поле создаётся заново, иначе после длинного текста оно остаётся прокрученным
    /// вправо и в нём не видно ни подсказки, ни вводимого текста
    @State private var searchGen = 0
    @State private var editingOriginal: String? = nil   // "" — новая категория
    @State private var draft = ""
    @State private var dropTarget: String? = nil
    @State private var showTools = false
    @State private var toolsSize = CGSize(width: 260, height: 2000)   // размер списка инструментов (для прокрутки)
    @State private var toolsMon: Any?
    @State private var toolsBox = FrameBox()
    @State private var toolsBtnBox = FrameBox()
    @State private var showClip = false
    @State private var showTimers = false
    @ObservedObject private var clipHist = ClipboardHistory.shared
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var modelUpdates = LocalAIUpdates.shared
    @ObservedObject private var cleanDesk = CleanDesktop.shared
    @StateObject private var clipUI = ClipUI()
    // раскрытая папка меню «Инструменты» (одна за раз); «rest» — «Передохни». Обычный @State, значение дублируется в настройки:
    // @AppStorage на части систем не обновлял окно сразу, и папки раскрывались только после повторного открытия «Пуска»
    @State private var openGroup = UserDefaults.standard.string(forKey: "tools.openGroup") ?? ""
    private var restOpen: Bool {
        get { openGroup == "rest" }
        nonmutating set { openGroup = newValue ? "rest" : "" }
    }
    @StateObject private var files = FileSearch()
    @StateObject private var recents = RecentDocs()
    @AppStorage("recent.limit") private var recentLimit = 100
    @AppStorage("ui.coloredIcons") private var coloredIcons = true
    @AppStorage("ui.quickApps") private var quickJSON = ""
    @State private var quickBox = FrameBox()
    @State private var quickDragIdx: Int? = nil
    @State private var quickDragOff = CGSize.zero
    @State private var quickDragOutside = false
    @State private var quickDragCancelled = false
    @StateObject private var quick = QuickAnswer()
    @FocusState private var searchFocused: Bool
    @FocusState private var nameFocused: Bool

    // сворачиваемые разделы общего поиска; «Стикеры» и «Сочетания клавиш» по умолчанию свёрнуты
    @State private var stickersFolded = true
    @State private var hotkeysFolded = true
    @State private var filesFolded = false
    @State private var toolsFolded = true
    @State private var settingsFolded = true

    private var settingHits: [SettingEntry] { searching ? SettingsIndex.hits(query) : [] }

    private struct ToolEntry: Identifiable {
        let id = UUID()
        let title: String
        let symbol: String
        let words: String          // функции и синонимы для поиска
        let open: () -> Void
    }

    /// Все инструменты с описанием функций: общий поиск находит их по названию и по словам
    private var toolEntries: [ToolEntry] {
        [
            ToolEntry(title: T("Файл менеджер"), symbol: "rectangle.split.2x1", words: "сравнить папки сравнение каталогов различия отличия синхронизировать compare folders directories diff sync двухпанельный две панели копировать переместить папки файлы sftp ftp ssh удалённый iphone ipad айфон айпад айпед телефон android кабель usb mtp фото two pane file manager commander") { FilesLauncher.open() },
            ToolEntry(title: T("Очистка мусора"), symbol: "sparkles", words: "кэш кеш мусор остатки удалённых программ журналы корзина освободить место монтаж видео кэш просмотра clean junk cache video montage preview") { store.beginClean() },
            ToolEntry(title: T("Большие и старые файлы"), symbol: "archivebox", words: "большие старые файлы место диск найти крупные давно не открывали big old files") { store.beginBig() },
            ToolEntry(title: T("Дубликаты и похожие фото"), symbol: "square.on.square", words: "дубликаты одинаковые копии похожие фото повторы duplicates similar photos") { store.beginDups() },
            ToolEntry(title: T("Сравнение папок"), symbol: "rectangle.split.2x1", words: "сравнить папки сравнение каталогов различия отличия одинаковые только слева справа новее синхронизировать копировать compare folders directories diff difference sync") { store.beginCompare() },
            ToolEntry(title: T("Анализатор медиафайлов"), symbol: "waveform.and.magnifyingglass", words: "анализ медиа файл видео аудио кодек битрейт ffprobe mediainfo информация о файле разрешение частота кадров дорожки громкость lufs пик клиппинг тишина hdr целостность ошибки метаданные analyzer media info codec loudness silence integrity") { store.beginAnalyzer() },
            ToolEntry(title: T("Разборка медиафайлов (ИИ)"), symbol: "text.badge.checkmark", words: "разборка медиа медиафайлов фото звук оценка видео ии помощник описание главы тайм коды таймкоды пересказ заголовок теги речь расшифровка youtube ютуб chapters timestamps summary description video breakdown ai транскрибация транскрипт субтитры srt vtt docx pdf протокол встречи задачи оглавление разделы перевод очистка чистка текста transcription transcript subtitles minutes translate sections визуальный анализ сцены объекты люди текст в кадре ключевые кадры действия локации места смена плана visual analysis scenes objects people on-screen text key frames") { store.beginReview() },
            ToolEntry(title: T("Теги аудио"), symbol: "music.note.list", words: "теги mp3 flac m4a ogg opus id3 обложка альбом исполнитель название жанр год трек кодировка кракозябры windows-1251 переименовать нумерация редактор тегов tags editor cover artwork artist album title rename") { store.beginTags() },
            ToolEntry(title: T("Рисунок"), symbol: "paintbrush", words: "рисунок рисовалка рисование паинт пэйнт paint ms paint графика редактор картинок растровый кисть карандаш ластик заливка фигуры линия стрелка овал прямоугольник звезда текст пипетка выбор цвета палитра выделение обрезать повернуть отразить размер холста масштаб инвертировать png jpg bmp gif tiff скриншот пометки коррекция фото яркость контраст экспозиция насыщенность фильтры резкость размытие мозаика виньетка перекрасить объём скос перспектива adjust photo brightness contrast saturation filters blur bevel 3d drawing sketch painting brush pencil eraser fill shapes picker crop rotate flip resize canvas zoom invert image editor bitmap") { store.beginDrawing() },
            ToolEntry(title: T("QR-коды"), symbol: "qrcode", words: "qr кюар куар код штрихкод генератор создать ссылка текст wifi вайфай пароль сети визитка контакт vcard почта письмо телефон sms смс событие календарь геоточка карта координаты логотип utm метки svg png pdf barcode generator link contact calendar event location") { store.beginQR() },
            ToolEntry(title: T("UnRAR, UnZip, 7z, GZ…"), symbol: "doc.zipper", words: "архив распаковать разархиватор rar zip 7z gz tar unrar unzip extract archive") { store.beginUnrar() },
            ToolEntry(title: T("Обслуживание"), symbol: "wrench.and.screwdriver", words: "обслуживание dns кэш перестроить spotlight launch services права диска maintenance") { store.beginMaint() },
            ToolEntry(title: T("Анализатор диска"), symbol: "chart.pie", words: "диск место занято папки размер анализ disk analyzer space usage") { store.beginDisk() },
            ToolEntry(title: T("Внешние диски"), symbol: "externaldrive", words: "флешка внешний диск форматировать стереть извлечь usb external drive format erase") { store.beginFormat() },
            ToolEntry(title: T("Загрузка и конвертация"), symbol: "arrow.down.circle", words: "скачать видео ютуб youtube mp3 аудио конвертер конвертировать формат изображения предустановки пресеты готовые настройки киндл kindle читалка fb2 epub книга обложка книги cover точный размер вписать растянуть заполнить ширина высота word docx pdf скан распознавание ocr iphone ipad apple tv youtube telegram whatsapp почта сайт gif download convert presets ffmpeg") { ConvertLauncher.open() },
            ToolEntry(title: T("Видео монтаж"), symbol: "film.stack", words: "монтаж видео редактор звёздные войны графические вставки подложка рваная бумага лента маркер плашка наклонный титр бегущая строка вдаль перспектива склеить склейка нарезка дорожки таймлайн переходы вспышка наложение растворение титры текст звук музыка громкость обрезать разрезать картинка в картинке стабилизация стоп-кадр плавная скорость замедление ускорение шумодав компрессор громкость LUFS solo mute вход выход отметки копировать свойства stabilization freeze frame speed ramp noise reduction compressor loudness дакинг приглушение музыки под голос диктор панорама баланс запись голоса озвучка микрофон ducking pan voice over record microphone предсборка просмотра прогресс сборки кеш скорость сборки аппаратное чтение preview pre-build progress build speed цветокоррекция цветокор колёса цвета тени средние света кривые lut cube таблица цвета осциллограф вектороскоп приборы вторичная коррекция выбор цвета небо кожа трава маска виньетка градиент secondary correction hsl key mask vignette gradient color grading colour wheels lift gamma gain curves waveform vectorscope scopes кеинг хромакей вырезание фона зелёный экран пипетка экспорт chroma key green screen keying свойства файла информация о файле кодек битрейт частота кадров разрешение исходник file properties media info codec bitrate frame rate окна монтажа одно два четыре окна отдельные окна панелей раздельные окна несколько мониторов второй монитор библиотека просмотр свойства монтажный стол separate windows panels multiple monitors second display dual screen detach panels video editor montage timeline tracks transitions titles cut trim merge") { MontageLauncher.open() },
            ToolEntry(title: OfficeApp.document.title, symbol: OfficeApp.document.symbol, words: "офис документ ворд word docx doc текст письмо отчёт статья текстовый редактор процессор печать pdf рецензирование сравнить формулы диктовка office document writer") { OfficeApp.document.open() },
            ToolEntry(title: OfficeApp.table.title, symbol: OfficeApp.table.symbol, words: "офис таблица эксель excel xlsx xls csv книга лист ячейки формулы фильтр сортировка сводная диаграмма график срез карта подбор параметра сравнить книги office table spreadsheet pivot chart") { OfficeApp.table.open() },
            ToolEntry(title: OfficeApp.presentation.title, symbol: OfficeApp.presentation.symbol, words: "офис презентация слайды поверпоинт повер поинт powerpoint pptx показ доклад идеи дизайна анимация переходы office presentation slides slideshow") { OfficeApp.presentation.open() },
            ToolEntry(title: T("Диспетчер задач"), symbol: "chart.bar.xaxis", words: "процессы завершить программу нагрузка процессор память cpu ram task manager activity monitor") { TMWindowController.shared.show() },
            ToolEntry(title: T("Пипетка и линейка"), symbol: "eyedropper", words: "цвет пипетка линейка транспортир угол пиксели hex rgb color picker ruler protractor") { ScreenToolsController.shared.show() },
            ToolEntry(title: T("Сетевые инструменты"), symbol: "network", words: "ip адрес ping пинг трассировка порты dns hosts whois wifi вайфай wi-fi сканер сеть wake on lan соединения network tools traceroute") { NetToolsController.shared.show() },
            ToolEntry(title: T("Обмен файлами по сети"), symbol: "qrcode", words: "передать файлы телефон qr код ftp браузер папка сервер share server") { ShareController.shared.show() },
            ToolEntry(title: T("Стикеры"), symbol: "note.text", words: "заметки записки напоминания заметка sticky notes reminders") { StickersController.shared.show() },
            ToolEntry(title: T("Горячие клавиши"), symbol: "keyboard", words: "сочетания клавиш хоткей клавиатура переназначить справочник shortcuts hotkeys keyboard") { HotkeysController.shared.show() },
            ToolEntry(title: T("Сведения о системе"), symbol: "info.circle", words: "модель серийный номер процессор память батарея macos версия about this mac system info") { SysInfoController.shared.show() },
            ToolEntry(title: T("Закрыть все программы"), symbol: "xmark.circle", words: "завершить все программы выйти quit all apps") { store.beginQuitAll() },
            ToolEntry(title: T("Тетрис"), symbol: "square.grid.3x3.fill", words: "передохни игра game tetris") { RestWindowController.shared.show() },
            ToolEntry(title: T("Косынка"), symbol: "suit.spade.fill", words: "передохни игра карты пасьянс game solitaire") { SolitaireWindowController.shared.show() },
            ToolEntry(title: T("Дурак"), symbol: "suit.club.fill", words: "передохни игра карты game durak") { DurakWindowController.shared.show() },
            ToolEntry(title: T("Реверси"), symbol: "circle.grid.2x2.fill", words: "передохни игра реверси отелло фишки доска game reversi othello") { ReversiWindowController.shared.show() },
            ToolEntry(title: T("Нарды"), symbol: "dice.fill", words: "передохни игра нарды длинные кубики шашки доска game backgammon nardy dice") { NardyWindowController.shared.show() },
            ToolEntry(title: T("Шашки"), symbol: "circle.circle.fill", words: "передохни игра шашки дамка доска русские game checkers draughts") { CheckersWindowController.shared.show() },
            ToolEntry(title: T("Уголки"), symbol: "arrow.up.right.square.fill", words: "передохни игра уголки угол шашки доска диагональ game corners") { CornersWindowController.shared.show() },
            ToolEntry(title: "JezzBall", symbol: "rectangle.split.2x2", words: "передохни игра game") { JezzWindowController.shared.show() },
            ToolEntry(title: "Lode Runner", symbol: "figure.run", words: "передохни игра лодераннер золото охранники лестницы бонусы динамит лазер game lode runner gold guards ladders bonuses dynamite laser") { LodeWindowController.shared.show() },
            ToolEntry(title: "Arcan", symbol: "rectangle.grid.3x2", words: "передохни игра арканоид game") { ArcanWindowController.shared.show() },
            ToolEntry(title: "Diam", symbol: "diamond", words: "передохни игра game") { DiamWindowController.shared.show() },
            ToolEntry(title: "Pacman", symbol: "circle.lefthalf.filled", words: "передохни игра пакман лабиринт привидения бонусы фрукты вишня game pac-man maze ghosts bonuses fruit") { PacmanWindowController.shared.show() },
            ToolEntry(title: T("Мелок"), symbol: "scribble.variable", words: "передохни игра мелок мел мячик корзина фигуры физика головоломка доска game chalk ball basket puzzle physics") { ChalkBallWindowController.shared.show() }
        ]
    }

    private var toolHits: [ToolEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return toolEntries.filter { ShortcutSearch.matches(q, [$0.title, $0.words]) }
    }

    private func foldHeader(_ title: String, count: Int, folded: Binding<Bool>) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.15)) { folded.wrappedValue.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(folded.wrappedValue ? 0 : 90)).foregroundColor(.secondary)
                Text(title).font(.headline)
                if folded.wrappedValue { Text("\(count)").font(.caption).foregroundColor(.secondary) }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Стикеры, в тексте которых есть запрос (не больше восьми, свежие первыми)
    private var stickerHits: [Sticker] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return Array(StickerStore.shared.list.sorted { $0.created > $1.created }
            .filter { s in s.items.contains { $0.text.lowercased().contains(q) } }.prefix(8))
    }

    /// Сочетания из справочника «Горячих клавиш», подходящие под запрос
    private var refHits: [ReferenceHit] { searching ? ShortcutSearch.referenceHits(query) : [] }

    private var showingLinks: Bool { store.currentSelection == webCategory && !searching }
    private var showingRecent: Bool { store.currentSelection == recentCategory && !searching }

    private var linksGrid: some View {
        let current = store.openFolder
        let folder = store.folders.first { $0.id == current }
        let shown = store.sortedLinks(store.links).filter { $0.folder == (folder?.id) }
        return VStack(alignment: .leading, spacing: 10) {
            if folder == nil {
                HStack { Spacer(); sortPicker }
            }
            if let f = folder {
                HStack(spacing: 6) {
                    Button { store.openFolder = nil } label: {
                        Label(T("Сайты"), systemImage: "chevron.left")
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverHighlight(6)
                    .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
                        dropLink(providers, to: nil)
                    }
                    .help(T("Перетащите сайт сюда, чтобы вынести из папки"))
                    Text(f.title).font(.headline)
                    Spacer()
                    sortPicker
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 120), spacing: 8)], spacing: 8) {
                if folder == nil {
                    ForEach(store.folders) { f in
                        FolderCell(folder: f,
                                   previews: store.links.filter { $0.folder == f.id }.prefix(4).map { ($0, store.linkIcon($0)) },
                                   onOpen: { store.openFolder = f.id },
                                   onDropLink: { providers in dropLink(providers, to: f.id) })
                            .contextMenu {
                                Button(T("Переименовать")) { store.folderDraft = FolderDraft(id: f.id, title: f.title) }
                                Button(T("Удалить папку")) { store.deleteFolder(f) }
                            }
                    }
                }
                ForEach(shown) { l in
                    LinkCell(link: l, icon: store.linkIcon(l), custom: store.hasCustomLinkIcon(l), onOpen: { openLink(l) })
                        .onDrag { internalDragProvider("link:\(l.id.uuidString)") }
                        .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
                            dropReorder(providers, before: l.id)
                        }
                        .contextMenu {
                            Button(T("Изменить…")) { store.linkDraft = LinkDraft(id: l.id, title: l.title, url: l.url) }
                            Button(T("Сменить иконку…")) { store.chooseIcon(for: l) }
                            if store.hasCustomLinkIcon(l) {
                                Button(T("Вернуть исходную иконку")) { store.resetIcon(l) }
                            }
                            if !store.folders.isEmpty {
                                Menu(T("Переместить в папку")) {
                                    ForEach(store.folders.filter { $0.id != l.folder }) { f in
                                        Button(f.title) { store.moveLink(l.id, to: f.id) }
                                    }
                                }
                            }
                            if l.folder != nil {
                                Button(T("Вынести из папки")) { store.moveLink(l.id, to: nil) }
                            }
                            Button(T("Удалить")) { store.deleteLink(l) }
                        }
                }
                AddLinkCell { store.linkDraft = LinkDraft(id: nil, title: "", url: "", folder: folder?.id) }
                    .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
                        dropReorder(providers, before: nil, folder: folder?.id)
                    }
                if folder == nil {
                    AddFolderCell { store.folderDraft = FolderDraft(id: nil, title: "") }
                }
            }
            if store.links.isEmpty && store.folders.isEmpty {
                Text(T("Быстрый доступ к сайтам: нажмите «Добавить сайт»."))
                    .font(.callout).foregroundColor(.secondary).padding(.top, 8)
            }
        }
        .padding(14)
        .onAppear { store.ensureIcons() }
    }

    /// Вкладка «Недавние»: 100 последних документов
    private var recentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                Text(T("Показывать")).font(.caption).foregroundColor(.secondary)
                Picker("", selection: Binding(get: { recentLimit }, set: { recentLimit = $0; recents.refresh() })) {
                    ForEach([25, 50, 100, 200], id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 190)
            }
            .padding(.horizontal, 6).padding(.bottom, 4)
            if recents.hits.isEmpty {
                if recents.loaded {
                    Text(T("Недавних документов пока нет")).font(.callout).foregroundColor(.secondary).padding(16)
                }
            } else {
                ForEach(0..<4, id: \.self) { sec in
                    let items = recents.hits.filter { RecentDocs.section($0.used) == sec }
                    if !items.isEmpty {
                        Text(RecentDocs.sectionTitle(sec)).font(.caption.weight(.semibold)).foregroundColor(.secondary)
                            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
                        ForEach(items) { h in FileRow(hit: h, onOpen: { openFile(h) }) }
                    }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .onAppear { recents.refresh() }
    }

    /// Переключатель порядка значков
    private var sortPicker: some View {
        Picker("", selection: Binding(get: { store.linkSort }, set: { store.setLinkSort($0) })) {
            Text(T("Вручную")).tag("manual")
            Text(T("А–Я")).tag("alpha")
            Text(T("Частые")).tag("usage")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 250)
        .help(T("Порядок значков. Чтобы расставить вручную, перетащите значок на другой: он встанет перед ним"))
    }

    /// Перетаскивание сайта на другой сайт (встанет перед ним) или на плитку «Добавить сайт» (встанет в конец)
    private func dropReorder(_ providers: [NSItemProvider], before target: UUID?, folder: UUID? = nil) -> Bool {
        guard let p = providers.first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let ns = obj as? NSString else { return }
            let str = String(ns)
            guard str.hasPrefix("link:"), let id = UUID(uuidString: String(str.dropFirst(5))) else { return }
            DispatchQueue.main.async {
                if let t = target { store.reorder(id, before: t) } else { store.moveLinkToEnd(id, folder: folder) }
            }
        }
        return true
    }

    /// Перетаскивание сайта на папку (или на «назад», чтобы вынести из папки)
    private func dropLink(_ providers: [NSItemProvider], to folder: UUID?) -> Bool {
        guard let p = providers.first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let ns = obj as? NSString else { return }
            let str = String(ns)
            guard str.hasPrefix("link:"), let id = UUID(uuidString: String(str.dropFirst(5))) else { return }
            DispatchQueue.main.async { store.moveLink(id, to: folder) }
        }
        return true
    }

    private func openLink(_ l: WebLink) {
        if let u = Store.normalizedURL(l.url) { NSWorkspace.shared.open(u) }
        store.registerOpen(l.id)
        close()
    }

    private var visibleApps: [AppItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            return store.apps.filter { a in
                a.name.localizedCaseInsensitiveContains(q) || a.aliases.contains { $0.localizedCaseInsensitiveContains(q) }
            }
        }
        let sel = store.currentSelection
        if sel == allCategory { return store.apps }
        return store.apps.filter { store.category(of: $0) == sel }
    }

    var body: some View {
        VStack(spacing: 0) {
        DragBar()
        HStack(spacing: 0) {
            sidebar.frame(width: 236)
            Divider()
            VStack(spacing: 0) {
                // своя рамка вокруг поля: крестик очистки стоит рядом с полем ввода, а не поверх него,
                // поэтому над ним обычная стрелка, а не «палочка» ввода
                HStack(spacing: 4) {
                    TextField(T("Поиск"), text: $query)
                        .id(searchGen)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .disabled(overlayOpen)
                        .onChange(of: overlayOpen) { open in
                            if open {
                                searchFocused = false
                                NSApp.keyWindow?.makeFirstResponder(nil)
                            }
                        }
                        .onChange(of: query) { q in
                            files.update(q)
                            quick.update(q)
                        }
                        .onSubmit {
                            if let first = visibleApps.first { launch(first) }
                            else if let a = quick.item { copyToPasteboard(a.copy); close() }
                            // документы из результатов поиска по Enter не открываются: только мышью
                        }
                    if !query.isEmpty {
                        Button {
                            clearSearch()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                                .padding(2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(T("Очистить поиск"))
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .mInset(focused: searchFocused)          // оформление как в «Монтаже» (на пробу)
                .padding([.top, .horizontal], 14)
                HStack {
                    Text(searching ? T("Результаты поиска") : T(store.currentSelection))
                        .font(.headline)
                    Spacer()
                    if store.keepAwake {
                        Text(T("Не давать компьютеру уснуть"))
                            .font(.caption).foregroundColor(.accentColor).lineLimit(1)
                    }
                    Button { (NSApp.delegate as? AppDelegate)?.openSettings() } label: {
                        Image(systemName: "gearshape.2")
                            .padding(5).contentShape(Rectangle())
                            .overlay(alignment: .topTrailing) {
                                if updater.availableVersion != nil || !modelUpdates.outdated.isEmpty { Circle().fill(Color.orange).frame(width: 8, height: 8) }
                            }
                    }
                    .buttonStyle(.plain)
                    .hoverHighlight(6)
                    .foregroundColor(.secondary)
                    .help(T("Настройки StartForMac"))
                    if store.headerShowAwake {
                    Button { store.setKeepAwake(!store.keepAwake) } label: {
                        Image(systemName: store.keepAwake ? "cup.and.saucer.fill" : "cup.and.saucer")
                            .padding(5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverHighlight(6)
                    .foregroundColor(store.keepAwake ? .accentColor : .secondary)
                    .help(store.keepAwake ? T("Компьютер не уснёт — нажмите, чтобы отключить") : T("Не давать компьютеру уснуть"))
                    }
                    if store.headerShowTimer { TimersHeaderButton(open: $showTimers) }
                    if store.headerShowCalc {
                    Button { CalcWindowController.shared.show() } label: {
                        Image(systemName: "plusminus.circle")
                            .padding(5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverHighlight(6)
                    .foregroundColor(.secondary)
                    .help(T("Калькулятор"))
                    }
                    if clipHist.enabled && store.headerShowClip {
                        Button { showClip.toggle() } label: {
                            Image(systemName: "doc.on.clipboard")
                                .padding(5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverHighlight(6)
                        .foregroundColor(showClip ? .accentColor : .secondary)
                        .help(T("Буфер обмена"))
                    }
                    Button { store.showPermissions = true } label: {
                        Image(systemName: store.permissionsOK ? "lock.shield" : "exclamationmark.shield")
                            .padding(5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverHighlight(6)
                    .foregroundColor(store.permissionsOK ? .secondary : .orange)
                    .help(store.permissionsOK ? T("Разрешения") : T("Не все разрешения выданы — нажмите, чтобы настроить"))
                    if cleanDesk.enabled {
                        Button { CleanDesktop.shared.create() } label: {
                            Image(systemName: "plus")
                                .padding(5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverHighlight(6)
                        .foregroundColor(.secondary)
                        .disabled(cleanDesk.busy)
                        .help(T("Новый чистый рабочий стол"))
                    }
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                ScrollView {
                  VStack(alignment: .leading, spacing: 0) {
                    if searching, let a = quick.item {
                        QuickAnswerCard(item: a, onCopied: {}).padding(.horizontal, 14).padding(.top, 14)
                    }
                    if showingLinks {
                        linksGrid
                    } else if showingRecent {
                        recentList
                    } else if !searching {
                    ArrangeableAppGrid(apps: visibleApps, category: store.currentSelection) { app in
                        AppCell(app: app, icon: store.icon(for: app), onOpen: { launch(app) })
                            .contextMenu { appMenu(app) }
                    }
                    .id(store.currentSelection)
                    .padding(14)
                    } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 120), spacing: 8)], spacing: 8) {
                        ForEach(visibleApps) { app in
                            AppCell(app: app, icon: store.icon(for: app), onOpen: { launch(app) })
                                .onDrag { internalDragProvider(app.id) }
                                .contextMenu { appMenu(app) }
                        }
                    }
                    .padding(14)
                    }
                    if searching, !stickerHits.isEmpty {
                        foldHeader(T("Стикеры"), count: stickerHits.count, folded: $stickersFolded)
                            .padding(.horizontal, 16).padding(.top, visibleApps.isEmpty ? 2 : 4).padding(.bottom, 4)
                        if !stickersFolded {
                        VStack(spacing: 0) {
                            ForEach(stickerHits) { st in
                                StickerSearchRow(sticker: st, query: query) {
                                    StickersController.shared.show(focus: st.id)
                                    close()
                                }
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 8)
                        }
                    }
                    if searching, !settingHits.isEmpty {
                        foldHeader(T("Настройки"), count: settingHits.count, folded: $settingsFolded)
                            .padding(.horizontal, 16).padding(.top, visibleApps.isEmpty ? 2 : 4).padding(.bottom, 4)
                        if !settingsFolded {
                        VStack(spacing: 0) {
                            ForEach(settingHits) { st in
                                Button {
                                    SettingsNavigator.shared.go(tab: st.tab, section: st.section)
                                    close()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "gearshape").foregroundColor(.secondary).frame(width: 22)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(st.title).font(.system(size: 13)).lineLimit(1)
                                            Text(st.tabTitle + " ▸ " + st.section).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 8)
                        }
                    }
                    if searching, !toolHits.isEmpty {
                        foldHeader(T("Инструменты"), count: toolHits.count, folded: $toolsFolded)
                            .padding(.horizontal, 16).padding(.top, visibleApps.isEmpty ? 2 : 4).padding(.bottom, 4)
                        if !toolsFolded {
                        VStack(spacing: 0) {
                            ForEach(toolHits) { t in
                                Button {
                                    t.open()
                                    close()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: t.symbol).foregroundColor(.secondary).frame(width: 22)
                                        Text(t.title).font(.system(size: 13)).lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 8)
                        }
                    }
                    if searching, !refHits.isEmpty {
                        foldHeader(T("Сочетания клавиш"), count: refHits.count, folded: $hotkeysFolded)
                            .padding(.horizontal, 16).padding(.top, visibleApps.isEmpty ? 2 : 4).padding(.bottom, 4)
                        if !hotkeysFolded {
                        VStack(spacing: 0) {
                            ForEach(refHits) { h in
                                Button {
                                    HotkeysController.shared.showReference(app: h.appIndex, query: query)
                                    close()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "keyboard").foregroundColor(.secondary).frame(width: 22)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(h.item.title).font(.system(size: 13)).lineLimit(1)
                                            Text(h.app).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 8)
                                        Text(h.item.chord).font(.system(.body, design: .monospaced)).foregroundColor(.secondary)
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 8)
                        }
                    }
                    if searching && !files.hits.isEmpty {
                        foldHeader(T("Файлы и папки"), count: files.hits.count, folded: $filesFolded)
                            .padding(.horizontal, 16).padding(.top, visibleApps.isEmpty ? 2 : 4).padding(.bottom, 4)
                        if !filesFolded {
                        VStack(spacing: 0) {
                            ForEach(files.hits) { h in FileRow(hit: h, onOpen: { openFile(h) }) }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 12)
                        }
                    }
                  }
                }
            }
        }
        }
        .frame(minWidth: minWindowSize.width, maxWidth: maxWindowSize.width,
               minHeight: minWindowSize.height, maxHeight: maxWindowSize.height)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            // меню инструментов: клик в любом месте окна мимо меню закрывает его
            if showTools {
                GeometryReader { geo in
                    ZStack(alignment: .bottomLeading) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { showTools = false }
                        // меню над кнопкой «Инструменты»: левый край на уровне рамки быстрых вызовов (отступ 12 от края колонки шириной 236);
                        // высота по числу пунктов, но не выше окна «Пуска» (небольшой отступ сверху), дальше прокрутка
                        toolsMenu(maxHeight: max(120, geo.size.height - 82 - 8))
                            .background(FrameReader(box: toolsBox))
                            .padding(.leading, 12)
                            .frame(width: 236, alignment: .leading)
                            .padding(.bottom, 82)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if showTimers { TimersOverlay(close: { showTimers = false }) }
        }
        .overlay(alignment: .topTrailing) {
            if showClip && clipHist.enabled {
                ZStack(alignment: .topTrailing) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { showClip = false }
                    ClipListView(history: clipHist, ui: clipUI, pasteMode: false) { item in
                        clipHist.copy(item)
                        showClip = false
                    }
                    .background(VisualEffect())
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(radius: 12)
                    .padding(.top, 90).padding(.trailing, 14)
                }
            }
        }
        .overlay {
            if let m = store.uninstall { UninstallOverlay(model: m, store: store).mToolStyle() }
            if let q = store.quitAll { QuitAllOverlay(model: q, store: store).mToolStyle() }
            if let d = store.folderDraft { FolderEditorOverlay(draft: d, store: store).mToolStyle().id(d.key) }
            if let n = store.styleEditing { CategoryStyleOverlay(name: n, store: store).mToolStyle().id(n) }
            if let d = store.linkDraft { LinkEditorOverlay(draft: d, store: store).mToolStyle().id(d.key) }
            if let pr = store.pwRequest, store.pwTool == nil { PasswordOverlay(request: pr, store: store).mToolStyle() }
            if store.showPermissions { PermissionsOverlay(store: store).mToolStyle() }
        }
        .overlay(alignment: .bottom) { dropBanner }
        .onExitCommand { close() }
        .onChange(of: openGroup) { UserDefaults.standard.set($0, forKey: "tools.openGroup") }
        .onChange(of: showTools) { on in
            if let m = toolsMon { NSEvent.removeMonitor(m); toolsMon = nil }
            guard on else { return }
            // клик где угодно мимо меню (в том числе по свободному месту сетки) закрывает «Инструменты»
            toolsMon = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in
                let h = e.window?.contentView?.bounds.height ?? 0
                let pt = CGPoint(x: e.locationInWindow.x, y: h - e.locationInWindow.y)
                if !toolsBox.r.contains(pt) && !toolsBtnBox.r.contains(pt) {
                    DispatchQueue.main.async { showTools = false }
                }
                return e
            }
        }
        .id(store.language)
        .onReceive(store.$showTick) { _ in
            // строка поиска не сбрасывается при сворачивании и повторном открытии «Пуска» — только кнопкой очистки
            editingOriginal = nil
            showTools = false
            store.linkDraft = nil
            store.folderDraft = nil
            store.styleEditing = nil
            store.openFolder = nil
            store.showSettings = false
            if store.currentSelection == recentCategory { recents.refresh() }
            if store.quitAll?.stage != .working { store.quitAll = nil }
            store.minimize?.cancelRecording()
            if store.uninstall?.stage != .working { store.uninstall = nil }
            DispatchQueue.main.async { searchFocused = true }
        }
    }

    private var overlayOpen: Bool {
        store.quitAll != nil || store.showSettings || store.linkDraft != nil || store.folderDraft != nil || store.styleEditing != nil
            || store.uninstall != nil
    }

    // Боковая панель

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    categoryRow(recentCategory)
                    categoryRow(webCategory)
                    // тонкая полупрозрачная черта, не доходящая до краёв
                    Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 1)
                        .padding(.horizontal, 14).padding(.vertical, 3)
                    categoryRow(allCategory)
                    ForEach(store.categoryList, id: \.self) { categoryRow($0) }
                    if editingOriginal == "" { nameField }
                }
                .padding(10)
            }
            Divider()
            VStack(spacing: 10) {
                VStack(spacing: 0) {              // «Новая категория» и «Свернуть все окна» вплотную, освободившееся место отдано списку категорий
                Button {
                    beginEdit("", text: "")
                } label: {
                    Label(T("Новая категория"), systemImage: "plus.circle")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(7)
                .help(T("Создать свою категорию"))

                if store.menuShowMinimize {
                Button {
                    store.minimize?.minimizeOnly()
                } label: {
                    Label(T("Свернуть все окна"), systemImage: "rectangle.bottomhalf.inset.filled")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(7)
                .help(T("Свернуть окна всех программ. Повторное нажатие их не разворачивает"))

                }

                if store.menuShowStickers {
                Button {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { StickerManager.shared.beginSpotlight() }
                } label: {
                    Label(T("Показать стикеры"), systemImage: "note.text")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(7)
                .help(T("Затемнить экран и вывести наклеенные стикеры поверх всех окон. Выход — Esc"))
                }

                if store.menuShowHotkeys {
                Button {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { HotkeysTool.showApp() }
                } label: {
                    Label(T("Горячие клавиши программы"), systemImage: "keyboard")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(7)
                .help(T("Показать сочетания клавиш программы, которая сейчас на переднем плане"))
                }

                if store.menuShowLock {
                Button {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { ScreenLock.lock() }
                } label: {
                    Label(T("Заблокировать экран"), systemImage: "lock")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(7)
                .help(T("Заблокировать экран Mac (как ⌃⌘Q)"))
                }

                if store.menuShowPower {
                Button {
                    PowerMenu.show()   // меню открывается выше курсора; окно «Пуска» остаётся открытым
                } label: {
                    Label(T("Выключить / Перезагрузить"), systemImage: "power")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(7)
                .help(T("Перезагрузить, выключить или перевести Mac в сон"))
                }
                }

                // быстрые вызовы программ слева (в рамке, их можно заменить), «Инструменты» — справа у края
                HStack(spacing: 0) {
                    quickBlock
                    Spacer(minLength: 0)
                    toolsButton
                }
            }
            .padding(12)
        }
        .background(Color.primary.opacity(0.04))
    }

    // MARK: Быстрые вызовы программ внизу панели

    private static let quickDefaults = ["com.apple.Terminal", "com.apple.ActivityMonitor",
                                        "com.apple.AppStore", "com.apple.systempreferences"]
    private static let quickInfo: [String: (String, String)] = [
        "com.apple.Terminal": ("Терминал", "terminal"),
        "com.apple.ActivityMonitor": ("Мониторинг системы", "waveform.path.ecg"),
        "com.apple.AppStore": ("App Store", "bag"),
        "com.apple.systempreferences": ("Системные настройки", "gearshape")]
    private static let quickMax = 5

    private var quickList: [String] {
        if let d = quickJSON.data(using: .utf8), let a = try? JSONDecoder().decode([String].self, from: d) { return a }
        return RootView.quickDefaults
    }

    private func setQuick(_ a: [String]) {
        if let d = try? JSONEncoder().encode(a), let s = String(data: d, encoding: .utf8) { quickJSON = s }
    }

    /// Выбор программы для быстрого вызова (окно «Пуск» на время выбора не прячется)
    private func pickQuickApp() -> String? {
        Store.suppressAutoHide = true
        let panel = NSOpenPanel()
        panel.title = T("Выберите программу")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [UTType.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // окно «Пуск» стоит выше обычных окон (уровень floating) и закрыло бы панель выбора, поэтому на время выбора опускаем его
        let popups = NSApp.windows.compactMap { $0 as? PopupWindow }
        let saved = popups.map { $0.level }
        popups.forEach { $0.level = .normal }
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        let ok = panel.runModal() == .OK
        for (w, l) in zip(popups, saved) { w.level = l }
        Store.suppressAutoHide = false
        popups.first?.makeKeyAndOrderFront(nil)
        return ok ? panel.url?.path : nil
    }

    private func quickIcon(_ e: String) -> NSImage {
        if e.hasPrefix("/") { return NSWorkspace.shared.icon(forFile: e) }
        return bundleIcon(e, RootView.quickInfo[e]?.1 ?? "app")
    }

    private func quickTitle(_ e: String) -> String {
        if e.hasPrefix("/") {
            return FileManager.default.displayName(atPath: e).replacingOccurrences(of: ".app", with: "")
        }
        return T(RootView.quickInfo[e]?.0 ?? e)
    }

    private func openQuick(_ e: String) {
        if e.hasPrefix("/") {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: e),
                                               configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            close()
        } else { openBundle(e) }
    }

    private var quickBlock: some View {
        let list = quickList
        return HStack(spacing: 2) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, e in
                Image(nsImage: quickIcon(e)).resizable().frame(width: 24, height: 24)
                    .padding(4)
                    .contentShape(Rectangle())
                    .hoverHighlight(8)
                    .opacity(quickDragIdx == i && quickDragOutside ? 0.35 : 1)
                    .offset(quickDragIdx == i ? quickDragOff : .zero)
                    .zIndex(quickDragIdx == i ? 1 : 0)
                    .onTapGesture { openQuick(e) }
                    // потянули за рамку и отпустили — значок убирается
                    .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                        .onChanged { v in
                            // вышли за пределы окна «Пуск» — значок «отпускается» и возвращается на место, ничего не меняется
                            if quickOutsideWindow(v.location) || quickDragCancelled {
                                quickDragCancelled = true
                                quickDragIdx = nil; quickDragOff = .zero; quickDragOutside = false
                                return
                            }
                            quickDragIdx = i
                            quickDragOff = v.translation
                            quickDragOutside = !quickBox.r.insetBy(dx: -6, dy: -6).contains(v.location)
                        }
                        .onEnded { v in
                            let cancelled = quickDragCancelled
                            let out = !quickBox.r.insetBy(dx: -6, dy: -6).contains(v.location)
                            quickDragIdx = nil; quickDragOff = .zero; quickDragOutside = false; quickDragCancelled = false
                            if out && !cancelled && !quickOutsideWindow(v.location) {
                                var a = list; if i < a.count { a.remove(at: i); setQuick(a) }
                            }
                        })
                    .help(quickTitle(e))
                .contextMenu {
                    Button(T("Заменить на другую программу…")) {
                        if let p = pickQuickApp() { var a = list; a[i] = p; setQuick(a) }
                    }
                    Button(T("Убрать")) { var a = list; a.remove(at: i); setQuick(a) }
                    Button(T("Вернуть набор по умолчанию")) { quickJSON = "" }
                }
            }
            if list.count < RootView.quickMax {
                Button {
                    if let p = pickQuickApp() { setQuick(list + [p]) }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(8)
                .help(T("Добавить программу в быстрые вызовы"))
            }
        }
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(FrameReader(box: quickBox))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .stroke(Color.primary.opacity(0.18), lineWidth: 1))
        // программу из списка «Пуска» (или .app из Finder) можно бросить на рамку или на «+»
        .onDrop(of: [UTType.plainText, UTType.fileURL], isTargeted: nil) { providers in dropQuick(providers) }
    }

    /// Точка (в координатах окна, начало слева сверху) лежит за пределами окна «Пуск»
    private func quickOutsideWindow(_ p: CGPoint) -> Bool {
        guard let b = NSApp.windows.compactMap({ $0 as? PopupWindow }).first?.contentView?.bounds else { return false }
        return p.x < 0 || p.y < 0 || p.x > b.width || p.y > b.height
    }

    private func addQuick(path: String) {
        var a = quickList
        if a.contains(path) || a.count >= RootView.quickMax { if a.count >= RootView.quickMax { NSSound.beep() }; return }
        a.append(path)
        setQuick(a)
    }

    private func dropQuick(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first else { return false }
        if p.canLoadObject(ofClass: NSString.self) {
            _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                guard let ns = obj as? NSString else { return }
                let id = String(ns)
                if id.hasPrefix("link:") { return }
                DispatchQueue.main.async {
                    if let app = store.apps.first(where: { $0.id == id }) { addQuick(path: app.path) }
                }
            }
            return true
        }
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            guard let url = url, url.pathExtension == "app" else { return }
            DispatchQueue.main.async { addQuick(path: url.path) }
        }
        return true
    }

    /// Кнопка «Инструменты» — всегда справа у края, не заменяется
    private var toolsButton: some View {
        // Инструменты: меню открывается выше кнопки (см. toolsMenu)
        Button { showTools.toggle() } label: {
            // значок в том же стиле, что у «Системных настроек»: скруглённый квадрат с градиентом и белым знаком
            ZStack {
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.38, green: 0.68, blue: 1.0),
                                                  Color(red: 0.04, green: 0.40, blue: 0.95)],
                                         startPoint: .top, endPoint: .bottom))
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
            }
            // у настоящих значков macOS есть прозрачные поля, поэтому наш квадрат чуть меньше рамки 24×24
            .frame(width: 21, height: 21)
            .frame(width: 24, height: 24)
            .padding(4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(FrameReader(box: toolsBtnBox))
        .hoverHighlight(8)
        .help(T("Инструменты"))
    }

    /// Меню инструментов: появляется над кнопкой. Новые инструменты добавляем сюда.
    private func toolsMenu(maxHeight: CGFloat) -> some View {
        ScrollViewReader { proxy in
        ScrollView(.vertical, showsIndicators: true) {
            toolsList
                .fixedSize(horizontal: false, vertical: true)      // высота ровно по содержимому
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { setToolsSize(g.size) }
                        .onChange(of: g.size) { setToolsSize($0) }
                })
        }
        // список открывается прокрученным к последней строке (она рядом с кнопкой), а не к первой
        .onAppear {
            for d in [0.05, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + d) { proxy.scrollTo("toolsBottom", anchor: .bottom) }
            }
        }
        }
        .frame(width: toolsSize.width, height: min(toolsSize.height, maxHeight))
        // меню «Инструменты» — карточка с тонким контуром, бликом и мягкой тенью, как в «Монтаже» (на пробу)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MTheme.panel))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LinearGradient(colors: [MTheme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75).padding(0.75))
        .shadow(color: MTheme.shadow, radius: 8, y: 2)
        .shadow(color: MTheme.shadow.opacity(0.5), radius: 0.6, y: 0.5)
    }

    private func setToolsSize(_ sz: CGSize) {
        guard sz.width > 0, sz.height > 0, sz != toolsSize else { return }
        DispatchQueue.main.async { toolsSize = sz }
    }

    /// Папка в меню «Инструменты»: открыта одна за раз, при закрытии меню сворачивается
    private func toolGroup<C: View>(_ id: String, _ title: String, _ symbol: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ToolRow(title: title, symbol: openGroup == id ? "chevron.down" : symbol, open: openGroup == id) { openGroup = openGroup == id ? "" : id }
            if openGroup == id { groupBox { content() } }
        }
    }

    /// Тело раскрытой папки: свой фон, отступ и тонкая линия слева, чтобы пункты не сливались с заголовками
    private func groupBox<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .padding(.leading, 18).padding(.trailing, 3).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(Rectangle().fill(Color.accentColor.opacity(0.4)).frame(width: 0.5).padding(.vertical, 8).padding(.leading, 9), alignment: .leading)
            .padding(.top, 1).padding(.bottom, 4)
    }

    private var toolsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ToolRow(title: T("Передохни"), symbol: restOpen ? "chevron.down" : "gamecontroller", open: restOpen) {
                restOpen.toggle()
            }
            if restOpen {
                groupBox {
                ToolRow(title: T("Тетрис"), symbol: "square.grid.3x3.fill") {
                    showTools = false
                    RestWindowController.shared.show()
                }
                ToolRow(title: T("Косынка"), symbol: "suit.spade.fill") {
                    showTools = false
                    SolitaireWindowController.shared.show()
                }
                ToolRow(title: T("Дурак"), symbol: "suit.club.fill") {
                    showTools = false
                    DurakWindowController.shared.show()
                }
                ToolRow(title: T("Реверси"), symbol: "circle.grid.2x2.fill") {
                    showTools = false
                    ReversiWindowController.shared.show()
                }
                ToolRow(title: T("Нарды"), symbol: "dice.fill") {
                    showTools = false
                    NardyWindowController.shared.show()
                }
                ToolRow(title: T("Шашки"), symbol: "circle.circle.fill") {
                    showTools = false
                    CheckersWindowController.shared.show()
                }
                ToolRow(title: T("Уголки"), symbol: "arrow.up.right.square.fill") {
                    showTools = false
                    CornersWindowController.shared.show()
                }
                ToolRow(title: "JezzBall", symbol: "rectangle.split.2x2") {
                    showTools = false
                    JezzWindowController.shared.show()
                }
                ToolRow(title: "Lode Runner", symbol: "figure.run") {
                    showTools = false
                    LodeWindowController.shared.show()
                }
                ToolRow(title: "Arcan", symbol: "rectangle.grid.3x2") {
                    showTools = false
                    ArcanWindowController.shared.show()
                }
                ToolRow(title: "Diam", symbol: "diamond") {
                    showTools = false
                    DiamWindowController.shared.show()
                }
                ToolRow(title: "Pacman", symbol: "circle.lefthalf.filled") {
                    showTools = false
                    PacmanWindowController.shared.show()
                }
                ToolRow(title: T("Мелок"), symbol: "scribble.variable") {
                    showTools = false
                    ChalkBallWindowController.shared.show()
                }
                }
            }
            toolGroup("files", T("Файлы и диск"), "folder") {
                ToolRow(title: T("Файл менеджер"), symbol: "rectangle.split.2x1") {
                    showTools = false
                    FilesLauncher.open()
                }
                ToolRow(title: T("Большие и старые файлы"), symbol: "archivebox") {
                    showTools = false
                    store.beginBig()
                }
                ToolRow(title: T("Дубликаты и похожие фото"), symbol: "square.on.square") {
                    showTools = false
                    store.beginDups()
                }
                ToolRow(title: T("Сравнение папок"), symbol: "rectangle.split.2x1") {
                    showTools = false
                    store.beginCompare()
                }
                ToolRow(title: T("UnRAR, UnZip, 7z, GZ…"), symbol: "doc.zipper") {
                    showTools = false
                    store.beginUnrar()
                }
                ToolRow(title: T("Анализатор диска"), symbol: "chart.pie") {
                    showTools = false
                    store.beginDisk()
                }
                ToolRow(title: T("Внешние диски"), symbol: "externaldrive") {
                    showTools = false
                    store.beginFormat()
                }
            }
            toolGroup("media", T("Медиа"), "play.rectangle") {
                ToolRow(title: T("Теги аудио"), symbol: "music.note.list") {
                    showTools = false
                    store.beginTags()
                }
                ToolRow(title: T("Анализатор медиафайлов"), symbol: "waveform.and.magnifyingglass") {
                    showTools = false
                    store.beginAnalyzer()
                }
                ToolRow(title: T("Разборка медиафайлов (ИИ)"), symbol: "text.badge.checkmark") {
                    showTools = false
                    store.beginReview()
                }
                ToolRow(title: T("Рисунок"), symbol: "paintbrush") {
                    showTools = false
                    store.beginDrawing()
                }
                ToolRow(title: T("Загрузка и конвертация"), symbol: "arrow.down.circle") {
                    showTools = false
                    ConvertLauncher.open()
                }
                ToolRow(title: T("Видео монтаж"), symbol: "film.stack") {
                    showTools = false
                    MontageLauncher.open()
                }
            }
            toolGroup("office", T("Офис"), "briefcase") {
                ForEach(OfficeApp.allCases, id: \.self) { a in
                    ToolRow(title: a.title, symbol: a.symbol) {
                        showTools = false
                        a.open()
                    }
                }
            }
            toolGroup("system", T("Система"), "gearshape.2") {
                ToolRow(title: T("Очистка мусора"), symbol: "sparkles") {
                    showTools = false
                    store.beginClean()
                }
                ToolRow(title: T("Обслуживание"), symbol: "wrench.and.screwdriver") {
                    showTools = false
                    store.beginMaint()
                }
                ToolRow(title: T("Диспетчер задач"), symbol: "chart.bar.xaxis") {
                    showTools = false
                    TMWindowController.shared.show()
                }
                ToolRow(title: T("Сведения о системе"), symbol: "info.circle") {
                    showTools = false
                    SysInfoController.shared.show()
                }
                ToolRow(title: T("Закрыть все программы"), symbol: "xmark.circle") {
                    showTools = false
                    store.beginQuitAll()
                }
                ToolRow(title: T("Горячие клавиши"), symbol: "keyboard") {
                    showTools = false
                    HotkeysController.shared.show()
                }
            }
            toolGroup("net", T("Сеть"), "antenna.radiowaves.left.and.right") {
                ToolRow(title: T("Сетевые инструменты"), symbol: "network") {
                    showTools = false
                    NetToolsController.shared.show()
                }
                ToolRow(title: T("Обмен файлами по сети"), symbol: "qrcode") {
                    showTools = false
                    ShareController.shared.show()
                }
            }
            toolGroup("screen", T("Экран и заметки"), "rectangle.on.rectangle") {
                ToolRow(title: T("Пипетка и линейка"), symbol: "eyedropper") {
                    showTools = false
                    ScreenToolsController.shared.show()
                }
                ToolRow(title: T("Стикеры"), symbol: "note.text") {
                    showTools = false
                    StickersController.shared.show()
                }
                ToolRow(title: T("QR-коды"), symbol: "qrcode") {
                    showTools = false
                    store.beginQR()
                }
            }
            .id("toolsBottom")
        }
        .padding(6)
        .frame(width: 280, alignment: .leading)
        .fixedSize()
    }

    private var nameField: some View {
        TextField(T("Название"), text: $draft)
            .textFieldStyle(MFieldStyle())
            .focused($nameFocused)
            .onSubmit { commitEdit() }
            .onChange(of: nameFocused) { focused in if !focused { commitEdit() } }
    }

    @ViewBuilder
    private func categoryRow(_ name: String) -> some View {
        if editingOriginal == name {
            nameField
        } else {
            let isCustom = store.customCategories.contains(name)
            let isSelected = store.currentSelection == name && !searching
            let isDropTarget = dropTarget == name && name != allCategory
            HStack(spacing: 8) {
                CategoryIconView(name: name, colored: coloredIcons, style: store.catStyles[name])
                Text(T(name)).lineLimit(1)
                Spacer()
                if name != recentCategory { Text("\(store.count(in: name))").font(.caption).foregroundColor(.secondary) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            // выбранная категория — приподнятая плашка, как сегмент в «Монтаже», но полупрозрачная: на прозрачном фоне окна не слепит
            .background(Group {
                if isDropTarget { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.opacity(0.4)) }
                else if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LinearGradient(colors: [MTheme.raisedTop, MTheme.raisedBottom], startPoint: .top, endPoint: .bottom))
                        .opacity(0.58)
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75))
                        .shadow(color: MTheme.shadow, radius: 1, x: 0, y: 0.8)
                }
            })
            .overlay(RoundedRectangle(cornerRadius: 7)
                .stroke(Color.accentColor, lineWidth: isDropTarget ? 2 : 0))
            .hoverHighlight(7)
            .contentShape(Rectangle())
            .onTapGesture { store.selected = name; clearSearch() }
            .contextMenu {
                if isCustom {
                    Button(T("Переименовать")) { beginEdit(name, text: name) }
                    Button(T("Значок и цвет")) { store.styleEditing = name }
                    Button(T("Удалить категорию")) { store.deleteCategory(name) }
                }
            }
            .onDrop(of: [UTType.plainText],
                    isTargeted: Binding(
                        get: { dropTarget == name },
                        set: { on in
                            if on { if name != webCategory && name != recentCategory { dropTarget = name } }
                            else if dropTarget == name { dropTarget = nil }
                        })) { providers in
                if name == webCategory || name == recentCategory { return false }
                return handleDrop(providers, to: name)
            }
        }
    }

    @ViewBuilder
    private func appMenu(_ app: AppItem) -> some View {
        Menu(T("Переместить в категорию")) {
            ForEach(store.assignableCategories, id: \.self) { c in
                Button(T(c)) { store.assign(app, to: c) }
            }
        }
        if store.assignments[app.id] != nil {
            Button(T("Вернуть в автоматическую категорию")) { store.resetAssignment(app) }
        }
        Button(T("Сменить иконку…")) { store.chooseIcon(for: app) }
        if store.hasCustomIcon(app) {
            Button(T("Вернуть исходную иконку")) { store.resetIcon(app) }
        }
        if !searching && AppGridLayout.shared.isArranged(store.currentSelection) {
            Button(T("Расставить по алфавиту…")) { AppGridLayout.shared.askReset = store.currentSelection }
        }
        Button(T("Показать в Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
        }
        Divider()
        if app.path.hasPrefix("/System/") {
            Button(T("Удалить… (системное приложение)")) { }.disabled(true)
        } else {
            Button(T("Удалить…")) { store.beginUninstall(app) }
        }
    }

    @ViewBuilder
    private var dropBanner: some View {
        if let t = dropTarget, t != allCategory {
            Text(Tf("Переместить в «%@»", "\(T(t))"))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color.accentColor))
                .padding(.bottom, 14)
                .allowsHitTesting(false)
        }
    }

    // Действия

    private func beginEdit(_ original: String, text: String) {
        draft = text
        editingOriginal = original
        DispatchQueue.main.async { nameFocused = true }
    }

    private func commitEdit() {
        guard let orig = editingOriginal else { return }
        editingOriginal = nil
        let name = draft
        draft = ""
        if orig.isEmpty { store.addCategory(name) } else { store.renameCategory(orig, to: name) }
    }

    private func handleDrop(_ providers: [NSItemProvider], to category: String) -> Bool {
        guard category != allCategory, let p = providers.first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let ns = obj as? NSString else { return }
            let id = String(ns)
            if id.hasPrefix("link:") { return }   // это сайт, а не приложение
            DispatchQueue.main.async { store.assign(id: id, to: category) }
        }
        return true
    }

    private func bundleIcon(_ id: String, _ symbol: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
    }

    /// Быстрый запуск системного приложения иконкой внизу панели
    private func shortcut(_ id: String, _ title: String, _ symbol: String) -> some View {
        Button { openBundle(id) } label: {
            Image(nsImage: bundleIcon(id, symbol)).resizable().frame(width: 24, height: 24)
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHighlight(8)
        .help(title)
    }

    private var appStoreIcon: NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AppStore") {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "bag.fill", accessibilityDescription: nil) ?? NSImage()
    }

    private func openBundle(_ id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(),
                                           completionHandler: nil)
        close()
    }

    private func openSettings() { openBundle("com.apple.systempreferences") }
    private func openAppStore() { openBundle("com.apple.AppStore") }

    private func clearSearch() {
        query = ""
        searchGen += 1
        DispatchQueue.main.async { searchFocused = true }
    }

    private func openFile(_ f: FileHit) {
        NSWorkspace.shared.open(URL(fileURLWithPath: f.id))
        close()
    }

    private func launch(_ app: AppItem) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path),
                                           configuration: NSWorkspace.OpenConfiguration(),
                                           completionHandler: nil)
        close()
    }
}

// MARK: - Окно и приложение

/// Окно «Пуска» принимает щелчок сразу, даже когда оно не в фокусе: первое нажатие на кнопку срабатывает, а не уходит на активацию окна
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PopupWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let minimize = MinimizeController()

    /// Меню значка в Dock (правый клик): то же, что в меню значка в верхней панели, — работает и при скрытом значке
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let m = NSMenu()
        let a = m.addItem(withTitle: T("Свернуть все окна"), action: #selector(dockMinimizeAll), keyEquivalent: "")
        a.target = self
        m.addItem(withTitle: T("Показать стикеры"), action: #selector(dockShowStickers), keyEquivalent: "").target = self
        m.addItem(withTitle: T("Горячие клавиши программы"), action: #selector(dockShowHotkeys), keyEquivalent: "").target = self
        let b = m.addItem(withTitle: T("Не давать компьютеру уснуть"), action: #selector(dockToggleAwake), keyEquivalent: "")
        b.target = self
        b.state = minimize.awakeOn ? .on : .off
        m.addItem(withTitle: T("Калькулятор"), action: #selector(minimize.showCalcItem), keyEquivalent: "").target = minimize
        m.addItem(withTitle: T("Таймер, секундомер и напоминания"), action: #selector(minimize.showTimerItem), keyEquivalent: "").target = minimize
        if ClipboardHistory.shared.enabled {
            m.addItem(withTitle: T("Умный буфер обмена"), action: #selector(minimize.showClipItem), keyEquivalent: "").target = minimize
        }
        if let c = FinderNew.shared.createMenuItem() { m.addItem(.separator()); m.addItem(c) }
        return m
    }
    @objc private func dockMinimizeAll() { minimize.minimizeOnly() }
    @objc private func dockToggleAwake() { minimize.toggleAwake?() }
    @objc private func dockShowHotkeys() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { HotkeysTool.showApp() } }
    @objc private func dockShowStickers() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { StickerManager.shared.beginSpotlight() } }
    var window: PopupWindow!
    private var programmatic = false
    private let defaults = UserDefaults.standard

    /// Положение и размер, которые задал пользователь (nil — ставим у Dock автоматически)
    private var savedFrame: NSRect? {
        guard defaults.bool(forKey: "customPlacement"),
              let str = defaults.string(forKey: "windowFrame") else { return nil }
        let r = NSRectFromString(str)
        guard r.width > 0, r.height > 0 else { return nil }
        var out = r
        out.size.width = min(max(r.width, minWindowSize.width), maxWindowSize.width)
        out.size.height = min(max(r.height, minWindowSize.height), maxWindowSize.height)
        return out
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MTheme.installWindowTone()
        if Watchdog.handOver() { exit(0) }          // перезапуск включён: запуск вручную передаётся агенту, чтобы «Пуск» был под наблюдением
        Watchdog.watchTermination()
        AppTheme.apply()
        WinKeys.install()
        WinKeys.syncFinder()                  // ⌃Insert и ⇧Insert и в Finder (если настройка включена)
        DispatchQueue.global(qos: .utility).async { cleanDropTemp() }
        setupMenu()
        TMExtras.bootstrap()
        AppUpdater.shared.start()
        LocalAIUpdates.shared.start()
        MontageInstall.syncIfNeeded()
        DrawingInstall.syncIfNeeded()
        ConvertInstall.syncIfNeeded()
        FilesInstall.syncIfNeeded()
        OfficeInstall.syncIfNeeded()
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
            self?.setupMenu()
        }
        let host = FirstMouseHostingView(rootView: RootView(store: store, close: { [weak self] in self?.hide() },
                                              resetPlacement: { [weak self] in self?.resetPlacement() }))
        window = PopupWindow(contentRect: NSRect(origin: .zero, size: defaultWindowSize),
                             styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        window.minSize = minWindowSize
        window.maxSize = maxWindowSize
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating   // выше обычных окон, но ниже Dock: Dock и кнопка «Пуска» всегда поверх окна
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]   // .stationary: не уезжает при «Показывать Рабочий стол при нажатии на обои», как флаг раскладки
        window.isReleasedWhenClosed = false
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                               object: window, queue: .main) { [weak self] _ in self?.resignedKey() }
        for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.saveFrame()
            }
        }
        store.minimize = minimize
        minimize.toggleAwake = { [weak store] in if let st = store { st.setKeepAwake(!st.keepAwake) } }
        minimize.openStart = { [weak self] in self?.show() }
        minimize.toggleStart = { [weak self] in
            guard let self = self else { return }
            if self.window.isVisible && NSApp.isActive { self.window.orderOut(nil) } else { self.show() }
        }
        minimize.start()
        ShareManager.shared.restoreOnLaunch()
        StickerManager.shared.start()
        HotkeysTool.start()
        // Esc закрывает «Пуск» из любого места окна, даже если фокус не в SwiftUI-элементе
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53, let w = e.window, ToolWindows.shared.handleEscape(w) { return nil }
            guard let self = self, e.keyCode == 53, self.window.isKeyWindow,
                  NSApp.modalWindow == nil, self.window.attachedSheet == nil,
                  self.store.pwRequest == nil, self.minimize.recordingFor == nil else { return e }
            self.hide()
            return nil
        }
        show()
    }

    private func saveFrame() {
        guard !programmatic, window.isVisible else { return }
        defaults.set(NSStringFromRect(window.frame), forKey: "windowFrame")
        defaults.set(true, forKey: "customPlacement")
    }

    func resetPlacement() {
        defaults.set(false, forKey: "customPlacement")
        programmatic = true
        window.setContentSize(defaultWindowSize)
        positionNearDock()
        programmatic = false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window.isVisible { hide() } else { show() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Если идёт загрузка или конвертация, перед выходом спрашиваем
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        DCWindowController.shared.confirmQuit() ? .terminateNow : .terminateCancel
    }

    func applicationDidResignActive(_ notification: Notification) { hide() }

    func positionNearDock() {
        // Окно появляется у Dock и целиком выше него (в том числе при автоскрытии и увеличении иконок)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let f = screen.frame, vf = screen.visibleFrame
        let w = window.frame.width, h = window.frame.height
        let m: CGFloat = 10

        let dock = UserDefaults(suiteName: "com.apple.dock")
        let orient = dock?.string(forKey: "orientation") ?? "bottom"
        var tile = CGFloat(dock?.double(forKey: "tilesize") ?? 0)
        if tile <= 0 { tile = 48 }
        let large = CGFloat(dock?.double(forKey: "largesize") ?? 0)
        let magnified = dock?.bool(forKey: "magnification") ?? false
        let est = (magnified ? max(tile, large) : tile) + 36   // запас на подложку Dock

        var x: CGFloat, y: CGFloat
        switch orient {
        case "left":
            let inset = max(vf.minX - f.minX, est)
            x = f.minX + inset + m
            y = mouse.y - h / 2
            y = max(vf.minY + m, min(y, vf.maxY - h - m))
        case "right":
            let inset = max(f.maxX - vf.maxX, est)
            x = f.maxX - inset - w - m
            y = mouse.y - h / 2
            y = max(vf.minY + m, min(y, vf.maxY - h - m))
        default:
            let inset = max(vf.minY - f.minY, est)
            y = f.minY + inset + m
            let onDock = mouse.y <= f.minY + inset + 20
            x = onDock ? mouse.x - w / 2 : vf.minX + m
            x = max(vf.minX + m, min(x, vf.maxX - w - m))
            y = min(y, vf.maxY - h - m)
        }
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func show() {
        programmatic = true
        if let r = savedFrame, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(r) }) {
            window.setFrame(r, display: true)
        } else {
            positionNearDock()
        }
        programmatic = false
        store.rescan()
        store.refreshPermissions()
        store.showTick += 1
        shownAt = Date()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private var shownAt = Date.distantPast

    /// Окно потеряло фокус: закрываем. Но сразу после открытия фокус могла отнять программа, которая как раз возвращается из свёрнутого
    /// состояния («Развернуть окна» и сразу «Пуск»): тогда окно забирает фокус обратно, а не закрывается
    private func resignedKey() {
        let restoring = Date().timeIntervalSince(Minimizer.lastRestore) < 4
        if window.isVisible, Date().timeIntervalSince(shownAt) < (restoring ? 2.0 : 0.5) {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        hide()
    }

    func hide() {
        if Store.suppressAutoHide { return }
        window.orderOut(nil)
    }


    /// «Настройки…» из меню программы: открывает окно «Пуска» сразу на настройках
    @objc func openSettings() {
        SettingsWindowController.shared.show(store: store, mc: minimize, resetPlacement: { [weak self] in self?.resetPlacement() })
    }

    /// Стандартное окно «О программе» без второго номера в скобках («Version 8.1 (8.1)»)
    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [NSApplication.AboutPanelOptionKey.version: ""])
    }

    @objc private func checkUpdates() { AppUpdater.shared.check(manual: true) }   // найдена новая — откроются настройки с кнопкой «Обновить»

    private func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        let about = NSMenuItem(title: T("О программе «StartForMac»"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        let upd = NSMenuItem(title: T("Проверить обновления…"), action: #selector(checkUpdates), keyEquivalent: "")
        upd.target = self
        appMenu.addItem(upd)
        appMenu.addItem(.separator())
        let prefs = NSMenuItem(title: T("Настройки…"), action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        appMenu.addItem(prefs)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Завершить StartForMac"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: T("Правка")); editItem.submenu = edit
        edit.addItem(withTitle: T("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: T("Копировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: T("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: T("Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = main
    }
}

FullBackup.applyPending()                 // отложенное восстановление из полной копии: до того, как что-то прочитано
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(DockButton.enabled ? .accessory : .regular)
app.run()
