import AppKit
import SwiftUI

// «Монтаж» как отдельное приложение.
// Оно лежит внутри «Пуска» (Contents/Applications/Montage.app) и запускается из него. Исполняемый файл тот же, что у «Пуска»:
// по идентификатору пакета он понимает, что запущен как «Монтаж», и открывает только окно монтажа. Поэтому у «Монтажа» свой значок
// в Dock, своё окно и свой пункт в ⌘Tab, а версия всегда совпадает с версией «Пуска»: обновляется всё вместе.

enum MontageLauncher {
    static let bundleID = "ru.local.StartMenu.Montage"

    /// Запущен ли этот процесс как отдельное приложение «Монтаж»
    static var isStandalone: Bool { Bundle.main.bundleIdentifier == bundleID }

    /// Вложенное приложение «Монтаж» внутри «Пуска» (nil — его нет, например при запуске без пакета)
    static var nestedURL: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Applications/Montage.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Открывает «Монтаж» (с файлами проектов или без). Если вложенного приложения нет, монтаж открывается окном внутри «Пуска»
    static func open(_ files: [URL] = []) {
        func inProcess() {
            MontageWindowController.shared.show()
            if let f = files.first { MontageModel.shared.openProject(f) }
        }
        guard let app = MontageInstall.installedURL ?? nestedURL else { inProcess(); return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let done: (NSRunningApplication?, Error?) -> Void = { _, err in
            if err != nil { DispatchQueue.main.async { inProcess() } }
        }
        if files.isEmpty { NSWorkspace.shared.openApplication(at: app, configuration: cfg, completionHandler: done) }
        else { NSWorkspace.shared.open(files, withApplicationAt: app, configuration: cfg, completionHandler: done) }
    }
}

enum MontageStandalone {
    /// Завершает всё, что запустил «Монтаж», вместе с «внуками»: ffmpeg, а главное — локальный сервер ИИ (ollama serve), который сам
    /// запускает llama-server. Раньше завершались только прямые потомки: llama-server оставался сиротой (ещё на 30 минут удержания модели),
    /// и macOS 27 показывала «Монтаж» в Dock как «Работает в фоновом режиме». Сначала собирается всё дерево потомков, потом оно завершается
    static func killChildren() {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "pid=,ppid="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        ps.standardInput = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        var kids: [pid_t: [pid_t]] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 2, let pid = pid_t(f[0]), let ppid = pid_t(f[1]) else { continue }
            kids[ppid, default: []].append(pid)
        }
        let me = getpid()
        var all: [pid_t] = []
        var queue = kids[me] ?? []
        while let p = queue.popLast() {
            guard p != me, p != ps.processIdentifier, !all.contains(p) else { continue }
            all.append(p)
            queue += kids[p] ?? []
        }
        for p in all.reversed() { kill(p, SIGKILL) }      // сначала самые глубокие: родитель не успеет запустить замену
    }

    /// Настройки, которые «Монтаж» берёт у «Пуска» при первом запуске: язык, тема и всё, что относится к монтажу
    private static func migrateSettings() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "montageMigratedFromStart"),
              let old = d.persistentDomain(forName: "ru.local.StartMenu") else { return }
        for (k, v) in old where k == "appLanguage" || k == "appTheme" || k.hasPrefix("montage") || k.hasPrefix("mt.") {
            if d.object(forKey: k) == nil { d.set(v, forKey: k) }
        }
        d.set(true, forKey: "montageMigratedFromStart")
    }

    /// Запуск отдельного приложения; из этой функции процесс не возвращается
    static func run() -> Never {
        migrateSettings()
        let app = NSApplication.shared
        let delegate = MontageAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
        exit(0)
    }
}

final class MontageAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppTheme.apply()
        setupMenu()
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in self?.setupMenu() }
        MontageWindowController.shared.show()
        // запасной путь выхода: какое бы окно ни закрылось, если окон монтажа на экране не осталось — программа выходит
        // (даже если что-то помешало обычному закрытию или в памяти висит невидимое служебное окно)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard !MontageWindowController.shared.hasOpenWindows else { return }
                MontageModel.shared.flush()
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { MontageStandalone.killChildren(); _exit(0) }
                NSApp.terminate(nil)
            }
        }
    }

    /// Окно закрыто — программа закрывается: монтаж выгружается из памяти, проект уже сохранён
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MontageWindowController.shared.show() }
        return true
    }

    /// Двойной щелчок по файлу .montage или перетаскивание его на значок
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        MontageWindowController.shared.show()
        if let f = filenames.first { MontageModel.shared.openProject(URL(fileURLWithPath: f)) }
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationWillTerminate(_ notification: Notification) {
        MontageModel.shared.flush()
        MontageStandalone.killChildren()
    }

    @objc private func openProjectItem() { MontageIO.open(MontageModel.shared) }
    @objc private func saveProjectItem() { MontageIO.save(MontageModel.shared, asNew: false) }
    @objc private func exchangeItem(_ s: NSMenuItem) { MExchange.run(MExchangeFormat.allCases[s.tag], MontageModel.shared) }
    @objc private func saveProjectAsItem() { MontageIO.save(MontageModel.shared, asNew: true) }
    @objc private func showSettings() { MontageSettingsWindow.shared.show() }
    @objc private func showAbout() { NSApp.orderFrontStandardAboutPanel(nil) }

    private func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: T("О программе «Монтаж»"), action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefs = appMenu.addItem(withTitle: T("Настройки…"), action: #selector(showSettings), keyEquivalent: ",")
        prefs.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Скрыть «Монтаж»"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: T("Скрыть остальные"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Завершить «Монтаж»"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let file = NSMenu(title: T("Файл")); fileItem.submenu = file
        file.addItem(withTitle: T("Открыть проект…"), action: #selector(openProjectItem), keyEquivalent: "o").target = self
        file.addItem(withTitle: T("Сохранить"), action: #selector(saveProjectItem), keyEquivalent: "s").target = self
        let asNew = file.addItem(withTitle: T("Сохранить как…"), action: #selector(saveProjectAsItem), keyEquivalent: "s")
        asNew.keyEquivalentModifierMask = [.command, .shift]
        asNew.target = self
        file.addItem(.separator())
        let exch = NSMenuItem(title: T("Экспорт для другой программы"), action: nil, keyEquivalent: "")
        let exchMenu = NSMenu(title: T("Экспорт для другой программы"))
        for (i, f) in MExchangeFormat.allCases.enumerated() {
            let it = exchMenu.addItem(withTitle: f.title, action: #selector(exchangeItem(_:)), keyEquivalent: "")
            it.tag = i; it.target = self
        }
        exch.submenu = exchMenu
        file.addItem(exch)

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: T("Правка")); editItem.submenu = edit
        edit.addItem(withTitle: T("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: T("Копировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: T("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: T("Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: T("Окно")); winItem.submenu = win
        win.addItem(withTitle: T("Свернуть в Dock"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: T("Увеличить"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

// Настройки отдельного «Монтажа»: язык и тема (общие с «Пуском» только при первом запуске, дальше свои)
final class MontageSettingsWindow: NSObject {
    static let shared = MontageSettingsWindow()
    private var window: NSWindow?

    func show(focusAI: Bool = false) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = .floating          // настройки всегда выше окон монтажа, даже когда те перестраиваются
            w.hidesOnDeactivate = false
            w.contentView = NSHostingView(rootView: LangRefresh { MontageSettingsRoot() })
            if !MWindowPlace.apply(w, "MontageSettingsWindow") { w.center() }     // открывается там, где его оставили (и на том же мониторе)
            window = w
            NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
                self?.window?.title = T("Настройки")
            }
        }
        window?.title = T("Настройки")
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if focusAI { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { NotificationCenter.default.post(name: .montageFocusAI, object: nil) } }
    }
}

extension Notification.Name { static let montageFocusAI = Notification.Name("montageFocusAI") }

/// Настройки «Монтажа»: язык, тема, окна и ниже — «Помощник ИИ»
struct MontageSettingsRoot: View {
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    MontageSettingsView()
                    Divider().padding(.horizontal, 24)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(T("Помощник ИИ")).font(.title3.bold())
                        AIAssistantSettingsView()
                    }
                    .padding(24).frame(width: 420, alignment: .leading).id("ai")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .montageFocusAI)) { _ in
                withAnimation { proxy.scrollTo("ai", anchor: .top) }
            }
        }
    }
}

struct MontageSettingsView: View {
    @State private var language = Loc.setting
    @State private var theme = AppTheme.setting
    @State private var layout = MontageWindowController.layout
    @State private var proxyOn = MProxy.enabled
    @State private var proxyInfo = ""
    @State private var sizeFirst = MontageModel.sizeFromFirst
    @State private var oldPath = !MEngine.enabled
    @State private var prepInfo = ""
    @State private var maskInfo = ""
    @State private var showComponents = false
    @State private var hdrBright = MEngineHDR.bright
    @State private var hdrSat = MEngineHDR.sat
    @State private var zoomSens = MontageModel.zoomSens

    /// Сколько места занимает папка (со всем, что внутри)
    private static func folderBytes(_ u: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var n: Int64 = 0
        for case let f as URL in en { n += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return n
    }
    private static func mb(_ b: Int64) -> String { String(format: "%.0f ", Double(b) / 1_048_576) + T("МБ") }
    private func refreshDiskInfo() {
        prepInfo = Self.mb(Self.folderBytes(MEnginePrep.dir) + Self.folderBytes(MontageModel.cacheDir))
        maskInfo = Self.mb(Self.folderBytes(MAutoMaskMaker.dir))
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

    private func refreshProxyInfo() {
        let mb = Double(MProxy.sizeBytes) / 1_048_576
        var s = String(format: "%.0f ", mb) + T("МБ")
        if MProxy.active > 0 { s = T("Делается копий:") + " \(MProxy.active) · " + s }
        proxyInfo = s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(T("Язык")).font(.headline)
            Picker("", selection: Binding(get: { language }, set: { l in
                language = l
                Loc.setting = l
                NotificationCenter.default.post(name: .languageChanged, object: nil)
            })) {
                ForEach(AppLanguage.allCases, id: \.self) { Text(languageTitle($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Spacer().frame(height: 8)
            Text(T("Тема")).font(.headline)
            Picker("", selection: Binding(get: { theme }, set: { t in
                theme = t
                AppTheme.setting = t
                AppTheme.apply()
            })) {
                ForEach(AppTheme.allCases, id: \.self) { Text(themeTitle($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Spacer().frame(height: 8)
            Text(T("Окна")).font(.headline)
            Picker("", selection: Binding(get: { layout }, set: { n in
                layout = n
                MontageWindowController.shared.setLayout(n)
            })) {
                Text(T("Одно окно")).tag(1)
                Text(T("Два окна")).tag(2)
                Text(T("Четыре окна")).tag(4)
            }
            .pickerStyle(.segmented).labelsHidden()
            Text(T("Одно окно — всё вместе. Два окна — вверху библиотека, просмотр и свойства, отдельно монтажный стол. Четыре окна — библиотека, просмотр, свойства и монтажный стол каждый в своём окне. Окна можно разнести по мониторам."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer().frame(height: 8)
            Text(T("Кадр проекта")).font(.headline)
            Toggle(T("Размер по первому клипу"), isOn: Binding(get: { sizeFirst }, set: { v in sizeFirst = v; UserDefaults.standard.set(v, forKey: MontageModel.sizeFromFirstKey) }))
                .toggleStyle(.checkbox)
            Text(T("Первое видео или картинка, положенные на пустой монтажный стол, задают размер и пропорции кадра проекта (например, вертикальное видео с телефона — вертикальный проект). Поменять кадр можно и потом: «Проект» → «Размер кадра»."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer().frame(height: 8)
            Text(T("Просмотр")).font(.headline)
            Toggle(T("Старый путь (через ffmpeg)"), isOn: Binding(get: { oldPath }, set: { v in
                oldPath = v
                UserDefaults.standard.set(v, forKey: MEngine.settingKey)
                MontageModel.shared.updateEngine()
            })).toggleStyle(.checkbox)
            Text(T("Новый движок показывает монтаж сразу, без сборки кусков. Включите старый путь, если в новом что-то выглядит не так"))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(T("Журнал просмотра…")) { MontageModel.shared.showBuildLog() }.controlSize(.small)
                Button(T("Компоненты (ffmpeg)…")) { showComponents = true }.controlSize(.small)
            }
            Spacer().frame(height: 8)
            Text(T("HDR")).font(.headline)
            HStack {
                Text(T("Яркость")).font(.callout).frame(width: 100, alignment: .leading)
                Slider(value: Binding(get: { Double(hdrBright) }, set: { v in
                    hdrBright = Int(v.rounded()); UserDefaults.standard.set(hdrBright, forKey: MEngineHDR.brightKey); MEngineHDR.tuneChanged()
                }), in: -50...50, step: 1)
                Text(String(format: "%+d %%", hdrBright)).font(.callout).monospacedDigit().frame(width: 56, alignment: .trailing)
            }
            HStack {
                Text(T("Насыщенность")).font(.callout).frame(width: 100, alignment: .leading)
                Slider(value: Binding(get: { Double(hdrSat) }, set: { v in
                    hdrSat = Int(v.rounded()); UserDefaults.standard.set(hdrSat, forKey: MEngineHDR.satKey); MEngineHDR.tuneChanged()
                }), in: -50...50, step: 1)
                Text(String(format: "%+d %%", hdrSat)).font(.callout).monospacedDigit().frame(width: 56, alignment: .trailing)
            }
            HStack {
                Text(T("Поправка к переводу HDR-роликов в обычный цвет. Действует на окно просмотра, вывод и снимок кадра только у HDR-роликов (например, с айфона); остальные файлы не меняются. 0 и 0 — как снимает система.")).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(T("Сбросить")) {
                    hdrBright = 0; hdrSat = 0
                    UserDefaults.standard.set(0, forKey: MEngineHDR.brightKey); UserDefaults.standard.set(0, forKey: MEngineHDR.satKey)
                    MEngineHDR.tuneChanged()
                }.controlSize(.small).disabled(hdrBright == 0 && hdrSat == 0)
            }
            Spacer().frame(height: 8)
            Text(T("Масштаб стола")).font(.headline)
            HStack {
                Text(T("Чувствительность")).font(.callout).frame(width: 120, alignment: .leading)
                Slider(value: Binding(get: { zoomSens }, set: { v in
                    zoomSens = (v * 20).rounded() / 20
                    UserDefaults.standard.set(zoomSens, forKey: MontageModel.zoomSensKey)
                }), in: 0.25...3)
                Text(String(format: "%d %%", Int((zoomSens * 100).rounded()))).font(.callout).monospacedDigit().frame(width: 56, alignment: .trailing)
            }
            HStack {
                Text(T("Как быстро меняется масштаб стола при щипке на трекпаде и при ⌃ + колесе мыши. 100 % — обычная скорость, меньше — плавнее, больше — быстрее. Кнопки и ползунок масштаба не меняются.")).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(T("Сбросить")) {
                    zoomSens = 1
                    UserDefaults.standard.set(1.0, forKey: MontageModel.zoomSensKey)
                }.controlSize(.small).disabled(abs(zoomSens - 1) < 0.01)
            }
            Spacer().frame(height: 8)
            Text(T("Место на диске")).font(.headline)
            HStack {
                Text(T("Готовый просмотр")).font(.callout)
                Text(prepInfo).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(T("Очистить")) { MontageModel.shared.clearPreviewCache(); MontageModel.shared.schedulePrep(delay: 1); refreshDiskInfo() }.controlSize(.small)
            }
            Text(T("Собранные куски просмотра и подготовленные в фоне разворот, стабилизация, звук и эффекты. Нужное соберётся заново"))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(T("Файлы масок")).font(.callout)
                Text(maskInfo).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(T("Очистить")) { MAutoMaskMaker.clear(); refreshDiskInfo() }.controlSize(.small)
            }
            Text(T("Удаляет готовые файлы масок по человеку и предмету. Клипы с масками снова станут обычными, маску можно сделать заново."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer().frame(height: 8)
            Text(T("Прокси-файлы")).font(.headline)
            Toggle(T("Лёгкие копии тяжёлых видео для просмотра"), isOn: Binding(get: { proxyOn }, set: { v in
                proxyOn = v
                UserDefaults.standard.set(v, forKey: MProxy.settingKey)
                if v { MontageModel.shared.probeMissing() }
                refreshProxyInfo()
            })).toggleStyle(.checkbox)
            HStack {
                Text(proxyInfo).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(T("Очистить копии")) { MProxy.clear(); refreshProxyInfo() }.controlSize(.small)
            }
            Text(T("4K, HEVC, ProRes и другие тяжёлые ролики копируются в фоне в уменьшенный вид, и просмотр идёт по ним — на слабом Mac заметно легче. Вывод в файл всегда берёт исходники. Копии лежат в папке приложения, их можно очистить: они сделаются заново."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { refreshProxyInfo(); refreshDiskInfo(); oldPath = !MEngine.enabled }
        .sheet(isPresented: $showComponents) { MontageComponentsSheet(close: { showComponents = false }) }
        .onReceive(NotificationCenter.default.publisher(for: .montageProxyChanged)) { _ in refreshProxyInfo() }
        .onReceive(NotificationCenter.default.publisher(for: .montageSplitChanged)) { _ in layout = MontageWindowController.layout }
        .padding(24)
        .frame(width: 420, alignment: .leading)
    }
}
