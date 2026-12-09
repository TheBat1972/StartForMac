// Инструмент «Видео монтаж»: окно, библиотека, предпросмотр, дорожки и свойства клипа.
import SwiftUI
import AppKit
import AVKit
import UniformTypeIdentifiers

func mtTime(_ t: Double) -> String {
    let v = max(0, t)
    let m = Int(v) / 60
    let s = v - Double(m * 60)
    return String(format: "%d:%04.1f", m, s)
}

/// Ключ «замороженного» меню: пока идёт проигрывание или сборка, панель перерисовывается на каждом кадре и раскрытое меню мигало бы;
/// при том же ключе меню не пересобирается. Вне проигрывания ключ всегда новый, и меню обновляется как обычно
func mfKey(_ s: String) -> String {
    let m = MontageModel.shared
    // то же при сборке просмотра, вывода и других долгих операциях: прогресс тоже перерисовывает панели
    let volatile = m.isPlaying || m.prepBusy || m.rendering != nil || m.exporting != nil || m.busyProgress != nil || m.restarting || m.waitingNext || m.compoundBusy
        // пресборка идёт, пока не собраны все куски: между кусками «занято» на миг гаснет, и меню пересобиралось (закрывалось и открывалось)
        || (m.prepTotal > 0 && m.prepDone < m.prepTotal) || m.busyText != nil || !m.bgTasks.isEmpty
    return volatile ? "\(s)#\(m.menuRev)" : UUID().uuidString
}

private struct MFrozenMenuInner<C: View, L: View>: View, Equatable {
    let key: String
    let content: () -> C
    let label: () -> L
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { Menu { content() } label: { label() } }
}

struct MFrozenMenu<C: View, L: View>: View {
    let key: String
    @ViewBuilder let content: () -> C
    @ViewBuilder let label: () -> L
    var body: some View { MFrozenMenuInner(key: key, content: content, label: label).equatable() }
}

/// Сохранение и открытие проектов (кнопки панели и ⌘S, ⌘O)
enum MontageIO {
    static func open(_ m: MontageModel) {
        let p = NSOpenPanel()
        if let t = UTType(filenameExtension: "montage") { p.allowedContentTypes = [t] }
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { m.openProject(u) }
    }

    /// Без `asNew` проект пишется в файл, из которого он открыт или в который сохранялся
    static func save(_ m: MontageModel, asNew: Bool) {
        if !asNew, let u = m.projectURL { m.saveProject(to: u); return }
        let p = NSSavePanel()
        if let t = UTType(filenameExtension: "montage") { p.allowedContentTypes = [t] }
        p.nameFieldStringValue = m.projectURL?.lastPathComponent ?? (T("Проект") + ".montage")
        if p.runModal() == .OK, let u = p.url { m.saveProject(to: u) }
    }
}

// MARK: - Окно

final class MontageWindowController: NSObject, NSWindowDelegate {
    static let shared = MontageWindowController()
    private var window: NSWindow?
    private var panels: [NSWindow] = []
    private var monitor: Any?
    private var clickMonitor: Any?
    private var tearingDown = false
    private let model = MontageModel.shared

    /// Сколько окон у «Монтажа»: 1 — единое окно; 2 — верх (библиотека, просмотр, свойства) и отдельно монтажный стол;
    /// 4 — библиотека, просмотр, свойства и монтажный стол каждый в своём окне. Окна можно разнести по мониторам
    static var layout: Int {
        let d = UserDefaults.standard
        if let v = d.object(forKey: "montageLayout") as? Int, [1, 2, 4].contains(v) { return v }
        return d.bool(forKey: "montageSplit") ? 4 : 1      // прежняя настройка «Отдельные окна панелей» — это четыре окна
    }
    private var panelNames: [String] = []

    private func isMine(_ w: NSWindow?) -> Bool { w != nil && (w === window || panels.contains { $0 === w }) }
    private var allWindows: [NSWindow] { (window.map { [$0] } ?? []) + panels }
    /// Открыто ли на экране хоть одно окно монтажа (свёрнутые в Dock тоже считаются открытыми)
    var hasOpenWindows: Bool { allWindows.contains { $0.isVisible || $0.isMiniaturized } }

    func show() {
        if allWindows.isEmpty { Self.layout == 1 ? buildWindow() : buildPanels() }
        retitle()
        installMonitor()
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        if panels.isEmpty { window?.makeKeyAndOrderFront(nil) }
        else { panels.forEach { $0.orderFront(nil) }; (panels.count == 4 ? panels[1] : panels[0]).makeKeyAndOrderFront(nil) }
        ToolsManager.shared.checkUpdates()
        model.refreshMissing()
        model.probeMissing()
        model.requestFrame(delay: 0.2)
    }

    /// Переключает число окон на лету (1, 2 или 4): проект и воспроизведение не прерываются
    func setLayout(_ n: Int) {
        guard [1, 2, 4].contains(n), n != Self.layout else { return }
        UserDefaults.standard.set(n, forKey: "montageLayout")
        NotificationCenter.default.post(name: .montageSplitChanged, object: nil)
        guard !allWindows.isEmpty else { return }
        let old = allWindows
        old.forEach { saveFrame($0) }
        window = nil; panels = []
        tearingDown = true
        for w in old { w.delegate = nil; w.orderOut(nil) }
        DispatchQueue.main.async { old.forEach { $0.contentView = nil; $0.close() }; self.tearingDown = false }
        show()
    }

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 880),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 1170, height: 800)      // значки вместо подписей и в два ряда: окно сжимается сильнее     // минимум для содержимого, без заголовка окна: иначе верх содержимого уходит под заголовок
        w.contentView = NSHostingView(rootView: LangRefresh { MontageRootView(m: MontageModel.shared) })
        w.delegate = self
        if !MWindowPlace.apply(w, "MontageWindow") { w.center() }      // место и монитор запоминаются
        window = w
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
    }

    private func buildPanels() {
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let g: CGFloat = 8, tlH: CGFloat = 372, libW: CGFloat = 260, propW: CGFloat = 290
        let upperY = vf.minY + g + tlH + g
        let upperH = max(380, vf.maxY - upperY - g)
        let two = Self.layout == 2
        let defs: [(MontageDockView.Kind, String, NSRect, NSSize)] = two ? [
            (.top, "Просмотр и панели", NSRect(x: vf.minX + g, y: upperY, width: vf.width - 2 * g, height: upperH), NSSize(width: 1060, height: 460)),
            (.timeline, "Монтажный стол", NSRect(x: vf.minX + g, y: vf.minY + g, width: vf.width - 2 * g, height: tlH), NSSize(width: 760, height: 260))] : [
            (.library, "Библиотека", NSRect(x: vf.minX + g, y: upperY, width: libW, height: upperH), NSSize(width: 220, height: 300)),
            (.preview, "Просмотр", NSRect(x: vf.minX + g + libW + g, y: upperY, width: max(560, vf.width - libW - propW - 4 * g), height: upperH), NSSize(width: 360, height: 340)),
            (.properties, "Свойства", NSRect(x: vf.maxX - g - propW, y: upperY, width: propW, height: upperH), NSSize(width: 250, height: 400)),
            (.timeline, "Монтажный стол", NSRect(x: vf.minX + g, y: vf.minY + g, width: vf.width - 2 * g, height: tlH), NSSize(width: 760, height: 260))]
        for (kind, name, rect, minSize) in defs {
            let w = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentMinSize = minSize
            w.contentView = NSHostingView(rootView: LangRefresh { MontageDockView(kind: kind, m: MontageModel.shared) })
            w.delegate = self
            w.title = T(name)
            w.setFrame(rect, display: false)
            let key = (two ? "MontagePanel2-" : "MontagePanel-") + name
            MWindowPlace.apply(w, key)
            panels.append(w)
        }
        panelNames = defs.map { $0.1 }
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
    }

    /// Запоминает место и размер окна прямо сейчас, чтобы после закрытия оно открылось там же
    private func saveFrame(_ w: NSWindow) {
        let n = w.frameAutosaveName
        if !n.isEmpty { w.saveFrame(usingName: n) }
    }

    private func retitle() {
        window?.title = T("Видео монтаж")
        for (w, n) in zip(panels, panelNames) { w.title = T(n) }
    }

    @objc private func languageChanged() { retitle() }

    func windowDidMove(_ notification: Notification) { if let w = notification.object as? NSWindow { saveFrame(w) } }
    func windowDidEndLiveResize(_ notification: Notification) { if let w = notification.object as? NSWindow { saveFrame(w) } }

    func windowWillClose(_ notification: Notification) {
        guard !tearingDown else { return }
        tearingDown = true
        // отдельный «Монтаж»: страховка с самого начала закрытия — если выгрузка окна или выход где-то застрянет,
        // через 3 с процесс завершается сам (проект сохраняется чуть ниже, сразу)
        if MontageLauncher.isStandalone { DispatchQueue.global().asyncAfter(deadline: .now() + 3) { MontageStandalone.killChildren(); _exit(0) } }
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        model.purgePreviews()
        model.flush()
        // Окно закрыто — монтаж выгружается: плееры останавливаются, а содержимое окон освобождается из памяти.
        // Следующее открытие соберёт окна заново (проект и положение окон сохранены). Закрытие любой панели закрывает все
        model.playerURL = nil
        model.sourcePath = nil
        model.isPlaying = false
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let ws = allWindows
        ws.forEach { saveFrame($0) }
        window = nil; panels = []
        for w in ws { w.delegate = nil; if w !== notification.object as? NSWindow { w.close() } }
        DispatchQueue.main.async {
            ws.forEach { $0.contentView = nil }
            self.tearingDown = false
            // отдельное приложение «Монтаж» закрывается вместе с окнами монтажа, даже если осталось открытым окно настроек
            if MontageLauncher.isStandalone {
                NSApp.terminate(nil)
            }
        }
    }

    private func installMonitor() {
        // щелчок вне поля ввода снимает с него фокус — иначе ⌘C, ⌘V и другие сочетания достаются полю поиска, а не монтажу
        if clickMonitor == nil {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
                // первый щелчок по неактивному окну монтажа не «тратится» на активацию: окно становится главным до разбора щелчка и тот сразу работает (тащит клип, ставит маркер)
                if let self = self, let w = e.window, self.isMine(w), !w.isKeyWindow, w.canBecomeKey, NSApp.modalWindow == nil, !(w is NSPanel) {
                    w.makeKeyAndOrderFront(nil)
                }
                guard let self = self, let w = e.window, self.isMine(w), w.firstResponder is NSTextView,
                      var v = w.contentView?.hitTest(e.locationInWindow) else { return e }
                while true {
                    if v is NSTextView || v is NSTextField { return e }
                    guard let sv = v.superview else { break }
                    v = sv
                }
                w.makeFirstResponder(nil)
                return e
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self = self, let w = NSApp.keyWindow, self.isMine(w), !(w.firstResponder is NSTextView) else { return e }
            return self.handle(e) ? nil : e
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        let m = model
        let shift = e.modifierFlags.contains(.shift)
        // как в Windows: ⌃Insert — копировать, ⇧Insert — вставить (клавиша Insert на PC-клавиатуре у Мака — «Help», код 114)
        if e.keyCode == 114, !e.modifierFlags.contains(.command), !e.modifierFlags.contains(.option) {
            if e.modifierFlags.contains(.control) && !shift { m.copySelection(); return true }
            if shift && !e.modifierFlags.contains(.control) { m.paste(); return true }
        }
        if e.modifierFlags.contains(.command) {
            if e.keyCode == 6 { shift ? m.redo() : m.undo(); return true }       // ⌘Z, ⇧⌘Z
            if e.keyCode == 1 { MontageIO.save(m, asNew: shift); return true }  // ⌘S, ⇧⌘S
            if e.keyCode == 31 { MontageIO.open(m); return true }                // ⌘O
            let alt = e.modifierFlags.contains(.option)
            if e.keyCode == 0 && e.modifierFlags.contains(.control) && !shift && !alt { m.selectTrack(); return true }   // ⌃⌘A — выделить всю дорожку
            if e.keyCode == 0 && !shift && !alt { m.selectAllClips(); return true }    // ⌘A — выделить весь монтаж
            if e.keyCode == 0 && shift { m.selectRight(allTracks: alt); return true }  // ⇧⌘A — дорожка правее; ⌥⇧⌘A — весь монтаж правее
            if e.keyCode == 8 {                                                  // ⌘C; ⇧⌘C — дорожка правее; ⌥⇧⌘C — весь монтаж правее; ⌥⌘C — свойства
                if alt && shift { m.copyRight(allTracks: true) } else if shift { m.copyRight(allTracks: false) } else if alt { m.copyProps() } else { m.copySelection() }
                return true
            }   // ⌘C, ⌥⌘C — свойства
            if e.keyCode == 7 {                                                   // ⌘X; ⇧⌘X — дорожка правее; ⌥⇧⌘X — весь монтаж правее
                if shift { m.cutRight(allTracks: alt) } else { m.cutSelection() }
                return true
            }
            if e.keyCode == 9 { alt ? m.pasteProps() : m.paste(); return true }  // ⌘V, ⌥⌘V — свойства
            if e.keyCode == 2 { m.duplicate(); return true }                     // ⌘D
            if e.keyCode == 11 { m.split(); return true }                        // ⌘B
            if e.keyCode == 24 || e.keyCode == 69 { m.zoomTimeline(by: 1.4); return true }   // ⌘+ — стол крупнее
            if e.keyCode == 27 || e.keyCode == 78 { m.zoomTimeline(by: 1 / 1.4); return true }   // ⌘− — мельче
            if e.keyCode == 123 { if shift { m.jumpToClip(forward: false) } else { m.playhead = 0 }; return true }       // ⇧⌘←: к предыдущему клипу, ⌘←: в начало
            if e.keyCode == 124 { if shift { m.jumpToClip(forward: true) } else { m.playhead = m.total }; return true }  // ⇧⌘→: к следующему клипу, ⌘→: в конец
            return false
        }
        switch e.keyCode {
        case 53: if m.cancelCurrentDrag() { return true }; if m.matchPicking { m.cancelMatchColorPick(); return true }; if m.linkingFrom != nil { m.linkingFrom = nil; return true }; return false   // Esc отменяет «Связать»
        case 51, 117:
            if m.mediaMulti.count > 1 { m.removeMedia(m.mediaMulti); return true }     // несколько файлов выбрано в библиотеке
            if m.selection == nil, m.extra.isEmpty, m.hasZone { m.deleteZone(); return true }                  // зона «вход»–«выход»: вырезать
            if m.mediaMulti.isEmpty, m.selection == nil, m.extra.isEmpty, let one = m.mediaSel { m.removeMedia(one); return true }   // один файл выбран в библиотеке
            shift ? m.deleteAndClose() : m.deleteSelected(); return true   // ⌫, ⌦; с ⇧ — удалить и сдвинуть остальные
        case 123:
            if e.modifierFlags.contains(.option) { m.nudgeSelected(frames: shift ? -10 : -1); return true }     // ⌥← — клип на кадр влево, ⇧⌥← — на 10
            m.playhead = max(0, m.playhead - (shift ? 1 : 1.0 / Double(max(1, m.project.fps)))); return true     // ← на кадр
        case 124:
            if e.modifierFlags.contains(.option) { m.nudgeSelected(frames: shift ? 10 : 1); return true }       // ⌥→ — клип на кадр вправо
            m.playhead += (shift ? 1 : 1.0 / Double(max(1, m.project.fps))); return true
        case 126: m.jumpToEdit(forward: false); return true                                                     // ↑ — к предыдущему стыку
        case 125: m.jumpToEdit(forward: true); return true                                                      // ↓ — к следующему стыку
        case 6: if shift { m.pps = m.fitPps; return true }; return false
        case 24: if shift { m.zoomTimeline(by: 1.4); return true }; return false                               // ⇧+ — стол крупнее
        case 27: if shift { m.zoomTimeline(by: 1 / 1.4); return true }; return false                           // ⇧− — мельче                                       // ⇧Z — весь проект в окне стола
        case 43: m.playhead = max(0, m.playhead - 1.0 / Double(max(1, m.project.fps))); return true               // , — кадр назад
        case 47: m.playhead += 1.0 / Double(max(1, m.project.fps)); return true                                   // . — кадр вперёд
        // J / K / L: новым движком — назад, стоп, вперёд (повторное J или L — вдвое быстрее, до 4×); старым путём — прыжки на 5 секунд
        case 38: if m.engineActive { m.shuttleKey(-1) } else { m.playhead = max(0, m.playhead - 5) }; return true
        case 40: if m.engineActive { m.shuttleStop() } else { m.togglePlay() }; return true
        case 49: m.togglePlay(); return true                                                                      // пробел — пуск и пауза
        case 37: if m.engineActive { m.shuttleKey(1) } else { m.playhead = min(max(m.total, m.playhead), m.playhead + 5) }; return true
        case 34: m.setMarkIn(); return true                                                                       // I — «вход»
        case 31: m.setMarkOut(); return true                                                                      // O — «выход»
        case 33: if e.modifierFlags.contains(.option) { m.deleteBeforeZone() } else { m.setMarkIn() }; return true   // [ — начало зоны, ⌥[ — удалить перед зоной
        case 30: if e.modifierFlags.contains(.option) { m.deleteAfterZone() } else { m.setMarkOut() }; return true  // ] — конец зоны, ⌥] — удалить после зоны
        case 7: if m.hasMarks { m.clearMarks(); return true }; return false                                       // X — убрать отметки
        case 1: m.split(); return true                                             // S
        case 46:                                                                    // M: закладка на линии времени
            let t = m.playhead
            if let txt = askMontageName(T("Закладка на") + " " + mtTime(t), initial: "", allowEmpty: true) { m.addTimelineMark(at: t, text: txt) }
            return true
        default: return false
        }
    }
}

// MARK: - Главный вид

struct MontageRootView: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var tm = ToolsManager.shared
    @StateObject private var exportSettings = MontageExportSettings()
    @State private var showExport = false
    @State private var showComponents = false
    @State private var targeted = false
    @AppStorage("montageTimelineShrink") private var shrinkSaved: Double = 0   // на сколько стол монтажа уменьшен ручкой (0 — обычная высота); хранится вместе с размером окна
    private var shrink: CGFloat {
        get { min(max(CGFloat(shrinkSaved), -maxGrow), maxShrink) }
        nonmutating set { shrinkSaved = Double(newValue) }
    }
    @State private var dragStart: CGFloat? = nil
    @State private var topH: CGFloat = 0           // высота верхней части (библиотека, просмотр, свойства)
    /// Насколько можно увеличить стол (вверх): верхняя часть становится меньше не больше чем на 40 % от обычной высоты
    private var maxGrow: CGFloat { topH > 0 ? max(0, (topH + min(CGFloat(shrinkSaved), maxShrink)) * 0.4) : 300 }
    @State private var previewSize = CGSize(width: 680, height: 300)
    // ширина библиотеки и свойств в режиме одного окна: тянется ручками, запоминается; окно просмотра не уже 680
    @AppStorage("montageOneLibW") private var libOneSaved: Double = 268
    @AppStorage("montageOneInspW") private var inspOneSaved: Double = 300
    @State private var libStartOne: CGFloat? = nil
    @State private var inspStartOne: CGFloat? = nil
    @State private var topW: CGFloat = 0
    private let previewMin: CGFloat = 320
    private var libRange: ClosedRange<CGFloat> { 250...max(250, min(720, topW > 0 ? topW - inspShown - previewMin - 32 : 520)) }
    private var inspRange: ClosedRange<CGFloat> { 260...max(260, min(720, topW > 0 ? topW - libShown - previewMin - 32 : 520)) }
    private var libShown: CGFloat { min(max(CGFloat(libOneSaved), 250), libRange.upperBound) }
    private var inspShown: CGFloat { min(max(CGFloat(inspOneSaved), 260), max(260, min(720, topW > 0 ? topW - CGFloat(max(250, min(libOneSaved, 720))) - previewMin - 32 : 520))) }
    private var libBinding: Binding<CGFloat> { Binding(get: { libShown }, set: { libOneSaved = Double($0) }) }
    private var inspBinding: Binding<CGFloat> { Binding(get: { inspShown }, set: { inspOneSaved = Double($0) }) }
    private let maxShrink: CGFloat = 80             // не меньше четырёх дорожек

    /// Ещё можно уменьшить стол, пока кадр просмотра не упрётся в бока своей области
    private var shrinkLimit: CGFloat {
        let aspect = CGFloat(max(1, m.project.width)) / CGFloat(max(1, m.project.height))
        let extra = previewSize.width / aspect - previewSize.height
        return min(maxShrink, max(0, shrink + extra))
    }

    var body: some View {
        VStack(spacing: 0) {
            MontageBanners(m: m)
            HStack(spacing: 0) {
                MediaBin(m: m).frame(width: libShown).mZone()
                MDivider(width: libBinding, range: libRange, grow: 1, store: $libStartOne)
                MontagePreview(m: m).frame(minWidth: previewMin, maxWidth: .infinity, maxHeight: .infinity).mZone()
                    .onPreferenceChange(MPreviewSizeKey.self) { previewSize = $0 }
                MDivider(width: inspBinding, range: inspRange, grow: -1, store: $inspStartOne)
                VStack(spacing: 6) {
                    MontageProjectBar(m: m, showExport: $showExport, showComponents: $showComponents)
                    MontageInspector(m: m).mZone()
                }
                .frame(width: inspShown)
            }
            .padding(.horizontal, 6).padding(.top, 6)
            .frame(maxHeight: .infinity)
            .background(GeometryReader { g in Color.clear.onAppear { topH = g.size.height; topW = g.size.width }.onChange(of: g.size.height) { topH = $0 }.onChange(of: g.size.width) { topW = $0 } })
            // ручка: тянуть вниз — монтажный стол меньше, окно просмотра, библиотека и свойства выше
            ZStack {
                Capsule().fill(Color.secondary.opacity(0.45)).frame(width: 44, height: 3)
            }
            .frame(height: 8).frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if dragStart == nil { dragStart = shrink }
                    shrink = min(max((dragStart ?? 0) + v.translation.height, -maxGrow), shrinkLimit)
                }
                .onEnded { _ in dragStart = nil })
            .help(T("Потяните вниз, чтобы уменьшить монтажный стол и увеличить окно просмотра; вверх — стол больше, верхняя часть меньше (до 40 %)"))
            MontageTimelineZone(m: m)
            .mZone()
            .padding(.horizontal, 6).padding(.bottom, 4)
            .frame(height: 352 + 4 - shrink)
        }
        .frame(minWidth: 1170, minHeight: 800)
        .fileDrop(targeted: $targeted, ignoreText: true) { m.dropFiles($0) }
        .sheet(isPresented: $showComponents) { MontageComponentsSheet(close: { showComponents = false }) }
        .sheet(isPresented: $m.bookmarksOpen) { MontageBookmarksSheet(m: m, close: { m.bookmarksOpen = false }) }
        .sheet(isPresented: $showExport) {
            MontageExportSheet(m: m, s: exportSettings, close: { showExport = false })
        }
        .alert(isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) {
            Alert(title: Text(m.message ?? ""), dismissButton: .default(Text("OK")))
        }
        .overlay(MontageBusyOverlay(m: m))
    }
}

/// Табличка: закрывает окно, пока идёт долгая операция, и сама исчезает, когда она кончилась
struct MontageBusyOverlay: View {
    @ObservedObject var m: MontageModel
    var body: some View {
        if let t = m.busyText {
            ZStack {
                Color.black.opacity(0.3)
                VStack(spacing: 12) {
                    Text(t).font(.headline)
                    if let p = m.busyProgress {
                        ProgressView(value: p).progressViewStyle(.linear).frame(width: 260)
                        Text("\(Int((p * 100).rounded()))%").mNum(10.5).foregroundColor(.secondary)
                    } else {
                        ProgressView().progressViewStyle(.linear).frame(width: 260)
                    }
                    if m.busyCancellable {
                        Button(T("Отмена")) { m.cancelBusy() }
                            .buttonStyle(MButtonStyle()).keyboardShortcut(.cancelAction)
                    }
                }
                .padding(.horizontal, 30).padding(.vertical, 22)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.windowBackgroundColor)))
                .shadow(radius: 12)
            }
            .contentShape(Rectangle())
            .onTapGesture {}
        }
    }
}

/// Предупреждения над рабочей зоной: обновление компонентов и потерянные файлы
struct MontageBanners: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var tm = ToolsManager.shared
    var body: some View {
        VStack(spacing: 0) {
            ToolsBanner()
            if !m.missingPaths.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red)
                    Text(T("Не найдены файлы") + ": \(m.missingPaths.count)").font(.callout.bold())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.missingPaths.map { ($0 as NSString).lastPathComponent }.sorted().prefix(3).joined(separator: ", ")
                             + (m.missingPaths.count > 3 ? "…" : ""))
                            .font(.caption).foregroundColor(.secondary).lineLimit(1)
                        if !m.missingNote.isEmpty { Text(m.missingNote).font(.caption).foregroundColor(.orange).lineLimit(5).textSelection(.enabled) }
                    }
                    Spacer()
                    if m.missingAccess {
                        Button(T("Открыть настройки доступа")) {
                            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") { NSWorkspace.shared.open(u) }
                        }
                    }
                    Button(T("Указать папку для поиска…")) { m.relinkAskFolder() }
                        .help(T("Найти потерянные файлы по именам в выбранной папке и подключить их"))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.red.opacity(0.12))
            }
        }
    }
}

/// Панель инструментов и линия времени (монтажный стол)
/// Пределы высоты дорожек: в одном окне — узкие, в режимах двух и четырёх окон — широкие
enum MTrackHeight {
    static let one: ClosedRange<Double> = 38...70
    static let multi: ClosedRange<Double> = 30...120
}

struct MontageTimelineZone: View {
    @AppStorage("montageTrackH") private var trackH: Double = 46
    @AppStorage("montageTrackH1") private var trackH1: Double = 46
    @AppStorage("montageLayout") private var layoutPref: Int = 0
    @ObservedObject var m: MontageModel
    var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    MToolGroup {
                        Toggle(T("Прилипание"), isOn: $m.snap).toggleStyle(.checkbox).lineLimit(1).fixedSize()
                            .help(T("Прилипать к краям клипов и к указателю"))
                    }
                    MToolGroup {
                    MFrozenMenu(key: mfKey("L423")) {
                        Button(T("Разрезать на маркере") + "\tS") { m.split() }
                        Button(T("Склеить")) { m.joinSelected() }.disabled(!m.canJoin)
                        Divider()
                        Button(T("По сменам плана…")) { m.splitByScenes() }.disabled(m.selection == nil)
                            .help(T("Найти места, где кадр резко меняется, и разрезать выбранные видеоклипы там (вместе со связанным звуком)."))
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("scissors", .orange)
                        .help(T("Разрезать") + ": " + T("Разрезать клип на месте указателя (S или ⌘B); склеить два выбранных клипа, идущих друг за другом по одному файлу"))
                    MFrozenMenu(key: mfKey("L432")) {
                        Button(T("Выделить всё") + "\t⌘A") { m.selectAllClips() }
                            .help(T("Выделить все клипы монтажа на всех дорожках, кроме закрытых замком."))
                        Button(T("Выделить всю дорожку") + "\t⌃⌘A") { m.selectTrack() }
                            .help(T("Выделить все клипы дорожки выбранного клипа (или дорожки, выбранной щелчком), целиком и вместе со связанными."))
                        Button(T("Копировать")) { m.copySelection() }.disabled(m.selection == nil)
                        Divider()
                        Button(T("Выделить дорожку правее") + "\t⇧⌘A") { m.selectRight(allTracks: false) }
                            .help(T("Выделить клипы одной дорожки с указателя и правее, целиком (и те, через которые проходит указатель). Дорожка — выбранного клипа или выбранная щелчком по названию; если ничего не выбрано, то дорожка клипа на указателе."))
                        Button(T("Копировать дорожку правее") + "\t⇧⌘C") { m.copyRight(allTracks: false) }
                            .help(T("Те же клипы выделяются и копируются; вставка — как обычно."))
                        Button(T("Вырезать дорожку правее") + "\t⇧⌘X") { m.cutRight(allTracks: false) }
                            .help(T("Клипы выбранной дорожки с указателя и правее, целиком, уходят в буфер и убираются со стола; остальное не сдвигается."))
                        Divider()
                        Button(T("Выделить весь монтаж правее") + "\t⌥⇧⌘A") { m.selectRight(allTracks: true) }
                            .help(T("То же на всех дорожках сразу: весь монтаж с указателя и правее, целыми клипами."))
                        Button(T("Копировать весь монтаж правее") + "\t⌥⇧⌘C") { m.copyRight(allTracks: true) }
                            .help(T("Весь монтаж с указателя и правее выделяется и копируется; вставка — как обычно."))
                        Button(T("Вырезать весь монтаж правее") + "\t⌥⇧⌘X") { m.cutRight(allTracks: true) }
                            .help(T("Весь монтаж с указателя и правее уходит в буфер и убирается со стола; вставка — как обычно."))
                        Divider()
                        Button(T("Вставить")) { m.paste() }.disabled(!m.canPaste)
                        Button(T("Дублировать")) { m.duplicate() }.disabled(m.selection == nil)
                        Divider()
                        Button(T("Копировать свойства клипа") + "\t⌥⌘C") { m.copyProps() }.disabled(m.selected == nil)
                        Button(T("Вставить свойства на выбранные") + "\t⌥⌘V") { m.pasteProps() }.disabled(!m.canPasteProps)
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("doc.on.doc", .blue)
                        .help(T("Копирование") + ": " + T("Копировать выделенное (⌘C), вставить на место указателя (⌘V), сделать копию сразу за выделенным (⌘D)"))
                    MFrozenMenu(key: mfKey("L459")) {
                        Button(T("Удалить")) { m.deleteSelected() }
                        Button(T("Удалить и сдвинуть остальные")) { m.deleteAndClose() }
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("trash", .red)
                        .help(T("Удалить"))
                        .disabled(m.selection == nil).help(T("Удалить клип (⌫); ⇧⌫ — удалить и сдвинуть остальные"))
                    }
                    MToolGroup {
                    MFrozenMenu(key: mfKey("L467")) {
                        Button(T("Обычный титр")) { m.addTitle() }
                        Button(T("Художественные титры…")) { MontageTitleLibraryController.shared.show() }
                        Button(T("Значки…")) { MontageIconLibraryController.shared.show() }
                        Divider()
                        Button(T("Корректирующий слой")) { m.addTitle(adjustment: true) }
                        Button(T("Скрыть область (размытие, мозаика)")) { m.addHideLayer() }
                        Divider()
                        Button(T("Загрузить субтитры (SRT)…")) { m.importSRT() }
                        Button(T("Сохранить субтитры (SRT)…")) { m.exportSRT() }.disabled(m.subtitleClips.isEmpty)
                        Button(T("Подогнать субтитры под кадр")) { m.fitSubtitlesToFrame() }.disabled(m.subtitleClips.isEmpty)
                            .help(T("Размер и жирность подбираются так, чтобы субтитры помещались в кадр; длинные собираются в две строки"))
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("textformat", .purple)
                        .help(T("Титры") + ": " + T("Обычный титр — текст на месте указателя; «Художественные титры» открывают окно готовых шаблонов, которые можно перетащить на монтажный стол"))
                    }
                    MToolGroup {
                    MFrozenMenu(key: mfKey("L482")) {
                        Button(T("Оторвать звук")) { m.detachAudio() }.disabled(!m.canDetachAudio)
                        Button(T("Вернуть звук в видео")) { m.reattachAudio() }.disabled(!m.canReattachAudio)
                        Button(T("Убрать паузы…")) { m.removeSilence() }.disabled(m.selection == nil)
                            .help(T("Найти тишину в звуке выбранного клипа и вырезать её, остальное сдвинется вплотную"))
                        Divider()
                        Button(MontageRecorder.shared.busy ? T("Остановить запись") : T("Записать голос")) {
                            let r = MontageRecorder.shared
                            if r.busy { r.stop() } else { r.start() }
                        }
                        .help(T("Записать голос: звук с микрофона ложится на звуковую дорожку, пока проигрывается монтаж. Лучше в наушниках, чтобы звук монтажа не попал в запись."))
                        Menu(T("Источник и дорожка записи")) {
                            let r = MontageRecorder.shared
                            Text(T("Источник звука"))
                            ForEach(r.devices, id: \.uniqueID) { d in
                                Toggle(d.localizedName, isOn: Binding(get: { r.deviceID == d.uniqueID }, set: { _ in r.deviceID = d.uniqueID }))
                            }
                            Divider()
                            Text(T("Дорожка для записи"))
                            Toggle(T("Свободная"), isOn: Binding(get: { r.trackOrdinal < 0 }, set: { _ in r.trackOrdinal = -1 }))
                            ForEach(MTracks.audioTracks, id: \.self) { t in
                                Toggle(MTracks.name(t), isOn: Binding(get: { r.trackOrdinal == t - MTracks.video }, set: { _ in r.trackOrdinal = t - MTracks.video }))
                            }
                        }
                        Divider()
                        Menu(T("Дакинг")) {
                            Toggle(T("Дакинг включён"), isOn: Binding(get: { m.project.duckOn == true }, set: { m.setDuck(on: $0) }))
                                .disabled(m.duckTrackSet.isEmpty)
                            Divider()
                            Text(T("Дорожки диктора"))
                            ForEach(MTracks.audioTracks, id: \.self) { t in
                                Toggle(MTracks.name(t), isOn: Binding(get: { m.duckTrackSet.contains(t - MTracks.video) }, set: { _ in m.toggleDuckTrack(t) }))
                            }
                            Divider()
                            Picker(T("Приглушать на"), selection: Binding(get: { m.project.duckDepth ?? 12 }, set: { m.setDuck(depth: $0, attack: nil, release: nil) })) {
                                ForEach([6.0, 9, 12, 15, 18, 24], id: \.self) { Text("\(Int($0)) " + T("дБ")).tag($0) }
                            }
                            Picker(T("Скорость приглушения"), selection: Binding(get: { m.project.duckAttack ?? 120 }, set: { m.setDuck(depth: nil, attack: $0, release: nil) })) {
                                ForEach([30.0, 60, 120, 250, 500], id: \.self) { Text("\(Int($0)) " + T("мс")).tag($0) }
                            }
                            Picker(T("Возврат громкости"), selection: Binding(get: { m.project.duckRelease ?? 700 }, set: { m.setDuck(depth: nil, attack: nil, release: $0) })) {
                                ForEach([300.0, 500, 700, 1000, 1500, 2500], id: \.self) { Text("\(Int($0)) " + T("мс")).tag($0) }
                            }
                        }
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("speaker.wave.2", .green)
                        .help(T("Звук") + ": " + T("Оторвать звук от видео на отдельную дорожку или вернуть его обратно; записать голос; дакинг — остальной звук притухает, пока говорит диктор"))
                    MFrozenMenu(key: mfKey("L529")) {
                        Button(T("Связать выбранные")) { m.linkSelected() }.disabled(m.selectedIDs.count < 2)
                        Button(T("Связать с другим клипом…")) { m.linkingFrom = m.selection }.disabled(m.selection == nil)
                        Button(T("Отвязать")) { m.unlinkSelected() }.disabled(m.selected?.linkID == nil)
                        Divider()
                        Button(T("Свернуть в составной клип")) { m.makeCompound() }.disabled(!m.canMakeCompound)
                            .help(T("Выбранные клипы (вместе со связанными) собираются в один клип-файл сразу: просмотр и вывод читают его, а не пересобирают слои."))
                        Button(T("Свернуть весь монтаж в составной клип")) { m.makeCompound(all: true) }.disabled(!m.canMakeCompoundAll)
                            .help(T("Все клипы на всех дорожках (картинка, титры, звук) собираются в один клип, как они сейчас выглядят и звучат"))
                        Button(T("Развернуть составной клип")) { m.expandCompound() }.disabled(!m.canExpandCompound)
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("link", .teal)
                        .help(T("Связи") + ": " + T("Связать клипы, чтобы они резались, двигались и удалялись вместе; свернуть несколько клипов в один составной"))
                    if m.linkingFrom != nil {
                        Text(T("Щёлкните по клипу, с которым связать (Esc — отмена)")).font(.caption).foregroundColor(.orange)
                    }
                    MFrozenMenu(key: mfKey("L545")) {
                        Button(T("Добавить дорожку видео")) { m.addTrack(video: true) }
                            .disabled(MTracks.video >= MTracks.maxEach)
                        Button(T("Добавить дорожку звука")) { m.addTrack(video: false) }
                            .disabled(MTracks.audio >= MTracks.maxEach)
                        Divider()
                        Button(T("Убрать все пустые дорожки")) { m.removeEmptyTracks() }
                            .disabled(!m.canRemoveEmptyTracks)
                        ForEach(MTracks.order, id: \.self) { t in
                            Button(T("Убрать дорожку") + " " + MTracks.name(t)) { m.removeTrack(t) }
                                .disabled(!m.canRemoveTrack(t))
                        }
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("rectangle.stack.badge.plus", .purple)
                        .help(T("Дорожки") + ": " + T("Добавить дорожку видео или звука"))
                    MFrozenMenu(key: mfKey("L560")) {
                        Button(T("Поставить закладку") + "\tM") {
                            let t = m.playhead
                            if let txt = askMontageName(T("Закладка на") + " " + mtTime(t), initial: "", allowEmpty: true) { m.addTimelineMark(at: t, text: txt) }
                        }
                        Button(m.timelineLabelsOn ? T("Убрать подписи") : T("Включить подписи")) { m.setTimelineLabels(!m.timelineLabelsOn) }
                        Divider()
                        Button(T("К предыдущей закладке")) { m.jumpTimelineMark(forward: false) }
                            .disabled((m.project.bookmarks ?? []).isEmpty)
                        Button(T("К следующей закладке")) { m.jumpTimelineMark(forward: true) }
                            .disabled((m.project.bookmarks ?? []).isEmpty)
                        Button(T("Все закладки…")) { m.bookmarksOpen = true }
                        Divider()
                        Button(T("Начало зоны") + "\t[ , I") { m.setMarkIn() }
                        Button(T("Конец зоны") + "\t] , O") { m.setMarkOut() }
                        Divider()
                        Button(T("Удалить перед зоной") + "\t⌥[") { m.deleteBeforeZone() }.disabled(m.project.markIn == nil)
                        Button(T("Удалить после зоны") + "\t⌥]") { m.deleteAfterZone() }.disabled(m.project.markOut == nil)
                        Button(T("Убрать отметки") + "\t⌥X") { m.clearMarks() }.disabled(!m.hasMarks)
                        Button(T("Удалить зону") + "\t⌦") { m.deleteZone() }.disabled(!m.hasZone)
                    } label: { Text("") }
                        .menuStyle(.borderlessButton).fixedSize().mMenuIcon("bookmark", .sky)
                        .help(T("Закладка") + ": " + T("Закладки на линии времени монтажа: поставить на месте маркера (M), подписи, переходы и список всех закладок"))
                    }
                    MToolGroup {
                    Button { m.setMarkIn() } label: { MBracketTile("[") }
                        .buttonStyle(.borderless)
                        .help(T("Начало диапазона ([): с положения маркера; ⌥[ — удалить всё перед зоной. Как I"))
                    Button { m.clearMarks() } label: { MIconTile("xmark", .gray) }
                        .buttonStyle(.borderless)
                        .disabled(!m.hasMarks)
                        .help(T("Убрать отметки зоны (⌥X)"))
                    Button { m.setMarkOut() } label: { MBracketTile("]") }
                        .buttonStyle(.borderless)
                        .help(T("Конец диапазона (]): с положения маркера; ⌥] — удалить всё после зоны. Как O. ⌥X — убрать отметки, Del — удалить зону"))
                    }
                    Spacer()
                    MToolGroup {
                    Button { m.undo() } label: { MIconTile("arrow.uturn.backward", .gray) }
                        .buttonStyle(.borderless)
                        .disabled(!m.canUndo).help(T("Отменить (⌘Z)"))
                    Button { m.redo() } label: { MIconTile("arrow.uturn.forward", .gray) }
                        .buttonStyle(.borderless)
                        .disabled(!m.canRedo).help(T("Вернуть (⇧⌘Z)"))
                    }
                    MToolGroup {
                    Button { m.skimOn.toggle() } label: {
                        Image(systemName: "cursorarrow.motionlines").foregroundColor(m.skimOn ? .accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(m.skimOn ? T("Просмотр наведением включён: в окне просмотра кадр под мышью, маркер стоит на месте. Нажмите, чтобы выключить") : T("Просмотр наведением выключен. Нажмите, чтобы включить: в окне просмотра будет кадр под мышью"))
                    }
                    MToolGroup {
                    let one = MontageWindowController.layout == 1
                    Image(systemName: "arrow.up.and.down").foregroundColor(.secondary)
                    Slider(value: one ? $trackH1 : $trackH, in: one ? MTrackHeight.one : MTrackHeight.multi)
                        .frame(width: one ? 60 : 80, height: 22)
                        .help(T("Высота дорожек. В одном окне — в небольших пределах, в двух и четырёх окнах — шире; у каждого режима своя"))
                    Button { if one { trackH1 = 46 } else { trackH = 46 } } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.plain).foregroundColor(.secondary).help(T("Стандартная высота дорожек"))
                    }
                    MToolGroup {
                    Image(systemName: "minus.magnifyingglass").foregroundColor(.secondary)
                    ZStack {
                        Slider(value: Binding(get: { m.zoomPos }, set: { m.zoomPos = $0 }), in: 0...1)
                    }
                    .frame(width: 110, height: 22)
                    .help(T("Масштаб стола. Левее — мельче (самый мелкий: весь проект занимает пятую часть ширины стола), правее — крупнее"))
                    Image(systemName: "plus.magnifyingglass").foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.primary.opacity(0.03))
                Divider()
                MontageTimeline(m: m)
            }
    }
}

/// Одна панель «Монтажа» в отдельном окне (режим раздельных окон)
struct MontageDockView: View {
    enum Kind { case top, library, preview, properties, timeline }
    let kind: Kind
    @ObservedObject var m: MontageModel
    @StateObject private var exportSettings = MontageExportSettings()
    @State private var showExport = false
    @State private var showComponents = false
    @State private var targeted = false
    @AppStorage("montageTopLibW") private var libWSaved: Double = 268     // ширина библиотеки в верхнем окне (режим «Два окна»)
    @AppStorage("montageTopPropW") private var propWSaved: Double = 300   // ширина свойств
    @State private var libStart: CGFloat? = nil
    @State private var propStart: CGFloat? = nil
    private var libW: Binding<CGFloat> { Binding(get: { CGFloat(libWSaved) }, set: { libWSaved = Double($0) }) }
    private var propW: Binding<CGFloat> { Binding(get: { CGFloat(propWSaved) }, set: { propWSaved = Double($0) }) }

    var body: some View {
        Group {
            switch kind {
            case .top:
                VStack(spacing: 0) {
                    MontageBanners(m: m)
                    HStack(spacing: 0) {
                        MediaBin(m: m).frame(width: CGFloat(libWSaved)).mZone()
                            // окно не уже, чем библиотека, просмотр и свойства вместе: иначе свойства обрезаются правым краем
                            .background(MWindowMinWidth(width: CGFloat(libWSaved) + CGFloat(propWSaved) + 320 + 40, height: 460))
                        MDivider(width: libW, range: 250...720, grow: 1, store: $libStart)
                        MontagePreview(m: m).frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity).mZone()
                        MDivider(width: propW, range: 260...720, grow: -1, store: $propStart)
                        VStack(spacing: 6) {
                            MontageProjectBar(m: m, showExport: $showExport, showComponents: $showComponents)
                            MontageInspector(m: m).mZone()
                        }
                        .frame(width: CGFloat(propWSaved))
                    }
                    .padding(6)
                }
                .fileDrop(targeted: $targeted, ignoreText: true) { m.dropFiles($0) }
                .alert(isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) {
                    Alert(title: Text(m.message ?? ""), dismissButton: .default(Text("OK")))
                }
                .sheet(isPresented: $showComponents) { MontageComponentsSheet(close: { showComponents = false }) }
                .sheet(isPresented: $showExport) { MontageExportSheet(m: m, s: exportSettings, close: { showExport = false }) }
            case .library:
                MediaBin(m: m).mZone().padding(6)
                    .fileDrop(targeted: $targeted, ignoreText: true) { m.dropFiles($0) }
            case .preview:
                VStack(spacing: 0) {
                    MontageBanners(m: m)
                    MontagePreview(m: m).frame(maxWidth: .infinity, maxHeight: .infinity).mZone().padding(6)
                }
                .fileDrop(targeted: $targeted, ignoreText: true) { m.dropFiles($0) }
                .alert(isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) {
                    Alert(title: Text(m.message ?? ""), dismissButton: .default(Text("OK")))
                }
            case .properties:
                VStack(spacing: 6) {
                    MontageProjectBar(m: m, showExport: $showExport, showComponents: $showComponents)
                    MontageInspector(m: m).mZone()
                }
                .padding(6)
                .sheet(isPresented: $showComponents) { MontageComponentsSheet(close: { showComponents = false }) }
                .sheet(isPresented: $showExport) { MontageExportSheet(m: m, s: exportSettings, close: { showExport = false }) }
            case .timeline:
                MontageTimelineZone(m: m).mZone().padding(6)
                    .sheet(isPresented: $m.bookmarksOpen) { MontageBookmarksSheet(m: m, close: { m.bookmarksOpen = false }) }
            }
        }
    }
}

/// Вертикальная перегородка между зонами: тянется мышью, ширина соседней зоны меняется (grow 1 — зона слева, -1 — справа)
struct MDivider: View {
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>
    let grow: CGFloat
    @Binding var store: CGFloat?

    var body: some View {
        ZStack { Capsule().fill(Color.secondary.opacity(0.45)).frame(width: 3, height: 44) }
            .frame(width: 10).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if store == nil { store = width }
                    width = min(max((store ?? width) + grow * v.translation.width, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in store = nil })
            .help(T("Потяните, чтобы изменить ширину"))
    }
}

extension Notification.Name {
    static let montageSplitChanged = Notification.Name("MontageSplitChanged")
}

// MARK: - Панель инструментов

struct MontageProjectBar: View {
    @ObservedObject var m: MontageModel
    // ffmpeg находится в фоне уже после того, как панель нарисована: панель следит за ним, иначе «Вывод в файл…» оставался
    // неактивным, пока что-нибудь другое (щелчок по дорожкам) не перерисует её
    @ObservedObject private var tools = ToolsManager.shared
    @Binding var showExport: Bool
    @Binding var showComponents: Bool
    @State private var proxyOn = MProxy.enabled

    /// Готовые размеры кадра: подпись и «ширина x высота»
    static let presets: [(String, String)] = [
        ("16:9  3840×2160  4K", "3840x2160"), ("16:9  2560×1440", "2560x1440"), ("16:9  1920×1080  Full HD", "1920x1080"),
        ("16:9  1280×720  HD", "1280x720"), ("16:9  854×480", "854x480"),
        ("9:16  1080×1920", "1080x1920"), ("9:16  720×1280", "720x1280"),
        ("4:5  1080×1350", "1080x1350"), ("1:1  1080×1080", "1080x1080"),
        ("4:3  1440×1080", "1440x1080"), ("3:4  1080×1440", "1080x1440"),
        ("21:9  2560×1080", "2560x1080"), ("2:1  2160×1080", "2160x1080")
    ]

    private func setSize(_ v: String) {
        let p = v.split(separator: "x").compactMap { Int($0) }
        if p.count == 2 { m.checkpoint(); m.project.width = p[0]; m.project.height = p[1] }
    }

    var body: some View {
        let cur = "\(m.project.width)x\(m.project.height)"
        HStack(spacing: 8) {
            MFrozenMenu(key: mfKey("L744\(ToolsManager.shared.tools != nil)\(m.engineActive)")) {      // ffmpeg и движок в ключе: меню не застревает в состоянии «ещё не готово»
                Button(T("Открыть")) { MontageIO.open(m) }
                Button(T("Сохранить")) { MontageIO.save(m, asNew: false) }
                Button(T("Сохранить как…")) { MontageIO.save(m, asNew: true) }
                Button(T("Новый проект")) { confirmNew() }
                Divider()
                Menu(T("Размер кадра")) {
                    if !Self.presets.contains(where: { $0.1 == cur }) {
                        Button("✓ " + T("Свой") + "  \(m.project.width)×\(m.project.height)") {}
                        Divider()
                    }
                    ForEach(Self.presets, id: \.1) { pr in
                        Button((cur == pr.1 ? "✓ " : "") + pr.0) { setSize(pr.1) }
                    }
                    Divider()
                    Button(T("По выбранному клипу")) { m.frameSizeFromSelected() }.disabled(!m.canFrameSizeFromSelected)
                    Toggle(T("По первому клипу на пустом столе"), isOn: Binding(get: { MontageModel.sizeFromFirst }, set: { UserDefaults.standard.set($0, forKey: MontageModel.sizeFromFirstKey) }))
                    Divider()
                    Menu(T("Умное вписывание по объекту")) {
                        Button(T("Вертикаль 9:16 (1080×1920)")) { m.smartConform(size: (1080, 1920)) }
                        Button(T("Вертикаль 4:5 (1080×1350)")) { m.smartConform(size: (1080, 1350)) }
                        Button(T("Квадрат 1:1 (1080×1080)")) { m.smartConform(size: (1080, 1080)) }
                        Button(T("Горизонталь 16:9 (1920×1080)")) { m.smartConform(size: (1920, 1080)) }
                        Divider()
                        Button(T("В текущем кадре")) { m.smartConform(size: nil) }
                    }
                    .help(T("Меняет размер кадра проекта, а клипы на весь кадр заполняют его целиком: программа находит в кадре человека или главный предмет и ведёт «камеру» за ним. Клипы со своей рамкой, размером или движением не трогаются."))
                    Divider()
                    Button(T("Свой размер…")) {
                        if let r = askMontageFrameSize(width: m.project.width, height: m.project.height) { m.checkpoint(); m.project.width = r.0; m.project.height = r.1 }
                    }
                }
                Menu(T("Частота кадров")) {
                    ForEach([24, 25, 30, 50, 60], id: \.self) { f in
                        Button((m.project.fps == f ? "✓ " : "") + "\(f) " + T("кадр/с")) { m.project.fps = f }
                    }
                }
                Divider()
                Button(T("Вывод в файл…")) { showExport = true }
                    .disabled(m.total < 0.1 || ToolsManager.shared.tools == nil)
                Button(T("Быстрый черновой вывод…")) { m.draftExport() }
                    .disabled(m.total < 0.1 || !m.engineActive)
                    .help(T("Тем же движком, что и просмотр, системным кодировщиком — в разы быстрее обычного вывода. Для показа и согласования: H.264, без общей громкости проекта, эффекты в качестве просмотра. В пределах отметок «вход» и «выход», если они стоят."))
                Button(T("Вывод выбранных дорожек в библиотеку…")) { m.exportSelectedTracksToLibrary() }
                    .disabled(!m.canExportTracks)
                    .help(T("Выводит в файл только выбранную дорожку или дорожки выбранных клипов, в пределах отметок «вход» и «выход», и сразу кладёт файл в библиотеку."))
                Menu(T("Экспорт для другой программы")) {
                    ForEach(MExchangeFormat.allCases, id: \.self) { f in
                        Button(f.title) { MExchange.run(f, m) }
                    }
                }
                Divider()
                Menu(T("Просмотр")) {
                    Toggle(T("Лёгкие копии тяжёлых видео"), isOn: Binding(get: { proxyOn }, set: { v in
                        proxyOn = v
                        UserDefaults.standard.set(v, forKey: MProxy.settingKey)
                        if v { m.probeMissing() }
                    }))
                        .help(T("4K, HEVC, ProRes и другие тяжёлые ролики копируются в фоне в уменьшенный вид, и просмотр идёт по ним. Вывод в файл всегда берёт исходники"))
                    Toggle(T("Старый путь (через ffmpeg)"), isOn: Binding(get: { !MEngine.enabled }, set: { v in
                        UserDefaults.standard.set(v, forKey: MEngine.settingKey)
                        m.updateEngine()
                    }))
                        .help(T("Новый движок показывает монтаж сразу, без сборки кусков. Включите старый путь, если в новом что-то выглядит не так"))
                    Button(T("Журнал просмотра…")) { m.showBuildLog() }
                        .help(T("Почему просмотр идёт старым путём и какие куски собирались"))
                }
                Menu(T("Очистить")) {
                    Button(T("Готовый просмотр")) { m.clearPreviewCache(); m.schedulePrep(delay: 1) }
                        .help(T("Собранные куски просмотра и подготовленные в фоне разворот, стабилизация, звук и эффекты. Нужное соберётся заново"))
                    Button(T("Лёгкие копии")) { MProxy.clear() }
                    Button(T("Файлы масок")) { MAutoMaskMaker.clear() }
                        .help(T("Удаляет готовые файлы масок по человеку и предмету. Клипы с масками снова станут обычными, маску можно сделать заново."))
                }
                Button(T("Компоненты (ffmpeg)…")) { showComponents = true }
                Divider()
                Menu(T("Окна монтажа")) {
                    ForEach([(1, "Одно окно"), (2, "Два окна"), (4, "Четыре окна")], id: \.0) { n, title in
                        Button((MontageWindowController.layout == n ? "✓ " : "") + T(title)) {
                            DispatchQueue.main.async { MontageWindowController.shared.setLayout(n) }
                        }
                    }
                }
            } label: {
                Text(T("Проект"))
            }
            .menuStyle(.borderlessButton).fixedSize().mMenuIcon("folder", .purple)
            .help(T("Открыть и сохранить проект, размер кадра, частота кадров, вывод в файл"))
            HStack(spacing: 5) {
            MFrozenMenu(key: mfKey("L_ai\(AIClient.ready)")) {
                let ok = AIClient.ready         // без настроенного помощника (сеть или локальная модель) пункты, которым он нужен, серые
                Button(T("Команда монтажёру…")) { m.aiCommand() }.disabled(!ok)
                    .help(T("Опишите словами, что сделать со столом: помощник составит список действий, и вы подтвердите его"))
                Button(T("Разобрать библиотеку")) { m.aiAnalyseLibrary() }.disabled(!AICfg.canSee || m.project.media.isEmpty)
                    .help(T("Разберёт библиотеку: каталог материала, закладки «кто и где» у видео, затем отчёт о сделанном; разобранное пропускается, «Отмена» в любой момент"))
                Button(T("Каталог материала…")) { MontageCatalogController.shared.show() }.disabled(!AICfg.canSee)
                    .help(T("Помощник разбирает все ролики, фото и звук библиотеки; нужна сеть, которая читает картинки: в сети или локальная"))
                Divider()
                Menu(T("Сценарии")) {
                    Button(T("Слайд-шоу из фото библиотеки")) { m.aiSlideshow() }
                        .help(T("Все фото библиотеки подряд, случайные переходы, наезды и панорамы, затемнение в конце и подходящая музыка (если звук разобран в каталоге)"))
                    Button(T("Монтаж под ритм музыки…")) { m.aiBeatScenario() }
                        .help(T("Склейки клипов ставятся на биты музыки: темп и биты находятся по самому звуку; клипы — выбранные или все на нижней видеодорожке, музыка — выбранный или самый длинный звуковой клип"))
                    Button(T("Расставить переходы…")) { m.aiRandomTransitionsScenario() }.disabled(m.project.clips.count < 2)
                        .help(T("На стыки выбранных клипов (или всех клипов стола) ставится выбранный переход или случайные (соседние не повторяются) заданной длины; клипы втягиваются друг на друга, если включено прилипание. Нейросеть не нужна"))
                    Button(T("Разрезать по сменам плана…")) { m.splitByScenes() }.disabled(m.selection == nil)
                        .help(T("Выбранный клип режется в местах резкой смены кадра; нейросеть не нужна"))
                    Button(T("Разрезать по закладкам")) { m.aiCutByMarksScenario() }.disabled(m.selectedClips.isEmpty)
                        .help(T("Выбранные видеоклипы режутся по закладкам «кто и где», которые поставил помощник: в месте настоящей смены плана, точно по кадру; закладки файла заменяются закладками стола с теми же названиями"))
                    Button(T("Найти объекты и поставить закладки…")) { m.aiObjectsScenario() }.disabled(m.project.clips.isEmpty)
                        .help(T("Напишите словами, что искать в кадрах выбранных клипов (или всех клипов стола): люди, лица, кошки и собаки, текст, штрихкоды, номера, транспорт, вода, небо и другое. Там, где это появляется, встанут жёлтые закладки файла. Простое находится без нейросети, сложное («красная машина») ищет помощник ИИ, если он видит картинки"))
                    Button(T("Закладки стола по жёлтым")) { m.marksToTimelineScenario() }
                        .help(T("Жёлтые закладки файлов на клипах повторяются закладками на линии времени с теми же названиями; жёлтые остаются. Клипы — выбранные или все"))
                    Button(T("Вертикальное видео 9:16")) { m.aiVerticalScenario() }
                        .help(T("Кадр 9:16, который следит за главным объектом, переходы и субтитры из речи; клипы — выбранные или все видео стола"))
                }
                Menu(T("Субтитры")) {
                    Button(T("Субтитры из речи клипа")) { m.aiSubtitlesFromSpeech() }.disabled(m.selection == nil)
                        .help(T("Речь выбранного клипа распознаётся и ложится на стол субтитрами"))
                    Button(T("Субтитры на другом языке…")) { m.aiSubtitlesInLanguage() }.disabled(m.selection == nil).disabled(!ok)
                        .help(T("Укажите язык речи и язык субтитров: помощник распознает речь выбранного клипа, переведёт и разобьёт по смыслу, субтитры сразу лягут на стол"))
                    Button(T("Исправить текст субтитров")) { m.aiFixSubtitles() }.disabled(!ok)
                        .help(T("Помощник исправит орфографию, пунктуацию и ошибки распознавания в субтитрах на столе"))
                    Button(T("Перевести субтитры…")) { m.aiTranslateSubtitles() }.disabled(!ok)
                        .help(T("Помощник переведёт субтитры на столе на другой язык"))
                    Button(T("Разбить субтитры по смыслу")) { m.aiResplitSubtitles() }.disabled(!ok)
                        .help(T("Речь выбранного клипа заново делится на реплики по смыслу: не рвутся предлоги и устойчивые сочетания"))
                }
                Menu(T("Речь и поиск")) {
                    Button(T("Найти лучшие моменты…")) { m.aiHighlights() }.disabled(m.selection == nil).disabled(!ok)
                        .help(T("Помощник прочитает расшифровку речи выбранного клипа и отметит самые яркие и важные моменты"))
                    Button(T("Найти по смыслу…")) { m.aiSearch() }.disabled(m.selection == nil).disabled(!ok)
                        .help(T("Опишите словами, что искать в речи клипа: помощник отметит места по смыслу"))
                    Button(T("Почистить речь…")) { m.aiCleanSpeech() }.disabled(m.selection == nil).disabled(!ok)
                        .help(T("Запинки, слова-паразиты и повторы фраз: помощник покажет список, вырежется только после подтверждения"))
                }
                Menu(T("Для публикации")) {
                    Button(T("Главы и описание…")) { m.aiChapters() }.disabled(m.selection == nil).disabled(!ok)
                        .help(T("Заголовок, описание, теги и главы с тайм-кодами по речи клипа; главы можно поставить закладками"))
                    Button(T("Пересказ")) { m.aiSummary() }.disabled(m.selection == nil).disabled(!ok)
                        .help(T("Краткий пересказ речи клипа и главные мысли"))
                }
                Menu(T("Разметка")) {
                    Button(T("Разметить кадры: кто и где…")) { m.aiLabelFile() }.disabled(m.selection == nil || !AICfg.canSee)
                        .help(AICfg.canSee ? T("Помощник посмотрит кадры выбранных видеоклипов и поставит закладки файла: кто или что и где находится. Работает и с моделью в сети, и с локальной.")
                                           : AICfg.cannotSeeHint)
                    Divider()
                    Button(T("Найти по описанию…")) { m.aiFindByDescription() }.disabled(!ok)
                        .help(T("Поиск по закладкам файлов библиотеки: «человек в красной куртке», «кадры с морем». Найденное можно положить на стол или отметить закладками."))
                    Button(T("Подобрать перебивки…")) { m.aiBroll() }.disabled(m.selection == nil).disabled(!ok)
                        .help(T("Для речи выбранного клипа помощник предложит, какие кадры других файлов положить поверх (по закладкам файлов)"))
                    Button(T("Выбрать лучший дубль…")) { m.aiPickTake() }.disabled(m.selectedClips.count < 2).disabled(!ok)
                        .help(T("Выберите несколько дублей одной сцены: помощник сравнит речь и кадры и предложит оставить лучший"))
                    Divider()
                    Button(T("Сводка по проекту…")) { m.aiProjectSummary() }.disabled(!ok)
                        .help(T("О чём проект, из каких частей он состоит и чего не хватает"))
                }
                Menu(T("Видео обработка")) {
                    Button(T("Размыть лица")) { m.aiQuick("hide", ["what": "faces", "mode": "blur"]) }.disabled(m.project.clips.isEmpty)
                        .help(T("Помощник найдёт лица на выбранных клипах (а без выбора — на всём столе) и поставит слои размытия, которые следуют за лицом"))
                    Button(T("Размыть номера машин")) { m.aiQuick("hide", ["what": "plates", "mode": "blur"]) }.disabled(m.project.clips.isEmpty)
                        .help(T("Помощник найдёт автомобильные номера и поставит слои размытия, которые следуют за номером; мелкие и смазанные номера могут быть пропущены"))
                    Button(T("Размыть текст (экраны, документы, вывески)")) { m.aiQuick("hide", ["what": "text", "mode": "blur"]) }.disabled(m.project.clips.isEmpty)
                        .help(T("Помощник найдёт текст на выбранных клипах (а без выбора — на всём столе): надписи на экранах, документах и вывесках — и поставит слои размытия, которые следуют за ним; мелкий и смазанный текст может быть пропущен"))
                    Button(T("Размыть штрихкоды и QR-коды")) { m.aiQuick("hide", ["what": "codes", "mode": "blur"]) }.disabled(m.project.clips.isEmpty)
                        .help(T("Помощник найдёт штрихкоды и QR-коды и поставит слои размытия, которые следуют за ними"))
                    Button(T("Размыть животных")) { m.aiQuick("hide", ["what": "animals", "mode": "blur"]) }.disabled(m.project.clips.isEmpty)
                        .help(T("Помощник найдёт кошек и собак (так умеет система) и поставит слои размытия, которые следуют за животным"))
                    Button(T("Закрыть лица мозаикой")) { m.aiQuick("hide", ["what": "faces", "mode": "mosaic"]) }.disabled(m.project.clips.isEmpty)
                    Button(T("Закрыть номера мозаикой")) { m.aiQuick("hide", ["what": "plates", "mode": "mosaic"]) }.disabled(m.project.clips.isEmpty)
                    Divider()
                    Button(T("Подобрать фото к ролику…")) { m.aiPhotosMenu() }.disabled(m.selected?.kind != .video || !m.project.media.contains { $0.isImage }).disabled(!ok)
                        .help(T("Выберите ролик на столе: помощник подберёт к нему фото из библиотеки и положит их поверх на свободную дорожку, поровну по времени ролика"))
                    Button(T("Коллаж из выбранных")) { m.aiQuick("collage") }.disabled(m.selectedIDs.count < 2)
                        .help(T("Выбранные клипы встают рядом в сетку и играют одновременно"))
                    Button(T("Выровнять картинку между клипами")) { m.aiQuick("matchlook") }.disabled(m.project.clips.count < 2)
                        .help(T("Яркость, цвет и теплота клипов подгоняются под среднее"))
                    Divider()
                    Menu(T("Перекадрировать")) {
                        Button(T("Вертикальное 9:16")) { m.aiQuick("reframe", ["format": "vertical"]) }
                        Button(T("Квадрат 1:1")) { m.aiQuick("reframe", ["format": "square"]) }
                        Button(T("Горизонтальное 16:9")) { m.aiQuick("reframe", ["format": "horizontal"]) }
                    }.disabled(m.project.clips.isEmpty)
                }
                Menu(T("Оформление")) {
                    Button(T("Титры по настроению клипов…")) { m.aiMoodTitles() }.disabled(m.selection == nil || !AICfg.canSee)
                        .help(AICfg.canSee ? T("Выберите один или несколько клипов: помощник посмотрит их кадры и подберёт к каждому шаблон художественного титра и текст")
                                           : AICfg.cannotSeeHint)
                    Button(T("Подобрать музыку по настроению…")) { m.aiPickMusic() }.disabled(m.aiMusicState().total == 0).disabled(!ok)
                        .help(T("Помощник выберет из звуковых файлов библиотеки те, что подходят по настроению; нужно, чтобы звук был разобран в каталоге материала"))
                }
                Button(T("Проверить проект")) { m.aiReview() }
                    .help(T("Пустые места, сломанные переходы, потерянные файлы, тихий звук; если помощник видит картинки, он ещё смотрит выборку кадров (тёмные и размытые кадры, лишние предметы); замечания можно отметить закладками и попросить совет"))
                Divider()
                if !ok { Text(T("Серые пункты работают с помощником ИИ — настройте его")) }
                Button(T("Настройки помощника…")) { AIAssistant.showSettings() }
            } label: { Text(T("ИИ")) }
                .menuStyle(.borderlessButton).fixedSize().mMenuIcon("sparkles", .blue)
                .help(T("Помощник ИИ") + ": " + T("Команды словами, лучшие моменты по расшифровке речи, субтитры из речи, исправление и перевод субтитров"))
                AILamp()
            }
            Spacer(minLength: 0)
            Text("\(m.project.width)×\(m.project.height) · \(m.project.fps) " + T("кадр/с"))
                .font(.caption).foregroundColor(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .mZone()
    }

    private func confirmNew() {
        let a = NSAlert()
        a.messageText = T("Начать новый проект?")
        a.informativeText = T("Дорожки и библиотека будут очищены. Это можно отменить (⌘Z).")
        a.addButton(withTitle: T("Новый проект"))
        a.addButton(withTitle: T("Отмена"))
        if a.runModal() == .alertFirstButtonReturn { m.newProject() }
    }
}

// MARK: - Библиотека файлов

struct MediaBin: View {
    @ObservedObject var m: MontageModel
    @AppStorage("montageLibraryGrid") private var grid = false      // вид библиотеки: список или значки с превью
    @FocusState private var searchFocus: Bool

    private func icon(_ x: MMedia) -> String {
        x.isImage ? "photo" : (x.hasVideo ? "film" : "waveform")
    }

    /// Слова запроса сравниваются без учёта регистра, «ё/е» и других диакритических знаков;
    /// ищется по названию файла, расширению и по виду («видео», «звук», «картинка»)
    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private func matches(_ x: MMedia, _ words: [String]) -> Bool {
        if words.isEmpty { return true }
        let kind = x.isImage ? "картинка изображение фото фотография image photo picture" : (x.hasVideo ? "видео ролик video movie" : "звук аудио музыка audio sound music")
        let notes = (x.note ?? "") + " " + (x.marks ?? []).map { $0.text }.joined(separator: " ")
        let hay = Self.fold(x.name + " " + URL(fileURLWithPath: x.path).pathExtension + " " + kind + " " + notes)
        return words.allSatisfy { hay.contains($0) }
    }

    private var shown: [MMedia] {
        let words = Self.fold(m.libraryQuery).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        return m.project.media.filter { matches($0, words) }
    }

    static func notesHelp(_ x: MMedia) -> String {
        var lines: [String] = []
        if let n = x.note, !n.isEmpty { lines.append(n) }
        for mk in x.marks ?? [] { lines.append(mtTime(mk.time) + (mk.text.isEmpty ? "" : " — " + mk.text)) }
        return lines.joined(separator: "\n")
    }

    /// Значки с превью: плитки подстраиваются под ширину библиотеки
    private func gridBlock(_ items: [MMedia]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 170), spacing: 4, alignment: .top)], alignment: .leading, spacing: 4) {
            ForEach(items) { MediaTile(m: m, x: $0) }
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
    }

    @ViewBuilder
    private func mediaRow(_ x: MMedia) -> some View {
        HStack(spacing: 8) {
                                if m.missingPaths.contains(x.path) {
                                    MIconTile("exclamationmark.triangle.fill", .red)
                                } else {
                                    MIconTile(icon(x), x.isImage ? .orange : (x.hasVideo ? .blue : .green))
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(x.name).font(.system(size: 12, weight: .medium)).foregroundColor(MReportStyle.color(x.isImage ? 1 : (x.hasVideo ? 0 : 2))).lineLimit(1).truncationMode(.middle)
                                    if m.missingPaths.contains(x.path) {
                                        Text(T("файл не найден")).font(.system(size: 10.5)).foregroundColor(.red)
                                    } else {
                                        Text(x.isImage ? T("Картинка") : (x.probed ? mtTime(x.duration) : "…"))
                                            .mNum(10.5).foregroundColor(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                if m.missingPaths.contains(x.path) {
                                    Button(T("Указать…")) { m.relinkAsk(x.path) }
                                        .buttonStyle(MButtonStyle()).controlSize(.small)
                                }
                                if !x.isImage || x.probed {
                                    Button { m.propsMedia = x.id } label: { Image(systemName: "info.circle").font(.system(size: 12, weight: .medium)).foregroundColor(.secondary) }
                                        .buttonStyle(MIconButtonStyle(side: 20)).help(T("Свойства файла: кодек, размер кадра, частота кадров, звук"))
                                }
                                if x.hasNotes {
                                    Button { m.notesMedia = x.id } label: {
                                        HStack(spacing: 2) {
                                            Image(systemName: "bookmark.fill")
                                            if let n = x.marks?.count, n > 0 { Text("\(n)").font(.caption2) }
                                        }
                                        .foregroundColor(.orange)
                                    }
                                    .buttonStyle(.plain).help(MediaBin.notesHelp(x))
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .mHover(7)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill((m.mediaSel == x.id || m.mediaMulti.contains(x.id)) ? Color.accentColor.opacity(0.20) : Color.clear))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder((m.mediaSel == x.id || m.mediaMulti.contains(x.id)) ? Color.accentColor.opacity(0.85) : Color.clear, lineWidth: 1))
                            .padding(.horizontal, 4)
                            .modifier(MediaActions(m: m, x: x))
    }

    private func folderRow(_ f: MFolder) -> some View {
        let open = m.openFolders.contains(f.id)
        let count = m.project.media.filter { $0.folder == f.id }.count
        return HStack(spacing: 6) {
            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 12).foregroundColor(.secondary)
            Image(systemName: open ? "folder.fill" : "folder").foregroundColor(.accentColor)
            Text(f.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text("\(count)").mNum(10.5).foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .mHover(7)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onTapGesture { if open { m.openFolders.remove(f.id) } else { m.openFolders.insert(f.id) } }
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                if let str = obj as? String, let id = UUID(uuidString: str) {
                    DispatchQueue.main.async { m.moveMedia(id, to: f.id) }
                }
            }
            return true
        }
        .contextMenu {
            Button(T("Переименовать…")) {
                if let n = askMontageName(T("Название папки"), initial: f.name) { m.renameFolder(f.id, to: n) }
            }
            Button(T("Удалить папку")) { m.deleteFolder(f.id) }
        }
    }

    /// Синий цвет папки как в Finder; в светлой теме темнее, чтобы значок читался на светлом фоне (контраст ≈3:1), в тёмной — светлее (≈6:1).
    static let folderBlue = NSColor(name: nil) { ap in
        ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.35, green: 0.78, blue: 0.98, alpha: 1)
            : NSColor(srgbRed: 0.10, green: 0.58, blue: 0.93, alpha: 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                MZoneTitle(title: T("Библиотека"), symbol: "square.stack.3d.up").layoutPriority(2)
                Spacer(minLength: 2)
                MSegmentIcons(selection: Binding(get: { grid ? 1 : 0 }, set: { grid = $0 == 1 }),
                              symbols: ["list.bullet", "square.grid.2x2"], helps: [T("Списком"), T("Значками с превью")])
                Button { m.addFiles(chooseMediaFiles(prompt: T("Добавить"), directories: false)) } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                }
                    .buttonStyle(MAccentIconButtonStyle()).help(T("Добавить видео, звук или картинки в библиотеку"))
                Button {
                    if let n = askMontageName(T("Новая папка"), initial: "") { m.addFolder(named: n) }
                } label: {
                    Image(systemName: "folder.fill.badge.plus").font(.system(size: 15, weight: .medium))
                        .foregroundColor(Color(nsColor: Self.folderBlue))
                }
                    .buttonStyle(MIconButtonStyle()).help(T("Новая папка"))
            }
            .padding(.horizontal, 10).padding(.vertical, 10)
            if !m.project.media.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                    TextField(T("Поиск по библиотеке"), text: $m.libraryQuery).textFieldStyle(.plain).font(.system(size: 12)).focused($searchFocus)
                    if !m.libraryQuery.isEmpty {
                        Button { m.libraryQuery = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .mInset(focused: searchFocus)
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
            Divider()
            if m.project.media.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 30, weight: .medium)).foregroundColor(.secondary)
                    Text(T("Перетащите сюда видео, звук или картинки"))
                        .multilineTextAlignment(.center).foregroundColor(.secondary).padding(.horizontal, 16)
                    Button(T("Добавить файлы…")) { m.addFiles(chooseMediaFiles(prompt: T("Добавить"), directories: false)) }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if shown.isEmpty {
                            Text(T("Ничего не найдено")).foregroundColor(.secondary).padding(14)
                        }
                        if !m.libraryQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                            if shown.isEmpty { Text(T("Ничего не найдено")).foregroundColor(.secondary).padding(14) }
                            if grid { gridBlock(shown) } else { ForEach(shown) { x in mediaRow(x) } }
                        } else {
                            ForEach(m.folders) { f in
                                folderRow(f)
                                if m.openFolders.contains(f.id) {
                                    let inside = m.project.media.filter { $0.folder == f.id }
                                    if grid { gridBlock(inside) } else { ForEach(inside) { x in mediaRow(x).padding(.leading, 16) } }
                                }
                            }
                            let root = m.project.media.filter { x in x.folder == nil || !m.folders.contains(where: { $0.id == x.folder }) }
                            if grid { gridBlock(root) } else { ForEach(root) { x in mediaRow(x) } }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: m.scrollTick) { _ in
                    if let id = m.mediaSel { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
                }
                if !(m.engineReason == nil && m.bgTasks.isEmpty) {
                    Divider()
                    PrepProgress(m: m)
                }
            }
        }
        .sheet(isPresented: Binding(get: { m.notesMedia != nil }, set: { if !$0 { m.notesMedia = nil } })) {
            if let id = m.notesMedia { MediaNotesSheet(m: m, id: id) }
        }
        .sheet(isPresented: Binding(get: { m.propsMedia != nil }, set: { if !$0 { m.propsMedia = nil } })) {
            if let id = m.propsMedia { MediaPropsSheet(m: m, id: id) }
        }
    }
}

/// Предсборка просмотра: сколько кусков уже собрано (собранные не пересобираются, пока их не меняли)
struct PrepProgress: View {
    @ObservedObject var m: MontageModel
    var body: some View {
        // новым движком собирать нечего: место занимают только фоновые работы, а без них панели нет вовсе
        if m.engineReason == nil && m.bgTasks.isEmpty { EmptyView() } else { panel }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(m.bgTasks) { t in MBgTaskRow(t: t) }
            if m.engineReason == nil {
                EmptyView()
            } else if m.prepTotal > 0 {
                let done = min(m.prepDone, m.prepTotal)
                ProgressView(value: Double(done), total: Double(max(1, m.prepTotal)))
                    .progressViewStyle(.linear)
                Text(done >= m.prepTotal ? T("Просмотр собран") : Tf("Просмотр собирается: %@ из %@", "\(done)", "\(m.prepTotal)"))
                    .font(.caption).foregroundColor(.secondary)
            } else {
                Text(T("Просмотр соберётся, когда на дорожках появятся клипы")).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(T("Предсборка просмотра: пока вы монтируете, в фоне собираются куски по 10 секунд. Что не менялось, не пересобирается"))
    }

}

/// Заметки к файлу и его закладки: что где находится
struct MediaNotesSheet: View {
    @ObservedObject var m: MontageModel
    let id: UUID

    private func parse(_ s: String) -> Double? {
        let p = s.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if p.contains(where: { $0 == nil }) || p.isEmpty { return nil }
        return p.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    var body: some View {
        let x = m.project.media.first(where: { $0.id == id })
        VStack(alignment: .leading, spacing: 10) {
            Text(x?.name ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
            Text(T("О файле")).font(.caption).foregroundColor(.secondary)
            TextEditor(text: Binding(get: { x?.note ?? "" }, set: { m.setNote(id, $0) }))
                .frame(height: 70)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.2)))
            HStack {
                Text(T("Закладки")).font(.caption).foregroundColor(.secondary)
                Spacer()
                if let x = x, !x.isImage {
                    Button {
                        let here = (m.sourcePath == x.path) ? m.sourceTime : 0
                        m.addMark(id, time: here, text: "")
                    } label: { Label(T("Добавить закладку"), systemImage: "plus") }
                        .help(T("Если файл показан в окне просмотра — на текущем месте, иначе в начале"))
                }
            }
            if (x?.marks ?? []).isEmpty {
                Text(T("Закладок пока нет. Откройте файл в окне просмотра (щелчок в библиотеке), найдите место и нажмите «Закладка».")).font(.caption).foregroundColor(.secondary)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(x?.marks ?? []) { mk in
                        HStack(spacing: 8) {
                            Button { if let x = x { m.goToMark(x, mk.time); m.notesMedia = nil } } label: { Image(systemName: "play.circle") }
                                .buttonStyle(.plain).help(T("Показать это место в окне просмотра"))
                            TextField("0:00", text: Binding(get: { mtTime(mk.time) },
                                                           set: { if let t = parse($0) { m.updateMark(id, mk.id, time: t) } }))
                                .frame(width: 60).textFieldStyle(MFieldStyle())
                            TextField(T("Что здесь"), text: Binding(get: { mk.text }, set: { m.updateMark(id, mk.id, text: $0) }))
                                .textFieldStyle(MFieldStyle())
                            Button { m.deleteMark(id, mk.id) } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                        }
                        .contentShape(Rectangle())
                        // щелчок по закладке (по строке или по её полям) ставит проигрыватель исходника на это место; окно остаётся открытым
                        .simultaneousGesture(TapGesture().onEnded { if let x = x { m.goToMark(x, mk.time) } })
                    }
                }
            }
            .frame(minHeight: 120)
            HStack { Spacer(); Button(T("Готово")) { m.notesMedia = nil }.keyboardShortcut(.defaultAction) }
        }
        .padding(16).frame(width: 460, height: 400)
    }
}

/// Все закладки на линии времени монтажа: перейти, переименовать, перекрасить, сдвинуть по времени, удалить
struct MontageBookmarksSheet: View {
    @ObservedObject var m: MontageModel
    let close: () -> Void

    private func parse(_ s: String) -> Double? {
        let p = s.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if p.contains(where: { $0 == nil }) || p.isEmpty { return nil }
        return p.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    var body: some View {
        let marks = m.project.bookmarks ?? []
        VStack(alignment: .leading, spacing: 10) {
            ToolHeaderCard(symbol: "bookmark.fill", title: T("Закладки монтажа"),
                           subtitle: T("Что где находится на линии времени: щелчок по флажку — перейти к месту"))
            HStack {
                Text(T("Закладок") + ": \(marks.count)").font(.caption).foregroundColor(.secondary)
                Spacer()
                Toggle(T("Подписи на линии времени"), isOn: Binding(get: { m.timelineLabelsOn }, set: { m.setTimelineLabels($0) }))
                    .toggleStyle(.checkbox)
                Button { m.addTimelineMark(at: m.playhead, text: "") } label: { Label(T("Добавить на маркере"), systemImage: "plus") }
                    .help(T("Поставить закладку на месте красного маркера"))
            }
            if marks.isEmpty {
                Text(T("Закладок пока нет. Передвиньте маркер и нажмите «Добавить на маркере» или клавишу M.")).font(.caption).foregroundColor(.secondary)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(marks) { mk in
                        HStack(spacing: 8) {
                            Button { m.playhead = mk.time; close() } label: { Image(systemName: "play.circle") }
                                .buttonStyle(.plain).help(T("Перейти к этому месту"))
                            MFrozenMenu(key: mfKey("L1177")) {
                                ForEach(0..<MMarkPalette.colors.count, id: \.self) { ci in
                                    Button(T(MMarkPalette.names[ci])) { m.updateTimelineMark(mk.id, color: ci) }
                                }
                            } label: {
                                Text(" ")
                            }
                            .menuStyle(.borderlessButton).fixedSize()
                            .padding(.leading, 23)
                            .overlay(Image(systemName: "bookmark.fill").font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
                                        .frame(width: 18, height: 18)
                                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(MMarkPalette.color(mk.color)))
                                        .allowsHitTesting(false), alignment: .leading)
                            .help(T("Цвет"))
                            TextField("0:00", text: Binding(get: { mtTime(mk.time) },
                                                           set: { if let t = parse($0) { m.updateTimelineMark(mk.id, time: t) } }))
                                .frame(width: 64).textFieldStyle(MFieldStyle())
                            TextField(T("Что здесь"), text: Binding(get: { mk.text }, set: { m.updateTimelineMark(mk.id, text: $0) }))
                                .textFieldStyle(MFieldStyle())
                            Button { m.deleteTimelineMark(mk.id) } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(10)
            }
            .frame(minHeight: 140)
            .mZone()
            HStack { Spacer(); Button(T("Готово")) { close() }.keyboardShortcut(.defaultAction) }
        }
        .padding(14).frame(width: 520, height: 440)
    }
}

/// Простое окно с одной строкой ввода; nil — отмена или пустое имя
func askMontageName(_ title: String, initial: String, allowEmpty: Bool = false) -> String? {
    let a = NSAlert()
    a.messageText = title
    a.addButton(withTitle: T("OK"))
    a.addButton(withTitle: T("Отмена"))
    let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
    f.stringValue = initial
    a.accessoryView = f
    a.window.initialFirstResponder = f
    guard a.runModal() == .alertFirstButtonReturn else { return nil }
    let n = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    return n.isEmpty && !allowEmpty ? nil : n
}

/// Окно «свой размер кадра»: ширина и высота в пикселях (чётные, 64…8192)
func askMontageFrameSize(width: Int, height: Int) -> (Int, Int)? {
    let a = NSAlert()
    a.messageText = T("Свой размер кадра")
    a.informativeText = T("Ширина и высота в пикселях. Числа округляются до чётных, допустимо от 64 до 8192.")
    a.addButton(withTitle: T("OK"))
    a.addButton(withTitle: T("Отмена"))
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
    let w = NSTextField(frame: NSRect(x: 0, y: 1, width: 100, height: 24)); w.stringValue = "\(width)"; w.alignment = .center
    let x = NSTextField(labelWithString: "×"); x.frame = NSRect(x: 106, y: 2, width: 20, height: 20); x.alignment = .center
    let h = NSTextField(frame: NSRect(x: 130, y: 1, width: 100, height: 24)); h.stringValue = "\(height)"; h.alignment = .center
    box.addSubview(w); box.addSubview(x); box.addSubview(h)
    a.accessoryView = box
    a.window.initialFirstResponder = w
    guard a.runModal() == .alertFirstButtonReturn,
          let pw = Int(w.stringValue.trimmingCharacters(in: .whitespaces)), let ph = Int(h.stringValue.trimmingCharacters(in: .whitespaces)) else { return nil }
    func fit(_ v: Int) -> Int { min(8192, max(64, v - v % 2)) }
    return (fit(pw), fit(ph))
}

// MARK: - Предпросмотр

struct MSourcePlayer: NSViewRepresentable {
    let path: String
    let model: MontageModel

    final class Coordinator {
        var token: Any?
        var player: AVPlayer?
        var statusObs: NSKeyValueObservation?
        var pending: Double?
        weak var model: MontageModel?

        /// Перематывает исходник на время t; если файл ещё не загрузился — как только будет готов (иначе перемотка терялась)
        func seekWhenReady(_ t: Double) {
            guard let p = player, let item = p.currentItem else { return }
            if item.status == .readyToPlay { doSeek(t); return }
            pending = t
            statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
                guard it.status == .readyToPlay, let t = self?.pending else { return }
                DispatchQueue.main.async { self?.pending = nil; self?.statusObs = nil; self?.doSeek(t) }
            }
        }

        private func doSeek(_ t: Double) {
            player?.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            model?.sourceTime = t
        }

        func stop() {
            if let t = token, let p = player { p.removeTimeObserver(t) }
            token = nil
            statusObs = nil
            player?.pause()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        let p = AVPlayer(url: URL(fileURLWithPath: path))
        v.player = p
        v.controlsStyle = .inline
        context.coordinator.player = p
        context.coordinator.model = model
        let model = self.model
        context.coordinator.token = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { t in
            if t.seconds.isFinite { model.sourceTime = t.seconds }
        }
        return v
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if let t = model.sourceSeek {
            context.coordinator.seekWhenReady(t)
            DispatchQueue.main.async { model.sourceSeek = nil }
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: Coordinator) { coordinator.stop(); nsView.player = nil }
}

/// Просмотр монтажа: куски по 10 секунд ставятся в очередь одного плеера и играют подряд без швов;
/// линия времени (под окном) идёт по всему проекту, а воспроизведение начинается с красного маркера
struct MPlayerView: NSViewRepresentable {
    let url: URL
    let base: Double            // начало первого куска (секунды проекта)
    let len: Double
    let start: Double           // откуда начать: положение маркера
    let playhead: Double        // положение красного маркера: при его перемещении видео перематывается
    let playing: Bool
    let model: MontageModel

    final class Coordinator {
        let player = AVQueuePlayer()
        var token: Any?
        var bases: [ObjectIdentifier: (base: Double, len: Double, url: URL)] = [:]
        var lastItem: AVPlayerItem?
        var loadedEnd: Double = 0
        var fetching = false
        var retryAt = Date.distantPast
        var stopped = false
        var model: MontageModel?
        var playing = true

        private func insertItem(_ it: AVPlayerItem, base: Double, len: Double, url: URL, then: (() -> Void)?) {
            bases[ObjectIdentifier(it)] = (base, len, url)
            // предыдущий кусок уже доигран и убран из очереди — вставка «после него» не сработала бы, ставим в конец
            let after = lastItem.flatMap { l in player.items().contains(l) ? l : nil }
            player.insert(it, after: after)
            lastItem = it
            if player.items().count == 1, playing { player.play() }   // очередь успела опустеть — запускаем снова
            then?()
        }

        func enqueue(_ url: URL, base: Double, len: Double, preload: Bool = false, then: (() -> Void)? = nil) {
            loadedEnd = base + len
            guard preload else { insertItem(AVPlayerItem(url: url), base: base, len: len, url: url, then: then); return }
            // следующий кусок заранее читается (дорожки, длительность), и на стыке плеер не ждёт разбора файла
            let asset = AVURLAsset(url: url)
            asset.loadValuesAsynchronously(forKeys: ["playable", "duration", "tracks"]) { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self, !self.stopped else { return }
                    self.insertItem(AVPlayerItem(asset: asset), base: base, len: len, url: url, then: then)
                }
            }
        }

        /// Несколько уже собранных подряд идущих кусков склеиваются в один элемент: внутри него стыков для плеера нет,
        /// поэтому нет и остановок. Стык остаётся только между такими элементами
        func enqueueRun(_ run: [(url: URL, from: Double, len: Double)], then: @escaping () -> Void) {
            guard let first = run.first, let last = run.last else { then(); return }
            let base = first.from, end = last.from + last.len
            loadedEnd = end
            let assets = run.map { AVURLAsset(url: $0.url) }
            let group = DispatchGroup()
            for a in assets {
                group.enter()
                a.loadValuesAsynchronously(forKeys: ["playable", "duration", "tracks"]) { group.leave() }
            }
            group.notify(queue: .main) { [weak self] in
                guard let self = self, !self.stopped else { return }
                // Дорожки вставляются по отдельности, каждая в пределах своей длины: звук в куске бывает на несколько миллисекунд
                // короче видео, и вставка всего куска целиком тогда не удаётся — на 10 секунд оставалась чёрная дыра без звука
                let comp = AVMutableComposition()
                let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                var cursor = CMTime.zero
                for a in assets {
                    let d = a.duration
                    let whole = CMTimeRange(start: .zero, duration: d)
                    for (src, dst) in [(a.tracks(withMediaType: .video).first, cv), (a.tracks(withMediaType: .audio).first, ca)] {
                        guard let t = src, let dt = dst else { continue }
                        let r = CMTimeRangeGetIntersection(t.timeRange, otherRange: whole)
                        guard r.duration > .zero else { continue }
                        do { try dt.insertTimeRange(r, of: t, at: CMTimeAdd(cursor, r.start)) }
                        catch {}
                    }
                    cursor = CMTimeAdd(cursor, d)
                }
                self.insertItem(AVPlayerItem(asset: comp), base: base, len: end - base, url: first.url, then: then)
            }
        }

        var current: (base: Double, len: Double, url: URL)? {
            guard let it = player.currentItem else { return nil }
            return bases[ObjectIdentifier(it)]
        }

        func position() -> Double? {
            guard let c = current else { return nil }
            let t = player.currentTime().seconds
            return t.isFinite ? c.base + t : nil
        }

        /// Подбирает следующие куски, пока впереди меньше 25 секунд
        func topUp() {
            guard !fetching, !stopped, let m = model else { return }
            let pos = position() ?? loadedEnd
            guard loadedEnd - pos < 25 else { return }
            if Date() < retryAt { return }
            let run = m.cachedRun(after: loadedEnd, maxSpan: 120)
            if run.count >= 2 {
                fetching = true
                enqueueRun(run) { [weak self] in self?.fetching = false; self?.topUp() }
                return
            }
            fetching = true
            m.fetchChunk(after: loadedEnd, failed: { [weak self] in
                self?.fetching = false
                self?.retryAt = Date().addingTimeInterval(3)     // не получилось (идёт другая сборка) — попробуем чуть позже
            }) { [weak self] url, from, len in
                guard let self = self, !self.stopped else { return }
                self.enqueue(url, base: from, len: len, preload: true) { [weak self] in
                    self?.fetching = false
                    self?.topUp()
                }
            }
        }

        /// Перемотка внутри уже поставленных в очередь кусков; false — такого места в очереди нет
        func seek(to time: Double, done: @escaping () -> Void) -> Bool {
            for it in player.items() {
                guard let c = bases[ObjectIdentifier(it)], time >= c.base - 0.01, time < c.base + c.len else { continue }
                while player.currentItem != it, player.items().count > 1 { player.advanceToNextItem() }
                guard player.currentItem == it else { return false }
                player.seek(to: CMTime(seconds: max(0, time - c.base), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                    DispatchQueue.main.async { done() }
                }
                return true
            }
            return false
        }

        // Маркер двигает и пользователь (тянет линию времени), и сам плеер (по ходу воспроизведения). Чтобы они не спорили:
        // пока перемотка не выполнена, плеер маркер не трогает, а новое положение маркера, отличное от последнего
        // записанного плеером, считается желанием пользователя.
        var lastPublished: Double?
        var userSeeking = false
        var userTarget = 0.0

        func userMoved(to t: Double) {
            userSeeking = true
            userTarget = t
            let ok = seek(to: t) { [weak self] in
                guard let self = self, abs(self.userTarget - t) < 0.001 else { return }     // за это время маркер потянули дальше
                self.lastPublished = t
                self.userSeeking = false
            }
            if !ok { model?.restartPreviewSoon() }       // такого места нет в очереди — соберём просмотр заново с маркера
        }

        var timer: Timer?

        /// Раз в полсекунды: подбираем кусок, если в очереди пусто и ждём — говорим об этом (картинка при этом чёрная)
        func tick() {
            topUp()
            guard let m = model else { return }
            let starving = !stopped && playing && player.currentItem == nil && loadedEnd < m.viewTotal - 0.05
            if m.waitingNext != starving { m.waitingNext = starving }
        }

        func stop() {
            timer?.invalidate(); timer = nil
            if model?.waitingNext == true { model?.waitingNext = false }
            stopped = true
            if let t = token { player.removeTimeObserver(t) }
            token = nil
            player.pause()
            player.removeAllItems()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let co = context.coordinator
        co.model = model
        co.playing = playing
        model.userSeek = { [weak co] t in co?.userMoved(to: t) }
        let v = AVPlayerView()
        v.player = co.player
        co.player.volume = Float(model.master)
        v.controlsStyle = .none
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.clear.cgColor
        let off = max(0, start - base)
        // если следующие куски уже собраны, первый элемент сразу включает и их: стыков не будет и в начале воспроизведения
        let run0 = [(url: url, from: base, len: len)] + model.cachedRun(after: base + len, maxSpan: 110)
        if run0.count >= 2 {
            co.fetching = true
            co.enqueueRun(run0) { [weak co] in
                guard let co = co else { return }
                if off > 0.05 { co.player.seek(to: CMTime(seconds: off, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
                co.fetching = false
                if playing { co.player.play() }
                co.topUp()
            }
        } else {
            co.enqueue(url, base: base, len: len)
            if off > 0.05 { co.player.seek(to: CMTime(seconds: off, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        }
        co.token = co.player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak co] _ in
            guard let co = co, !co.userSeeking, let c = co.current, let pos = co.position() else { return }
            co.lastPublished = pos
            model.playhead = pos
            if model.previewBase != c.base { model.previewBase = c.base; model.previewLen = c.len; model.currentURL = c.url }
            co.topUp()
        }
        co.topUp()
        co.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak co] _ in co?.tick() }
        if playing { co.player.play() }
        return v
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        let co = context.coordinator
        if model.fullscreenOpen { co.player.pause(); return }
        co.player.volume = Float(model.master)
        co.playing = playing
        if playing, co.player.rate == 0, co.player.currentItem != nil, co.position().map({ $0 < (co.loadedEnd - 0.05) }) ?? true { co.player.play() }
        if !playing, co.player.rate != 0 { co.player.pause() }
        // маркер передвинули рукой: перематываем, а если такого места ещё нет в очереди — собираем просмотр заново с него
        // сравниваем с актуальным положением маркера, а не со значением, с которым строился экран: если главный поток
        // замешкался, то старое значение отстаёт от плеера больше чем на 0,35 с и ошибочно принималось за перемотку пользователем
        // (плеер перематывался назад — звук и картинка на долю секунды вставали)
        let ph = model.playhead
        if co.userSeeking {
            if abs(ph - co.userTarget) > 0.001 { co.userMoved(to: ph) }
        } else if let lp = co.lastPublished, abs(ph - lp) > 0.35 {
            co.userMoved(to: ph)
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: Coordinator) { coordinator.stop() }
}

/// Щипок на трекпаде и ⌥ + прокрутка над окном просмотра — масштаб просмотра; двумя пальцами (при своём масштабе) — сдвиг; двойное касание — как обычно
struct MPreviewPinch: NSViewRepresentable {
    let m: MontageModel
    func makeNSView(context: Context) -> V { let v = V(); v.m = m; return v }
    func updateNSView(_ v: V, context: Context) { v.m = m }
    final class V: NSView {
        weak var m: MontageModel?
        private var token: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }      // мышь проходит насквозь
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let t = token { NSEvent.removeMonitor(t); token = nil }
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify, .scrollWheel]) { [weak self] e in
                guard let self = self, let w = self.window, e.window === w, let m = self.m, m.sourcePath == nil,
                      self.bounds.contains(self.convert(e.locationInWindow, from: nil)) else { return e }
                switch e.type {
                case .magnify: m.zoomView(by: 1 + e.magnification); return nil
                case .smartMagnify: m.resetView(); return nil
                default:
                    if e.modifierFlags.contains(.option) {
                        let d = e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.005 : 0.04)
                        if abs(d) > 0.0001 { m.zoomView(by: 1 + d) }
                        return nil
                    }
                    if m.viewZoom != 1 { m.panView(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY); return nil }
                    return e
                }
            }
        }
        deinit { if let t = token { NSEvent.removeMonitor(t) } }
    }
}

/// Просмотр наведением (как skimming в Final Cut): мышь над дорожками показывает кадр под ней; тонкая линия — где этот кадр.
/// Щелчки и перетаскивания проходят насквозь (hitTest = nil), события движения мыши приходят через область слежения
struct MSkimOverlay: NSViewRepresentable {
    let m: MontageModel
    func makeNSView(context: Context) -> V { let v = V(); v.m = m; return v }
    func updateNSView(_ v: V, context: Context) { v.m = m }
    final class V: NSView {
        weak var m: MontageModel?
        private var x: CGFloat?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        private var heldObs: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard heldObs == nil else { return }
            // кнопка мыши зажата — тонкая оранжевая линия просмотра наведением исчезает, кадр берётся из-под маркера
            heldObs = NotificationCenter.default.addObserver(forName: .montageMouseHeld, object: nil, queue: .main) { [weak self] _ in
                guard let self = self, self.x != nil else { return }
                self.x = nil; self.needsDisplay = true
            }
        }
        deinit { if let o = heldObs { NotificationCenter.default.removeObserver(o) } }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for a in trackingAreas { removeTrackingArea(a) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
        }
        override func mouseMoved(with e: NSEvent) {
            guard let m = m else { return }
            let p = convert(e.locationInWindow, from: nil)
            m.hoverTime = max(0, Double(p.x) / max(0.0001, m.pps))
            let nx: CGFloat? = m.skim(Double(p.x) / max(0.0001, m.pps)) ? p.x : nil
            if nx != x { x = nx; needsDisplay = true }
        }
        override func mouseExited(with e: NSEvent) { m?.hoverTime = nil; m?.endSkim(); if x != nil { x = nil; needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            guard let x = x else { return }
            NSColor.systemOrange.withAlphaComponent(0.85).setFill()
            NSRect(x: x - 0.5, y: 0, width: 1, height: bounds.height).fill()
        }
    }
}

struct MPreviewSizeKey: PreferenceKey {
    static var defaultValue = CGSize(width: 680, height: 300)
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

struct MontagePreview: View {
    @ObservedObject var m: MontageModel
    @AppStorage("montageFollowMarker") private var followMarker = false
    @State private var area: CGSize = .zero

    /// Поле вокруг кадра: если выбранный клип вылезает за кадр, кадр уменьшается так, чтобы рамка с квадратиками была видна целиком
    private var frameFit: EdgeInsets {
        guard area.width > 20, area.height > 20, m.sourcePath == nil else { return EdgeInsets() }
        let W = CGFloat(m.project.width), H = CGFloat(m.project.height)
        let s0 = min(area.width / W, area.height / H)
        // свой масштаб (щипок) или автоматическое поле, когда выбранный клип больше кадра (пока видео не идёт)
        let k = m.viewZoom != 1 ? m.viewZoom : ((m.playerURL != nil && m.isPlaying) ? 1 : m.autoFrameRatio())
        guard abs(k - 1) > 0.001 else { return EdgeInsets() }
        let s = s0 * k
        // при увеличении поля отрицательные: кадр больше окна и уходит за края
        let ph = (area.width - W * s) / 2, pv = (area.height - H * s) / 2
        return EdgeInsets(top: pv, leading: ph, bottom: pv, trailing: ph)
    }

    /// Клип, рамку которого можно править мышкой в окне просмотра
    private var editorClip: MClip? {
        guard m.sourcePath == nil, let c = m.selected, c.kind == .video || c.kind == .image || (c.kind == .title && c.adj != true) else { return nil }   // правка зависит только от выбранного клипа
        return c
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Color(white: 0.33)          // серое поле: то, что не входит в кадр монтажа
                if let sp = m.sourcePath {
                    ZStack {
                        Color.black
                        if m.sourceIsImage {
                            if let img = NSImage(contentsOfFile: sp) {
                                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                            } else { Text(T("Не удалось открыть файл")).foregroundColor(.gray) }
                        } else {
                            MSourcePlayer(path: sp, model: m).id(sp)
                        }
                    }
                } else {
                    // чёрный прямоугольник — сам кадр проекта (его формат задан в настройках проекта)
                    ZStack {
                        Color.black
                        if m.engineActive {
                            // новый движок: плеер стоит всегда, на паузе показывает кадр под маркером
                            MEngineView(m: m, rev: m.engineRev, playhead: m.playhead,
                                        playing: m.playerURL == MEngine.liveURL && m.isPlaying && !m.fullscreenOpen)
                        } else {
                        if let img = m.previewImage, m.playerURL != nil {
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)     // пока плеер не показал первый кадр — неподвижный кадр вместо чёрного
                        }
                        if let url = m.playerURL {
                            MPlayerView(url: url, base: m.previewBase, len: m.previewLen, start: m.playhead, playhead: m.playhead, playing: m.isPlaying, model: m).id(m.previewSession)
                        } else if let img = m.previewImage {
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                        } else {
                            Text(T("Здесь будет кадр монтажа")).foregroundColor(.gray)
                        }
                        }
                        if m.titlesInLayer { MTitleOverlay(m: m) }       // простые титры — слоем поверх кадра, без пересборки
                    }
                    .aspectRatio(CGFloat(m.project.width) / CGFloat(max(1, m.project.height)), contentMode: .fit)
                    .padding(frameFit)
                    .offset(m.viewPan)
                }
                if let c = editorClip, !(m.playerURL != nil && m.isPlaying) { MFrameEditor(m: m, id: c.id).padding(frameFit).offset(m.viewPan) }
                if let c = m.selected, c.adj == true, c.hide != nil, m.sourcePath == nil, !(m.playerURL != nil && m.isPlaying) { MHideEditor(m: m, id: c.id).padding(frameFit).offset(m.viewPan) }
                if let c = editorClip, (c.keys?.count ?? 0) >= 2, !(m.playerURL != nil && m.isPlaying) { MPathEditor(m: m, id: c.id).padding(frameFit).offset(m.viewPan) }   // пока видео идёт, рамка не нужна
                // «до и после»: линию и подписи рисует сам движок в кадре (MEngineCompositor.splitMarks); поверх — только ручка, за которую шторка тянется
                if m.splitCompare != nil, m.engineActive, m.sourcePath == nil {
                    MSplitDrag(m: m)
                        .aspectRatio(CGFloat(m.project.width) / CGFloat(max(1, m.project.height)), contentMode: .fit)
                        .padding(frameFit)
                        .offset(m.viewPan)
                }
                if m.waitingNext && m.rendering == nil {
                    Text(T("Собираю следующий кусок…")).font(.caption).foregroundColor(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(Color.black.opacity(0.7)).cornerRadius(8)
                }
                if m.matchPicking {
                    // подсказка внизу кадра: пока выбираем образец цвета; после щелчка пропадает
                    VStack {
                        Spacer()
                        Text(T("Щёлкните по клипу-образцу (Esc — отмена)")).font(.callout.weight(.medium)).foregroundColor(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(Color.black.opacity(0.75)))
                            .padding(.bottom, 10)
                    }.allowsHitTesting(false)
                }
                if let r = m.rendering {
                    VStack(spacing: 6) {
                        ProgressView(value: r).frame(width: 200)
                        Text(T("Собираю просмотр…")).font(.caption).foregroundColor(.white)
                        Button(T("Остановить")) { m.cancelWork() }
                    }
                    .padding(14).background(Color.black.opacity(0.7)).cornerRadius(10)
                }
            }
            .overlay(alignment: .topLeading) {
                // J / L и скорость просмотра: куда и как быстро идёт проигрывание
                if m.isPlaying, m.playerURL == MEngine.liveURL, abs(m.effectiveRate - 1) > 0.01 {
                    Text((m.effectiveRate < 0 ? "◀ " : "▶ ") + mSpeedText(abs(m.effectiveRate)))
                        .font(.caption.weight(.semibold)).monospacedDigit().foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.black.opacity(0.6)))
                        .padding(8).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if m.viewZoom != 1, m.sourcePath == nil {
                    Button { m.resetView() } label: {
                        Label("\(Int((m.viewZoom * 100).rounded())) %", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.medium)).foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.black.opacity(0.6)))
                    }
                    .buttonStyle(.plain).padding(8)
                    .help(T("Вернуть обычный масштаб просмотра (или двойное касание трекпада)"))
                }
            }
            .animation(.easeOut(duration: 0.18), value: m.viewZoom == 1 ? frameFit : EdgeInsets())
            .background(MPreviewPinch(m: m))           // щипок и ⌥ + прокрутка — масштаб просмотра; прокрутка при увеличении — сдвиг

            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .cornerRadius(6)
            .background(GeometryReader { g in Color.clear.preference(key: MPreviewSizeKey.self, value: g.size) })
            .onPreferenceChange(MPreviewSizeKey.self) { area = $0; m.previewArea = $0 }
            HStack(spacing: 8) {
                Button { m.togglePlay() } label: { Image(systemName: m.playerURL != nil && m.isPlaying ? "pause.fill" : "play.fill").frame(width: 14) }
                    .buttonStyle(.borderedProminent)
                    .disabled(m.total < 0.1 || m.rendering != nil || ToolsManager.shared.tools == nil || m.sourcePath != nil)
                    .help(T("Воспроизвести с красного маркера до конца проекта / пауза"))
                Button {
                    if m.sourcePath != nil { m.sourceSeek = 0 } else { m.playhead = 0 }
                } label: { Image(systemName: "backward.end.fill") }
                    .buttonStyle(.borderless)
                    .disabled(m.sourcePath != nil ? m.sourceIsImage : m.playhead < 0.01)
                    .help(m.sourcePath != nil ? T("В начало файла") : T("В начало проекта (⌘←)"))
                MLive(m: m, fps: 15) { t in
                    Slider(value: Binding(get: { min(t, max(0.1, m.total)) }, set: { m.playhead = $0 }), in: 0...max(0.1, m.total))
                }
                    .disabled(m.sourcePath != nil)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { m.playFromMarker() })
                    .help(T("Линия времени всего проекта. Двойной щелчок — играть с этого места"))
                Button {
                    if let sp = m.sourcePath { m.sourceSeek = max(0, (m.media(path: sp)?.duration ?? 0) - 0.05) } else { m.playhead = m.total }
                } label: { Image(systemName: "forward.end.fill") }
                    .buttonStyle(.borderless)
                    .disabled(m.sourcePath != nil ? (m.sourceIsImage || (m.media(path: m.sourcePath!)?.duration ?? 0) < 0.1)
                                                  : (m.total < 0.1 || m.playhead >= m.total - 0.01))
                    .help(m.sourcePath != nil ? T("В конец файла") : T("В конец проекта (⌘→)"))
            }
            HStack(spacing: 8) {
                Button { m.playhead = max(0, m.playhead - 1) } label: { Image(systemName: "gobackward.5") }
                    .help(T("На секунду назад (⇧←)"))
                // время в одну строку при любой ширине окна
                MLive(m: m, fps: 10) { t in
                    Text(mtTime(t) + " / " + mtTime(m.total)).mNum(12)
                }
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                Button { m.playhead = m.playhead + 1 } label: { Image(systemName: "goforward.5") }
                    .help(T("На секунду вперёд (⇧→)"))
                Spacer(minLength: 4)
                if m.sourcePath != nil {
                    Text(T("Исходный файл") + ": " + URL(fileURLWithPath: m.sourcePath!).lastPathComponent)
                        .font(.caption).foregroundColor(.orange).lineLimit(1).truncationMode(.middle)
                    if let x = m.media(path: m.sourcePath!), !m.sourceIsImage {
                        Button {
                            let t = m.sourceTime
                            if let txt = askMontageName(T("Закладка на") + " " + mtTime(t), initial: "") { m.addMark(x.id, time: t, text: txt) }
                        } label: { Label(T("Закладка"), systemImage: "bookmark") }
                            .help(T("Поставить закладку на этом месте файла и записать, что здесь"))
                    }
                    if let x = m.media(path: m.sourcePath!) {
                        Button { m.notesMedia = x.id } label: { Image(systemName: "note.text") }
                            .help(T("Заметки и закладки файла"))
                    }
                    Button(T("Вернуться к монтажу")) { m.closeSource() }
                } else if m.sourcePath == nil {
                    MMasterControl(m: m)
                }
            }
            HStack(spacing: 12) {
                if let ec = editorClip {
                    MToolGroup {
                    MFrozenMenu(key: mfKey("L1783")) {
                        Button(T("Вписать в кадр")) { m.fitClip(ec.id, fill: false) }
                        Button(T("На весь кадр")) { m.fitClip(ec.id, fill: true) }
                        Divider()
                        Button(T("Повернуть вправо")) { m.rotateClip(ec.id, by: 1) }
                        Button(T("Повернуть влево")) { m.rotateClip(ec.id, by: -1) }
                        Button(T("Отразить слева направо")) { m.flipClip(ec.id, horizontal: true) }
                        Button(T("Отразить сверху вниз")) { m.flipClip(ec.id, horizontal: false) }
                        Divider()
                        Button(T("Вернуть размер и место по умолчанию")) { m.resetGeometry(ec.id) }
                    } label: { Image(systemName: "aspectratio") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help(T("Кадр") + ": " + T("Вписать — по большей стороне, видно весь клип. На весь кадр — по меньшей стороне, лишнее уходит за края."))
                    // значками, а не словами: строка короче, окно сжимается сильнее
                    Picker("", selection: $m.cropMode) {
                        Image(systemName: "rectangle.arrowtriangle.2.outward").help(T("Размер")).tag(false)
                        Image(systemName: "crop").help(T("Обрезка")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help(T("Что делают квадратики по краям рамки") + ": " + T("Размер") + " / " + T("Обрезка"))
                    // пропорции — цепочка, как в графических редакторах
                    Toggle(isOn: $m.keepAspect) { Image(systemName: "link") }
                        .toggleStyle(.button).fixedSize()
                        .help(T("Пропорции") + ": " + T("Сохранять пропорции при изменении размера"))
                        .disabled(m.cropMode)
                    // направляющие — значком, чтобы строка не расползалась
                    Toggle(isOn: $m.frameSnap) { Image(systemName: "squareshape.split.3x3") }
                        .toggleStyle(.button).fixedSize()
                        .help(T("Направляющие") + ": " + T("При перетаскивании в кадре клип прилипает к краям и центру кадра и других клипов; ⌘ — без прилипания"))
                    }
                }
                MontageRecordControl(m: m)
                // «Следить» — значком-переключателем, без подписи: строка под просмотром короче
                Toggle(isOn: $followMarker) { Image(systemName: "scope") }
                    .toggleStyle(.button).fixedSize()
                    .help(T("Следить") + ": " + T("Следить за маркером: во время проигрывания маркер держится посередине стола, а стол прокручивается; в начале и в конце проекта маркер движется сам"))
                Spacer(minLength: 4)
                // значки просмотра — в два ряда по три, маленькие: так просмотр можно сжимать сильнее
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 6) {
                        if m.sourcePath == nil {
                            // значком: подпись «Исходник» не помещалась и ломалась на «И…»; без выделенного клипа кнопка неактивна, а не пропадает
                            let src = m.selected.flatMap { $0.path.isEmpty ? nil : $0 }
                            Button { if let c = src { m.showSource(of: c) } } label: { Image(systemName: "doc.viewfinder") }
                                .disabled(src == nil)
                                .help(T("Исходник") + ": " + (src == nil ? T("Выделите клип, чтобы показать его исходный файл") : T("Показать исходный файл выделенного клипа")))
                        }
                        if m.sourcePath == nil {
                        MFrozenMenu(key: mfKey("Lspeed\(m.playSpeed)")) {          // скорость в ключе: во время просмотра меню «заморожено», а подпись должна меняться сразу
                            ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { s in
                                Button((abs(m.playSpeed - s) < 0.01 ? "✓ " : "") + mSpeedText(s)) { m.playSpeed = s }
                            }
                        } label: { Text(mSpeedText(m.playSpeed)).mNum(12) }
                            .menuIndicator(.hidden).fixedSize()
                            .disabled(!m.engineActive)
                            .help(T("Скорость просмотра: звук без смены высоты. J / L — назад и вперёд, повторное нажатие — вдвое быстрее, K — стоп"))
                        // без отрезка (нет обеих меток или он короче 0,2 с) повторять нечего — кнопка неактивна
                        let hasZone = { if let a = m.project.markIn, let b = m.project.markOut { return b - a > 0.2 }; return false }()
                        Button { m.loopMarks.toggle() } label: {
                            Image(systemName: "repeat").font(.system(size: 13, weight: .regular)).foregroundColor(m.loopMarks && hasZone ? .accentColor : .secondary)
                        }
                            .disabled(!m.engineActive || !hasZone)
                            .help(hasZone ? T("Повтор отрезка между метками «вход» (I) и «выход» (O): просмотр идёт по кругу, пока не остановите")
                                          : T("Повтор отрезка: сначала поставьте метки «вход» (I) и «выход» (O)"))
                        }
                    }
                    HStack(spacing: 6) {
                        if m.sourcePath == nil {
                        Button { m.splitCompare = m.splitCompare == nil ? 0.5 : nil } label: {
                            Image(systemName: "square.split.2x1").foregroundColor(m.splitCompare != nil ? .accentColor : .secondary)
                        }
                            .disabled(!m.engineActive)
                            .help(T("До и после: кадр делится пополам — слева без цветокоррекции и эффектов, справа как есть"))
                        }
                        MFrozenMenu(key: mfKey("L1769\(ToolsManager.shared.tools != nil)")) {
                            Button(T("Сохранить кадр в PNG…")) { m.snapshotFrame(toTimeline: false) }
                            Button(T("Положить кадр на дорожку как картинку")) { m.snapshotFrame(toTimeline: true) }
                        } label: { Image(systemName: "camera") }
                            .menuIndicator(.hidden)
                            .disabled(m.sourcePath != nil ? m.sourceIsImage || m.busyText != nil || ToolsManager.shared.tools == nil
                                                          : (m.total < 0.1 || m.rendering != nil || m.busyText != nil || ToolsManager.shared.tools == nil))
                            .help(T("Снимок кадра под маркером: сохранить в PNG или положить на дорожку картинкой"))
                        Button { fullscreen() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                            .disabled(m.sourcePath != nil ? m.sourceIsImage : (m.total < 0.1 || m.rendering != nil || ToolsManager.shared.tools == nil))
                            .help(T("Воспроизвести на весь экран (выход — Esc)"))
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(10)
    }

    private func fullscreen() {
        if let sp = m.sourcePath {
            if !m.sourceIsImage { MontageFullscreen.show(url: URL(fileURLWithPath: sp), start: 0, base: nil, model: m) }
        } else if m.engineReason == nil && MEngine.enabled {
            m.renderPreview(fullscreen: true)          // новым движком: весь монтаж, без сборки кусков
        } else if let u = m.currentURL ?? m.playerURL, u != MEngine.liveURL {
            MontageFullscreen.show(url: u, start: max(0, m.playhead - m.previewBase), base: m.previewBase, len: m.previewLen, model: m)
        } else {
            m.renderPreview(fullscreen: true)
        }
    }
}

/// Рамка выделенного клипа поверх кадра: тянется мышкой — место, за края и углы — размер или обрезка (по режиму)
struct MFrameEditor: View {
    @ObservedObject var m: MontageModel
    let id: UUID
    @State private var live: CGRect?
    @State private var pendingCrop: MCrop?
    @State private var moveDelta: CGSize?     // пока рамку тянут: на сколько сдвинуты все выбранные вместе с ней
    @State private var resize: (from: CGRect, to: CGRect)?    // множественный выбор: самую большую рамку растягивают, остальные — пропорционально
    @State private var guides: (x: CGFloat?, y: CGFloat?) = (nil, nil)     // направляющие прилипания (пиксели кадра)
    @State private var snapTargets: (xs: [CGFloat], ys: [CGFloat])?
    @State private var rot0: (start: Double, a0: Double)?                 // поворот ручкой: угол мыши и клипа в начале

    private enum Edge { case l, r, t, b }
    private let space = "mfe"

    /// Остальные выбранные клипы (только выбранные, без связанных), что видны в кадре: их рамки тоже на экране и двигаются вместе с главной
    /// Если среди выбранных есть хоть один, кого в кадре не подвинуть или не растянуть (звук, корректирующий слой, скрытие области,
    /// наклонная бегущая строка, клип на дорожке с замком), совместной правки нет: видна только рамка главного клипа, как при одном выбранном
    private var mates: [MClip] {
        let sel = m.selectedClips
        guard sel.count > 1, sel.allSatisfy({ ($0.kind == .video || $0.kind == .image || ($0.kind == .title && $0.adj != true && $0.crawl != true)) && !m.isLocked($0) }) else { return [] }
        return sel.filter { $0.id != id }       // в том числе не под указателем: их рамки (на ближайшем времени) тоже видны и двигаются
    }

    var body: some View {
        GeometryReader { g in
            let W = CGFloat(m.project.width), H = CGFloat(m.project.height)
            let s = min(g.size.width / W, g.size.height / H)
            let ox = (g.size.width - W * s) / 2, oy = (g.size.height - H * s) / 2
            if let c = m.project.clips.first(where: { $0.id == id }), let base = m.frameRect(c) ?? m.titleRect(c) {
                let others = mates.compactMap { mc -> (MClip, CGRect)? in (m.frameRect(mc) ?? m.titleRect(mc)).map { (mc, $0) } }
                Group {
                if others.isEmpty {
                let r = live ?? base
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Color.white.opacity(0.001))
                        .frame(width: r.width * s, height: r.height * s)
                        .overlay(Rectangle().stroke(Color.yellow, lineWidth: 2))
                        .offset(x: ox + r.minX * s, y: oy + r.minY * s)
                        .gesture(moveGesture(base: base, W: W, H: H, s: s))
                    ForEach(0..<8, id: \.self) { i in
                        let hx = [0, 0.5, 1, 1, 1, 0.5, 0, 0][i], hy = [0, 0, 0, 0.5, 1, 1, 1, 0.5][i]
                        Rectangle().fill((m.cropMode && c.kind != .title) ? Color.orange : Color.white)
                            .overlay(Rectangle().stroke(Color.black, lineWidth: 1))
                            .frame(width: 11, height: 11)
                            .offset(x: ox + (r.minX + r.width * CGFloat(hx)) * s - 5.5, y: oy + (r.minY + r.height * CGFloat(hy)) * s - 5.5)
                            .gesture(sizeGesture(edges: edges(hx, hy), base: base, W: W, H: H, s: s, keep: c.kind == .title), including: (m.cropMode && c.kind != .title) ? .none : .all)
                            .gesture(cropGesture(edges: edges(hx, hy), c: c, base: base, W: W, H: H, s: s), including: (m.cropMode && c.kind != .title) ? .all : .none)
                    }
                    if !(m.cropMode && c.kind != .title), c.crawl != true {
                        // ручка поворота над рамкой
                        let hcx = ox + r.midX * s, top = oy + r.minY * s, hcy = top - 26
                        Path { p in p.move(to: CGPoint(x: hcx, y: top)); p.addLine(to: CGPoint(x: hcx, y: hcy + 6)) }
                            .stroke(Color.yellow, lineWidth: 1).allowsHitTesting(false)
                        Circle().fill(Color.white).overlay(Circle().stroke(Color.black, lineWidth: 1))
                            .frame(width: 12, height: 12)
                            .offset(x: hcx - 6, y: hcy - 6)
                            .gesture(rotateGesture(c: c, center: CGPoint(x: ox + r.midX * s, y: oy + r.midY * s)))
                            .help(T("Поворот: тяните кружок; с ⇧ — шагами по 15°"))
                    }
                }
                } else {
                    // несколько выбранных: рамки всех; квадратики — у самой большой, её размер меняет всех пропорционально
                    let all = [(c, base)] + others
                    let owner = all.max(by: { $0.1.width * $0.1.height < $1.1.width * $1.1.height })!
                    let d = moveDelta ?? .zero
                    ZStack(alignment: .topLeading) {
                        ForEach(all, id: \.0.id) { item in
                            let rr = xf(item.1).offsetBy(dx: d.width, dy: d.height)
                            Rectangle().fill(Color.white.opacity(0.001))
                                .frame(width: rr.width * s, height: rr.height * s)
                                .overlay(Rectangle().stroke(Color.yellow, style: item.0.id == owner.0.id ? StrokeStyle(lineWidth: 2) : StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                                .offset(x: ox + rr.minX * s, y: oy + rr.minY * s)
                                .gesture(moveGesture(base: base, W: W, H: H, s: s))
                        }
                        let orr = xf(owner.1).offsetBy(dx: d.width, dy: d.height)
                        if all.allSatisfy({ canResize($0.0) }) {
                        ForEach(0..<8, id: \.self) { i in
                            let hx = [0, 0.5, 1, 1, 1, 0.5, 0, 0][i], hy = [0, 0, 0, 0.5, 1, 1, 1, 0.5][i]
                            Rectangle().fill(Color.white)
                                .overlay(Rectangle().stroke(Color.black, lineWidth: 1))
                                .frame(width: 11, height: 11)
                                .offset(x: ox + (orr.minX + orr.width * CGFloat(hx)) * s - 5.5, y: oy + (orr.minY + orr.height * CGFloat(hy)) * s - 5.5)
                                .gesture(groupSizeGesture(edges: edges(hx, hy), base: owner.1, all: all.map { ($0.0.id, $0.1) }, W: W, H: H, s: s,
                                                          keep: owner.0.kind == .title))
                        }
                        }
                    }
                }
                }
                .overlay(alignment: .topLeading) {
                    // направляющие: клип прилип к краю или центру кадра или другого клипа
                    ZStack(alignment: .topLeading) {
                        if let gx = guides.x {
                            Rectangle().fill(Color.pink).frame(width: 1, height: H * s + 40).offset(x: ox + gx * s - 0.5, y: oy - 20)
                        }
                        if let gy = guides.y {
                            Rectangle().fill(Color.pink).frame(width: W * s + 40, height: 1).offset(x: ox - 20, y: oy + gy * s - 0.5)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .coordinateSpace(name: space)
            }
        }
        .onChange(of: m.escTick) { _ in
            // Esc во время перетаскивания: всё как было до него
            if let r = rot0 { m.setAngle(id, r.a0) }
            live = nil; moveDelta = nil; resize = nil; pendingCrop = nil; guides = (nil, nil); snapTargets = nil; rot0 = nil
        }
        .help(T("Тяните рамку, чтобы переместить клип или титр, а квадратики по краям — чтобы изменить размер (у видео и картинок ещё и обрезать кадр, режим выбирается внизу). Если выбрано несколько клипов (или частей художественного титра), рамки всех выбранных видны и двигаются вместе"))
    }

    /// Можно ли менять размер рамки клипа в кадре (видео, картинки, титры и значки — да; слои-эффекты сюда не попадают)
    /// Куда прилипает перетаскиваемый клип: края и центр кадра и других видимых сейчас клипов (не выбранных)
    private func frameSnapTargets(W: CGFloat, H: CGFloat) -> (xs: [CGFloat], ys: [CGFloat]) {
        var xs: [CGFloat] = [0, W / 2, W], ys: [CGFloat] = [0, H / 2, H]
        let sel = Set(m.selectedIDs)
        let t = m.playhead
        for o in m.project.clips where !sel.contains(o.id) && o.start <= t && o.end > t
            && (o.kind == .video || o.kind == .image || (o.kind == .title && o.adj != true)) && m.trackPictureShown(o.track) {
            if let r = m.frameRect(o) ?? m.titleRect(o) { xs += [r.minX, r.midX, r.maxX]; ys += [r.minY, r.midY, r.maxY] }
        }
        return (xs, ys)
    }

    /// Ручка поворота: угол клипа меняется на столько, на сколько повернулась мышь вокруг центра рамки; ⇧ — шагами по 15°
    private func rotateGesture(c: MClip, center: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
            .onChanged { v in
                if m.frameDragCancelled { return }
                m.frameDragging = true
                func deg(_ p: CGPoint) -> Double { atan2(Double(p.y - center.y), Double(p.x - center.x)) * 180 / .pi }
                if rot0 == nil { m.checkpoint(); rot0 = (deg(v.startLocation), m.angleAt(c)) }
                guard let r0 = rot0 else { return }
                var a = r0.a0 + deg(v.location) - r0.start
                while a > 180 { a -= 360 }
                while a < -180 { a += 360 }
                if NSEvent.modifierFlags.contains(.shift) { a = (a / 15).rounded() * 15 } else { a = (a * 10).rounded() / 10; if abs(a) < 1 { a = 0 } }
                m.setAngle(c.id, a)
            }
            .onEnded { _ in
                m.frameDragging = false
                m.frameDragCancelled = false
                rot0 = nil
            }
    }

    private func canResize(_ c: MClip) -> Bool { c.kind == .video || c.kind == .image || (c.kind == .title && c.adj != true) }

    /// Пока самую большую рамку растягивают: где окажется рамка r (пропорционально, относительно растягиваемой)
    private func xf(_ r: CGRect) -> CGRect {
        guard let z = resize else { return r }
        let sx = z.to.width / max(1, z.from.width), sy = z.to.height / max(1, z.from.height)
        return CGRect(x: z.to.minX + (r.minX - z.from.minX) * sx, y: z.to.minY + (r.minY - z.from.minY) * sy,
                      width: r.width * sx, height: r.height * sy)
    }

    /// Новая рамка при перетаскивании квадратиков edges на (dx, dy); keep — с сохранением пропорций
    private func resized(_ edges: Set<Edge>, base: CGRect, dx: CGFloat, dy: CGFloat, keep: Bool) -> CGRect {
        var l = base.minX, r = base.maxX, t = base.minY, b = base.maxY
        if edges.contains(.l) { l = min(l + dx, r - 20) }
        if edges.contains(.r) { r = max(r + dx, l + 20) }
        if edges.contains(.t) { t = min(t + dy, b - 20) }
        if edges.contains(.b) { b = max(b + dy, t + 20) }
        var rect = CGRect(x: l, y: t, width: r - l, height: b - t)
        if m.keepAspect || keep {
            let a = base.width / max(1, base.height)
            if edges.count == 2 {
                let f = max(rect.width / base.width, rect.height / base.height)
                let w = base.width * f, h = base.height * f
                rect = CGRect(x: edges.contains(.l) ? base.maxX - w : base.minX, y: edges.contains(.t) ? base.maxY - h : base.minY, width: w, height: h)
            } else if edges.contains(.l) || edges.contains(.r) {
                let w = rect.width, h = w / a
                rect = CGRect(x: edges.contains(.l) ? base.maxX - w : base.minX, y: base.midY - h / 2, width: w, height: h)
            } else {
                let h = rect.height, w = h * a
                rect = CGRect(x: base.midX - w / 2, y: edges.contains(.t) ? base.maxY - h : base.minY, width: w, height: h)
            }
        }
        return rect
    }

    /// Множественный выбор: тянут квадратик самой большой рамки — все выбранные меняют размер и место пропорционально
    private func groupSizeGesture(edges: Set<Edge>, base: CGRect, all: [(UUID, CGRect)], W: CGFloat, H: CGFloat, s: CGFloat, keep: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
            .onChanged { v in
                if m.frameDragCancelled { return }
                m.frameDragging = true
                resize = (base, resized(edges, base: base, dx: v.translation.width / s, dy: v.translation.height / s, keep: keep))
            }
            .onEnded { _ in
                m.frameDragging = false
                if m.frameDragCancelled { m.frameDragCancelled = false; resize = nil; return }
                if let z = resize {
                    let sx = z.to.width / max(1, z.from.width), sy = z.to.height / max(1, z.from.height)
                    let map: (CGRect) -> CGRect = { r in
                        CGRect(x: z.to.minX + (r.minX - z.from.minX) * sx, y: z.to.minY + (r.minY - z.from.minY) * sy, width: r.width * sx, height: r.height * sy)
                    }
                    for (cid, _) in all { m.transformInFrame(cid, map) }
                }
                resize = nil
            }
    }

    private func edges(_ hx: Double, _ hy: Double) -> Set<Edge> {
        var e = Set<Edge>()
        if hx == 0 { e.insert(.l) } else if hx == 1 { e.insert(.r) }
        if hy == 0 { e.insert(.t) } else if hy == 1 { e.insert(.b) }
        return e
    }

    private func commit(_ rect: CGRect, W: CGFloat, H: CGFloat, crop: MCrop? = nil, setCrop: Bool = false, clip cid: UUID? = nil) {
        let target = cid ?? id
        if m.clip(target)?.kind == .title {
            m.edit(target) { c in m.applyTitleRect(&c, rect: rect) }
            return
        }
        let b = MBox(x: Double(rect.minX / W), y: Double(rect.minY / H), w: Double(rect.width / W), h: Double(rect.height / H))
        m.edit(target) { c in m.applyBox(&c, b, crop: crop, setCrop: setCrop) }
    }

    private func moveGesture(base: CGRect, W: CGFloat, H: CGFloat, s: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
            .onChanged { v in
                if m.frameDragCancelled { return }
                m.frameDragging = true
                var tx = v.translation.width / s, ty = v.translation.height / s
                let f = NSEvent.modifierFlags
                // ⇧ или ⌃ — только по одной оси (по той, куда тянут больше)
                if f.contains(.shift) || f.contains(.control) { if abs(tx) >= abs(ty) { ty = 0 } else { tx = 0 } }
                var x = min(max(40 - base.width, base.minX + tx), W - 40)
                var y = min(max(40 - base.height, base.minY + ty), H - 40)
                var g: (x: CGFloat?, y: CGFloat?) = (nil, nil)
                // прилипание (включены «Направляющие», ⌘ — без них): края и центр клипа к краям и центру кадра и других клипов в кадре
                if m.frameSnap && !f.contains(.command) {
                    if snapTargets == nil { snapTargets = frameSnapTargets(W: W, H: H) }
                    let tol = 7 / s
                    func best(_ pos: CGFloat, _ size: CGFloat, _ ts: [CGFloat]) -> (CGFloat, CGFloat)? {
                        var r: (CGFloat, CGFloat)?
                        for p in [pos, pos + size / 2, pos + size] { for t in ts where abs(t - p) < tol && abs(t - p) < abs(r.map { $0.0 } ?? .infinity) { r = (t - p, t) } }
                        return r
                    }
                    if let ts = snapTargets {
                        if !(f.contains(.shift) || f.contains(.control)) || tx != 0, let b = best(x, base.width, ts.xs) { x += b.0; g.x = b.1 }
                        if !(f.contains(.shift) || f.contains(.control)) || ty != 0, let b = best(y, base.height, ts.ys) { y += b.0; g.y = b.1 }
                    }
                }
                guides = g
                live = CGRect(x: x, y: y, width: base.width, height: base.height)
                moveDelta = CGSize(width: x - base.minX, height: y - base.minY)
            }
            .onEnded { _ in
                guides = (nil, nil); snapTargets = nil
                m.frameDragging = false
                if m.frameDragCancelled { m.frameDragCancelled = false; live = nil; moveDelta = nil; return }
                let d = moveDelta ?? .zero
                let group = mates.map { $0.id }
                if group.isEmpty {
                    if let l = live {
                        // готовая анимация (путь, наезд, камера) — сдвигается весь путь; ручные ключи — правится ключ на маркере; ⌥ — наоборот
                        if let cc = m.clip(id), cc.keys?.isEmpty == false, cc.frameMovesWhole != NSEvent.modifierFlags.contains(.option) {
                            m.transformInFrame(id) { $0.offsetBy(dx: l.minX - base.minX, dy: l.minY - base.minY) }
                        } else { commit(l, W: W, H: H) }
                    }
                } else if d != .zero {
                    // несколько выбранных: все сдвигаются на одно расстояние, у клипов с ключами — весь путь
                    for cid in [id] + group { m.transformInFrame(cid) { $0.offsetBy(dx: d.width, dy: d.height) } }
                }
                live = nil
                moveDelta = nil
            }
    }

    private func sizeGesture(edges: Set<Edge>, base: CGRect, W: CGFloat, H: CGFloat, s: CGFloat, keep: Bool = false) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
            .onChanged { v in
                if m.frameDragCancelled { return }
                m.frameDragging = true
                let dx = v.translation.width / s, dy = v.translation.height / s
                var l = base.minX, r = base.maxX, t = base.minY, b = base.maxY
                if edges.contains(.l) { l = min(l + dx, r - 20) }
                if edges.contains(.r) { r = max(r + dx, l + 20) }
                if edges.contains(.t) { t = min(t + dy, b - 20) }
                if edges.contains(.b) { b = max(b + dy, t + 20) }
                var rect = CGRect(x: l, y: t, width: r - l, height: b - t)
                if m.keepAspect || keep {
                    let a = base.width / max(1, base.height)
                    if edges.count == 2 {
                        let f = max(rect.width / base.width, rect.height / base.height)
                        let w = base.width * f, h = base.height * f
                        let x = edges.contains(.l) ? base.maxX - w : base.minX
                        let y = edges.contains(.t) ? base.maxY - h : base.minY
                        rect = CGRect(x: x, y: y, width: w, height: h)
                    } else if edges.contains(.l) || edges.contains(.r) {
                        let w = rect.width, h = w / a
                        let x = edges.contains(.l) ? base.maxX - w : base.minX
                        rect = CGRect(x: x, y: base.midY - h / 2, width: w, height: h)
                    } else {
                        let h = rect.height, w = h * a
                        let y = edges.contains(.t) ? base.maxY - h : base.minY
                        rect = CGRect(x: base.midX - w / 2, y: y, width: w, height: h)
                    }
                }
                live = rect
            }
            .onEnded { _ in
                m.frameDragging = false
                if m.frameDragCancelled { m.frameDragCancelled = false; live = nil; return }
                if let l = live {
                    if let cc = m.clip(id), cc.keys?.isEmpty == false, cc.frameMovesWhole != NSEvent.modifierFlags.contains(.option) {
                        // готовая анимация: размер меняется у всего пути, каждый ключ пропорционально
                        let sx = l.width / max(1, base.width), sy = l.height / max(1, base.height)
                        m.transformInFrame(id) { r in
                            CGRect(x: l.minX + (r.minX - base.minX) * sx, y: l.minY + (r.minY - base.minY) * sy, width: r.width * sx, height: r.height * sy)
                        }
                    } else { commit(l, W: W, H: H) }
                }
                live = nil
            }
    }

    private func cropGesture(edges: Set<Edge>, c: MClip, base: CGRect, W: CGFloat, H: CGFloat, s: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
            .onChanged { v in
                if m.frameDragCancelled { return }
                m.frameDragging = true
                let k = m.cropAt(c) ?? MCrop()
                let wf = CGFloat(1 - k.l - k.r), hf = CGFloat(1 - k.t - k.b)
                let dx = v.translation.width / s, dy = v.translation.height / s
                var nl = k.l, nr = k.r, nt = k.t, nb = k.b
                if edges.contains(.l) { nl = min(max(0, k.l + Double(dx / base.width * wf)), 0.9 - k.r) }
                if edges.contains(.r) { nr = min(max(0, k.r - Double(dx / base.width * wf)), 0.9 - nl) }
                if edges.contains(.t) { nt = min(max(0, k.t + Double(dy / base.height * hf)), 0.9 - k.b) }
                if edges.contains(.b) { nb = min(max(0, k.b - Double(dy / base.height * hf)), 0.9 - nt) }
                pendingCrop = MCrop(l: nl, r: nr, t: nt, b: nb)
                live = CGRect(x: base.minX + CGFloat(nl - k.l) / wf * base.width,
                              y: base.minY + CGFloat(nt - k.t) / hf * base.height,
                              width: base.width * CGFloat(1 - nl - nr) / wf,
                              height: base.height * CGFloat(1 - nt - nb) / hf)
            }
            .onEnded { _ in
                m.frameDragging = false
                if m.frameDragCancelled { m.frameDragCancelled = false; pendingCrop = nil; live = nil; return }
                // видимая часть остаётся того же размера, поэтому рамка сжимается вместе с обрезкой
                if let l = live, let p = pendingCrop { commit(l, W: W, H: H, crop: p, setCrop: true) }
                pendingCrop = nil
                live = nil
            }
    }
}

final class FSState: ObservableObject {
    @Published var pos = 0.0
    @Published var playing = true
    @Published var visible = true
    var total = 0.0
    var dragging = false
}

/// Линия времени полноэкранного просмотра: весь монтаж, а не один кусок
struct FSBar: View {
    @ObservedObject var s: FSState
    let onToggle: () -> Void
    let onSeek: (Double) -> Void
    var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button(action: onToggle) {
                    Image(systemName: s.playing ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .medium)).foregroundColor(.white).frame(width: 22)
                }.buttonStyle(.plain)
                Text(mtTime(s.pos)).mNum(12).foregroundColor(.white)
                Slider(value: Binding(get: { min(s.pos, max(s.total, 0.1)) }, set: { s.pos = $0 }), in: 0...max(s.total, 0.1),
                       onEditingChanged: { editing in
                           s.dragging = editing
                           if !editing { onSeek(s.pos) }
                       })
                Text(mtTime(s.total)).mNum(12).foregroundColor(.white.opacity(0.7))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.65)))
            .padding(.horizontal, 60).padding(.bottom, 30)
            .opacity(s.visible ? 1 : 0)
            .allowsHitTesting(s.visible)
            .animation(.easeInOut(duration: 0.2), value: s.visible)
        }
    }
}

/// Воспроизведение на весь экран; выход по Esc (пробел — пауза, ← → — на 5 секунд)
final class MontageFullscreen: NSObject {
    private static var current: MontageFullscreen?
    private var window: NSWindow?
    private var monitor: Any?
    private var moveMonitor: Any?
    private var player: AVPlayer?
    private var base: Double?
    private weak var model: MontageModel?

    final class FSWindow: NSWindow { override var canBecomeKey: Bool { true } }

    static func show(url: URL, start: Double, base: Double?, len: Double? = nil, model: MontageModel) {
        current?.close()
        let c = MontageFullscreen()
        current = c
        c.open(item: AVPlayerItem(url: url), start: start, base: base, len: len, model: model)
    }

    /// На весь экран новым движком: весь монтаж одним элементом плеера, перемотка — простым переходом по времени
    static func showEngine(_ b: MEngine.Build, start: Double, total: Double, model: MontageModel) {
        current?.close()
        model.fullscreenEngine = true
        let c = MontageFullscreen()
        c.engineMode = true
        current = c
        let it = AVPlayerItem(asset: b.comp)
        it.videoComposition = b.video
        it.audioMix = b.mix
        it.audioTimePitchAlgorithm = .spectral
        c.open(item: it, start: start, base: 0, len: max(0.1, total), model: model)
    }

    private var engineMode = false

    private var len: Double?
    private var endObserver: Any?
    private let fsState = FSState()
    private var fsTimer: Timer?
    private var seekGen = 0
    private var lastMove = Date()

    /// Перемотка по всему монтажу: внутри текущего куска — сразу, иначе собираем нужный кусок
    private func seekProject(to t0: Double) {
        guard let p = player, let m = model, let b = base, let l = len else { return }
        let t = min(max(0, t0), max(0, m.viewTotal - 0.05))
        seekGen += 1
        let gen = seekGen
        fsState.pos = t
        if t >= b - 0.01, t < b + l {
            p.seek(to: CMTime(seconds: max(0, t - b), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            return
        }
        let was = p.rate != 0
        prefetched = nil
        p.pause()
        func load() {
            m.fetchChunk(at: t, failed: { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if let self = self, self.seekGen == gen, self.window != nil { load() } }
            }) { [weak self] url, from, nl in
                guard let self = self, self.seekGen == gen, let p = self.player, self.window != nil else { return }
                self.base = from
                self.len = nl
                p.replaceCurrentItem(with: AVPlayerItem(url: url))
                p.seek(to: CMTime(seconds: max(0, t - from), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                if was { p.play() }
                self.watchEnd()
            }
        }
        load()
    }

    private func togglePlay() {
        guard let p = player else { return }
        if p.rate == 0 { p.play() } else { p.pause() }
        fsState.playing = p.rate != 0
    }

    private var prefetched: (item: AVPlayerItem, from: Double, len: Double)?

    /// Следующий кусок собирается и читается заранее, пока идёт этот: на стыке остаётся только подменить его
    private func prefetchNext() {
        prefetched = nil
        guard let b = base, let l = len, let m = model else { return }
        m.fetchChunk(after: b + l) { [weak self] url, from, nl in
            guard let self = self, self.window != nil, self.base == b else { return }
            let asset = AVURLAsset(url: url)
            asset.loadValuesAsynchronously(forKeys: ["playable", "duration", "tracks"]) {
                DispatchQueue.main.async {
                    guard self.window != nil, self.base == b else { return }
                    self.prefetched = (AVPlayerItem(asset: asset), from, nl)
                }
            }
        }
    }

    /// Кусок кончился — берём следующий (он обычно уже собран и прочитан, пока шёл этот)
    private func watchEnd() {
        if let o = endObserver { NotificationCenter.default.removeObserver(o); endObserver = nil }
        guard let item = player?.currentItem else { return }
        if engineMode {
            // весь монтаж — один элемент: в конце просто стоп, следующих кусков нет
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                self?.fsState.playing = false
            }
            return
        }
        prefetchNext()
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self = self, let b = self.base, let l = self.len, let m = self.model else { return }
            if let pf = self.prefetched, abs(pf.from - (b + l)) < 0.01, let p = self.player {
                self.prefetched = nil
                self.base = pf.from
                self.len = pf.len
                p.replaceCurrentItem(with: pf.item)
                p.play()
                self.watchEnd()
                return
            }
            m.fetchChunk(after: b + l) { [weak self] url, from, nl in
                guard let self = self, let p = self.player, self.window != nil else { return }
                self.base = from
                self.len = nl
                p.replaceCurrentItem(with: AVPlayerItem(url: url))
                p.play()
                self.watchEnd()
            }
        }
    }

    private func open(item: AVPlayerItem, start: Double, base: Double?, len: Double?, model: MontageModel) {
        self.base = base
        self.len = len
        self.model = model
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let w = FSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = .screenSaver
        w.backgroundColor = .black
        w.isReleasedWhenClosed = false
        let v = AVPlayerView(frame: screen.frame)
        let p = AVPlayer(playerItem: item)
        p.volume = Float(model.master)
        v.player = p
        let custom = base != nil && len != nil
        v.controlsStyle = custom ? .none : .floating
        v.autoresizingMask = [.width, .height]
        if custom {
            // у куска своя длина (10 с), а перемотка нужна по всему монтажу — поэтому своя линия времени
            let box = NSView(frame: screen.frame)
            box.autoresizingMask = [.width, .height]
            box.addSubview(v)
            fsState.total = model.viewTotal
            fsState.pos = (base ?? 0) + max(0, start)
            let bar = NSHostingView(rootView: FSBar(s: fsState, onToggle: { [weak self] in self?.togglePlay() },
                                                    onSeek: { [weak self] t in self?.seekProject(to: t) }))
            bar.frame = NSRect(x: 0, y: 0, width: screen.frame.width, height: 120)
            bar.autoresizingMask = [.width, .maxYMargin]
            box.addSubview(bar)
            w.contentView = box
            w.acceptsMouseMovedEvents = true
            fsTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self = self, let p = self.player, let b = self.base else { return }
                if !self.fsState.dragging, p.rate != 0 || p.currentItem != nil {
                    let t = p.currentTime().seconds
                    if t.isFinite, self.seekGen == 0 || p.rate != 0 { self.fsState.pos = b + t }
                }
                self.fsState.playing = p.rate != 0
                self.fsState.visible = !self.fsState.playing || self.fsState.dragging || Date().timeIntervalSince(self.lastMove) < 2.5
            }
        } else {
            w.contentView = v
        }
        player = p
        window = w
        model.fullscreenOpen = true
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if start > 0.05 { p.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        p.play()
        if base != nil, len != nil { watchEnd() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self = self else { return e }
            if e.keyCode == 53 { self.close(); return nil }                          // Esc
            if e.keyCode == 49 { self.togglePlay(); return nil }                        // пробел
            if self.fsTimer != nil, e.keyCode == 123 || e.keyCode == 124 {              // ← → : на 5 секунд
                self.seekProject(to: self.fsState.pos + (e.keyCode == 124 ? 5 : -5)); self.lastMove = Date(); return nil
            }
            return e
        }
        moveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] e in
            self?.lastMove = Date()
            self?.fsState.visible = true
            return e
        }
    }

    func close() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        if let m = moveMonitor { NSEvent.removeMonitor(m); moveMonitor = nil }
        fsTimer?.invalidate(); fsTimer = nil
        if let o = endObserver { NotificationCenter.default.removeObserver(o); endObserver = nil }
        if let p = player {
            p.pause()
            let t = p.currentTime().seconds
            if let b = base, t.isFinite { model?.playhead = b + t }
        }
        player = nil
        window?.contentView = nil
        window?.orderOut(nil)
        window = nil
        model?.fullscreenEngine = false
        model?.fullscreenOpen = false
        if MontageFullscreen.current === self { MontageFullscreen.current = nil }
    }
}

// MARK: - Дорожки

struct MontageDrop: DropDelegate {
    let m: MontageModel
    let rowH: CGFloat
    let rulerH: CGFloat

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [UTType.plainText]) }

    func performDrop(info: DropInfo) -> Bool {
        guard let p = info.itemProviders(for: [UTType.plainText]).first else { return false }
        let loc = info.location
        let pps = m.pps
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? NSString else { return }
            let str = s as String
            if str.hasPrefix("mplate:") {
                // подложка из «Моих титров»
                DispatchQueue.main.async {
                    guard let it = MyPlateStore.shared.items.first(where: { $0.id == String(str.dropFirst(7)) }) else { return }
                    let row = min(max(Int((loc.y - rulerH) / rowH), 0), MTracks.count - 1)
                    let t = max(0, Double(loc.x) / pps)
                    let tr = MTracks.order[row]
                    m.addUserPlate(it, at: t, track: MTracks.isVideo(tr) ? tr : nil)
                }
                return
            }
            if str.hasPrefix("micon:") {
                // значок из окна «Значки»: id|цвет|размер|длительность
                DispatchQueue.main.async {
                    let parts = String(str.dropFirst(6)).components(separatedBy: "|")
                    guard let ic = MIcons.byID[parts[0]] else { return }
                    let color: NSColor? = parts.count > 1 && parts[1] != "-" ? NSColor(hexString: parts[1]) : nil
                    let size = parts.count > 2 ? Double(parts[2]) ?? 0.2 : 0.2
                    let dur = parts.count > 3 ? Double(parts[3]) ?? 4 : 4
                    let row = min(max(Int((loc.y - rulerH) / rowH), 0), MTracks.count - 1)
                    let t = max(0, Double(loc.x) / pps)
                    let tr = MTracks.order[row]
                    m.addIcon(ic, color: color, at: t, track: MTracks.isVideo(tr) ? tr : nil, size: size, duration: dur)
                }
                return
            }
            if str.hasPrefix("mtitle:") {
                // художественный титр из окна библиотеки титров
                DispatchQueue.main.async {
                    guard let tpl = MTitleTemplates.byID[String(str.dropFirst(7))] else { return }
                    let row = min(max(Int((loc.y - rulerH) / rowH), 0), MTracks.count - 1)
                    let t = max(0, Double(loc.x) / pps)          // на титры прилипание не действует: встают точно куда бросили
                    let tr = MTracks.order[row]
                    let st = MTitleLibraryState.shared
                    m.addTitleTemplate(tpl, at: t, track: MTracks.isVideo(tr) ? tr : nil,
                                       text: st.text.isEmpty ? nil : st.text, sub: st.sub.isEmpty ? nil : st.sub)
                }
                return
            }
            guard let id = UUID(uuidString: str) else { return }
            DispatchQueue.main.async {
                guard let media = m.project.media.first(where: { $0.id == id }) else { return }
                let row = min(max(Int((loc.y - rulerH) / rowH), 0), MTracks.count - 1)
                let t = m.snapped(max(0, Double(loc.x) / pps), excluding: nil)
                m.add(media, track: MTracks.order[row], at: t)
            }
        }
        return true
    }
}

/// Повторяющийся таймер для стола (автопрокрутка у края при перетаскивании)
final class MTick: NSObject {
    var fire: (() -> Void)?
    private var timer: Timer?
    func start(_ interval: Double) { timer?.invalidate(); timer = Timer.scheduledTimer(timeInterval: interval, target: self, selector: #selector(go), userInfo: nil, repeats: true) }
    func stop() { timer?.invalidate(); timer = nil }
    @objc private func go() { fire?() }
}

/// Связывает вертикальную прокрутку колонки названий дорожек и самих дорожек (линейка времени вне прокрутки)
final class MScrollLink {
    weak var labels: NSScrollView?
    weak var tracks: NSScrollView?
    weak var horizontal: NSScrollView?       // горизонтальная прокрутка стола (линейка и дорожки вместе)
    private var obs: [NSObjectProtocol] = []
    private var busy = false
    var pending: (time: Double, screen: CGFloat)?     // точка стола, которая при смене масштаба должна остаться на месте экрана
    var targetPps: Double = 0
    private var hObs: NSObjectProtocol?
    private var hBoundsObs: NSObjectProtocol?
    private var vObs: NSObjectProtocol?
    var programmatic = false
    var lastX: CGFloat = 0
    var onUserScroll: ((CGFloat) -> Void)?     // пользователь сам прокрутил стол по горизонтали: на сколько пикселей

    private var animTimer: Timer?
    func cancelAnim() { animTimer?.invalidate(); animTimer = nil }

    /// Плавная прокрутка стола к положению x (замедляется к концу)
    func animateH(to x: CGFloat, duration: Double = 0.4) {
        cancelAnim()
        guard let sv = horizontal else { return }
        let from = sv.contentView.bounds.origin.x
        if abs(x - from) < 1 { return }
        let t0 = Date()
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] tm in
            guard let self = self else { tm.invalidate(); return }
            let p = min(1, Date().timeIntervalSince(t0) / duration)
            let e = 1 - pow(1 - p, 3)
            self.scrollH(to: from + (x - from) * CGFloat(e))
            if p >= 1 { self.cancelAnim() }
        }
    }

    /// Прокрутка стола программой (не считается прокруткой пользователя)
    func scrollH(to x: CGFloat) {
        guard let sv = horizontal else { return }
        programmatic = true
        sv.contentView.scroll(to: NSPoint(x: x, y: sv.contentView.bounds.origin.y))
        sv.reflectScrolledClipView(sv.contentView)
        lastX = sv.contentView.bounds.origin.x
        programmatic = false
    }

    func watchHorizontal() {
        guard hObs == nil, let sv = horizontal, let doc = sv.documentView else { return }
        doc.postsFrameChangedNotifications = true
        sv.contentView.postsBoundsChangedNotifications = true
        lastX = sv.contentView.bounds.origin.x
        hBoundsObs = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self, weak sv] _ in
            guard let self = self, let sv = sv, !self.programmatic else { return }
            let x = sv.contentView.bounds.origin.x
            let d = x - self.lastX
            self.lastX = x
            if abs(d) > 0.01 { self.onUserScroll?(d) }
        }
        MViewport.shared.update(sv.contentView.bounds)
        vObs = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak sv] _ in
            if let sv = sv { MViewport.shared.update(sv.contentView.bounds) }      // что сейчас на экране: клипы рисуют только это
        }
        hObs = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: doc, queue: .main) { [weak self] _ in
            self?.applyPending()      // сразу при смене ширины стола, до отрисовки: без дёрганья
        }
    }

    func applyPending() {
        guard let p = pending, let sv = horizontal else { return }
        pending = nil
        let x = max(0, CGFloat(p.time * targetPps) - p.screen)
        _ = sv
        scrollH(to: x)
    }

    func connect() {
        guard obs.isEmpty, let l = labels, let t = tracks else { return }
        for pair in [(l, t), (t, l)] {
            let src = pair.0, dst = pair.1
            src.contentView.postsBoundsChangedNotifications = true
            obs.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: src.contentView, queue: .main) { [weak self, weak src, weak dst] _ in
                guard let self = self, !self.busy, let src = src, let dst = dst else { return }
                let y = src.contentView.bounds.origin.y
                if abs(dst.contentView.bounds.origin.y - y) < 0.5 { return }
                self.busy = true
                dst.contentView.scroll(to: NSPoint(x: dst.contentView.bounds.origin.x, y: y))
                dst.reflectScrolledClipView(dst.contentView)
                self.busy = false
            })
        }
    }
    deinit { obs.forEach { NotificationCenter.default.removeObserver($0) } }
}

struct MScrollSync: NSViewRepresentable {
    let link: MScrollLink
    let isLabels: Bool
    var horizontal = false

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        attach(v, tries: 0)
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private func attach(_ v: NSView, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (tries == 0 ? 0.02 : 0.1)) { [weak v] in
            guard let v = v else { return }
            if let sv = v.enclosingScrollView {
                if horizontal { link.horizontal = sv; link.watchHorizontal() } else if isLabels { link.labels = sv } else { link.tracks = sv }
                link.connect()
            } else if tries < 15 {
                attach(v, tries: tries + 1)
            }
        }
    }
}

struct MontageTimeline: View {
    @ObservedObject var m: MontageModel
    @State private var link = MScrollLink()
    @State private var openToken = 0
    @State private var rulerDrag = false
    @AppStorage("montageFollowMarker") private var followMarker = false
    @State private var wheelMonitor = MWheelMonitor()
    @State private var magnifyMonitor = MWheelMonitor()
    @State private var reserve: Double = 0          // запас пустого места справа (с): растёт при перетаскивании к краю, потом плавно убирается
    @State private var ticker = MTick()
    @State private var marquee: CGRect? = nil        // рамка выделения клипов мышкой
    @State private var marqueeBase: [UUID] = []
    @State private var openMark: UUID? = nil     // закладка, чья надпись показана щелчком при скрытых подписях
    @State private var hoverMark: UUID? = nil    // закладка под мышью: её надпись видна, пока мышь на ней
    @State private var markDrag: (id: UUID, t0: Double)? = nil     // закладка, которую переносят (зажали и тянут)
    @AppStorage("montageTrackH") private var trackH: Double = 46     // высота дорожек в режимах 2 и 4 окон
    @AppStorage("montageTrackH1") private var trackH1: Double = 46   // высота дорожек в одном окне (пределы уже)
    @AppStorage("montageLayout") private var layoutPref: Int = 0       // чтобы стол перерисовался при смене числа окон
    /// Высота дорожки: у одного окна и у режимов 2/4 окон своя, каждая запоминается
    private var rowH: CGFloat {
        MontageWindowController.layout == 1 ? CGFloat(min(max(trackH1, MTrackHeight.one.lowerBound), MTrackHeight.one.upperBound))
                                            : CGFloat(min(max(trackH, MTrackHeight.multi.lowerBound), MTrackHeight.multi.upperBound))
    }
    private var barLanes: (lanes: [UUID: Int], count: Int) { mBookmarkLanes(m.project.bookmarks ?? [], pps: m.pps, labels: m.timelineLabelsOn) }
    private var rulerH: CGFloat { 26 + CGFloat(barLanes.count - 1) * 14 }
    private var labelW: CGFloat { m.sourcePath == nil ? 54 : 40 }      // в режиме монтажа справа от названия дорожки — индикатор звука

    /// Прокручивает стол так, чтобы маркер был посередине (если можно)
    private func centerOn(_ t: Double) {
        guard let sv = link.horizontal else { return }
        let vis = sv.contentView.bounds
        let docW = sv.documentView?.frame.width ?? 0
        let x = min(max(0, CGFloat(t * m.pps) - vis.width / 2), max(0, docW - vis.width))
        if abs(x - vis.minX) < 0.5 { return }
        link.animateH(to: x)
    }

    /// Каждые 0,03 с: при перетаскивании клипа у края стол сам прокручивается (запас места справа создаётся заранее),
    /// а когда ничего не правится — лишний пустой запас справа плавно убирается, не из-под видимой части
    private func edgeTick() {
        guard let sv = link.horizontal else { return }
        let vis = sv.contentView.bounds
        let docW = sv.documentView?.frame.width ?? 0
        let pps = max(m.pps, 0.01)
        if m.dragBase != nil && NSEvent.pressedMouseButtons & 1 != 0 {
            reserve = max(reserve, m.total)
            guard let win = sv.window else { return }
            let p = sv.convert(win.mouseLocationOutsideOfEventStream, from: nil)
            let w = sv.bounds.width, zone: CGFloat = 60
            var v: CGFloat = 0
            if p.x > w - zone { v = min(2, (p.x - (w - zone)) / zone) } else if p.x < zone { v = -min(2, (zone - p.x) / zone) }
            guard v != 0 else { return }
            let want = vis.minX + v * 18
            if v > 0 { reserve = max(reserve, Double((want + vis.width) / CGFloat(pps)) + 5) }
            let nx = min(max(0, want), max(0, docW - vis.width))
            if abs(nx - vis.minX) > 0.01 {
                link.scrollH(to: nx)
                if let l = m.dragLast, let r = m.dragRefresh { r(l.w + (nx - l.scroll), l.h) }
            }
            return
        }
        let floorR = max(m.total, Double(vis.maxX / CGFloat(pps)) - 40 + 1)
        if reserve > floorR + 0.01 { reserve = max(floorR, reserve - 0.5) }
    }

    /// Слежение за маркером идёт сейчас (включено, видео играет)
    private var followActive: Bool { followMarker && (m.playerURL != nil || m.restarting) && m.isPlaying }

    /// «Следить за маркером» при проигрывании; переход маркера за пределы экрана (в начало или конец клипа, к закладке) тоже прокручивает стол
    private func followPlayhead(_ t: Double) {
        guard let sv = link.horizontal else { return }
        let vis = sv.contentView.bounds
        let px = CGFloat(t * m.pps)
        if (m.playerURL != nil || m.restarting) && m.isPlaying {
            // слежением во время проигрывания занят MFollowLine
        } else if !rulerDrag && (px < vis.minX || px > vis.maxX) {
            centerOn(t)
        }
    }

    private var contentWidth: CGFloat { CGFloat(max(max(m.total, reserve) + 40, 90) * m.pps) }
    private var rowsH: CGFloat { rowH * CGFloat(MTracks.count) }

    private func rowColor(_ t: Int, _ i: Int) -> Color {
        if MTracks.isVideo(t) { return Color.blue.opacity(i % 2 == 0 ? 0.05 : 0.09) }
        return Color.green.opacity(i % 2 == 0 ? 0.05 : 0.09)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Button { m.playhead = 0 } label: {
                    Image(systemName: "backward.end.fill").font(.system(size: 11, weight: .medium)).foregroundColor(.secondary)
                        .frame(width: labelW, height: rulerH)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(m.playhead < 0.01)
                .help(T("Маркер в начало монтажа (⌘←)"))
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(MTracks.order, id: \.self) { t in
                            HStack(spacing: 2) {
                                VStack(spacing: 3) {
                                    HStack(spacing: 3) {
                                        Text(MTracks.name(t)).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                                        Button { m.toggleTrackLock(t) } label: {
                                            Image(systemName: m.trackLocked(t) ? "lock.fill" : "lock.open")
                                                .font(.system(size: 10))
                                                .foregroundColor(m.trackLocked(t) ? .orange : Color.secondary.opacity(0.55))
                                                .frame(width: 14, height: 14).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help(T("Замок дорожки: клипы закрытой дорожки и всё, что с ними связано, не двигаются и не правятся, пока замок не снят."))
                                    }
                                    let st = m.trackSoundDisplay(t)
                                    HStack(spacing: 2) {
                                        if MTracks.isVideo(t) {
                                            let vs = m.trackVideoDisplay(t)
                                            Button { m.cycleTrackVideo(t) } label: {
                                                Image(systemName: vs == 1 ? "video.slash.fill" : "video.fill")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(vs == 0 ? .blue : (vs == 1 ? .gray : .red))
                                                    .frame(width: 18, height: 16).contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .help(T("Картинка дорожки: синяя камера — видна, серая зачёркнутая — выключена, красная — видна только эта дорожка (solo). Звук не отключается."))
                                        }
                                        // на дорожке нет ни одного клипа со звуком: значок бледный, чтобы «без звука» и «solo» не путали
                                        let silentTrack = !m.project.clips.contains { $0.track == t && $0.hasOwnSound && $0.off != true }
                                        Button { m.cycleTrackSound(t) } label: {
                                            // немая дорожка (пустая или без клипов со звуком): один и тот же бледный значок, щелчок ничего не меняет
                                            Image(systemName: silentTrack ? "speaker.fill" : (st == 1 ? "speaker.slash.fill" : "speaker.wave.2.fill"))
                                                .font(.system(size: 12))
                                                .foregroundColor(silentTrack ? .gray : (st == 0 ? .green : (st == 1 ? .gray : .red)))
                                                .opacity(silentTrack ? 0.3 : 1)
                                                .frame(width: 22, height: 16).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(silentTrack)
                                        .help((silentTrack ? T("На дорожке нет звука: клипов нет или у них звук выключен.") + " " : "")
                                              + T("Звук дорожки: зелёный — играет, серый — без звука, красный — играет только она (solo)."))
                                    }
                                }
                                .frame(width: 44)
                                if m.sourcePath == nil { MLevelBar(m: m, track: t, vertical: true).frame(width: 7).padding(.vertical, 5).padding(.trailing, 3) }
                            }
                                .frame(width: labelW, height: rowH)
                                .background(m.litTrack == t ? Color.accentColor.opacity(0.35) : rowColor(t, 0))
                                .contentShape(Rectangle())
                                .onTapGesture { m.selection = nil; m.activeTrack = t }
                                .help(T("Щелчок выбирает дорожку: туда пойдёт вставка"))
                                .contextMenu {
                                    Button(T("Выделить всю дорожку") + "\t⌃⌘A") { m.selectTrack(t) }
                                    Divider()
                                    Button(m.trackLocked(t) ? T("Снять замок с дорожки") : T("Закрыть дорожку замком")) { m.toggleTrackLock(t) }
                                    Divider()
                                    Button(T("Звук дорожки: играет")) { m.setTrackSound(t, 0) }
                                    Button(T("Звук дорожки: без звука")) { m.setTrackSound(t, 1) }
                                    Button(T("Звук дорожки: только эта (solo)")) { m.setTrackSound(t, 2) }
                                    Divider()
                                    Button(T("Добавить дорожку видео")) { m.addTrack(video: true) }
                                    Button(T("Добавить дорожку звука")) { m.addTrack(video: false) }
                                    Divider()
                                    Button(T("Удалить пустую дорожку") + " " + MTracks.name(t)) { m.removeTrack(t) }
                                        .disabled(!m.canRemoveTrack(t))
                                }
                        }
                    }
                    .frame(width: labelW)
                    .background(MScrollSync(link: link, isLabels: true))
                }
            }
            .frame(width: labelW)
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(spacing: 0) {
                    header
                    ScrollView(.vertical, showsIndicators: false) {
                        tracksArea.background(MScrollSync(link: link, isLabels: false))
                    }
                }
                .frame(width: contentWidth)
                .background(MScrollSync(link: link, isLabels: false, horizontal: true))
            }
            .overlay(Group {
                if followActive { MFollowLine(m: m, link: link) }
            }.clipped())
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { m.tlViewW = Double(g.size.width) }
                    .onChange(of: g.size.width) { w in m.tlViewW = Double(w) }
            })
        }
        .onAppear {
            // ⌃ + колесо мыши (или прокрутка двумя пальцами) над столом: масштаб от середины видимого, как щипок
            guard wheelMonitor.token == nil else { return }
            let lk = link, mm = m
            // щипок на трекпаде: события .magnify самой системы (раньше был жест SwiftUI, который иногда «залипал» и принимал касания за щипок).
            // Каждое событие — готовая прибавка к масштабу, начало и конец жеста приходят с фазами, потерять конец нельзя
            magnifyMonitor.token = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak lk, weak mm] e in
                guard let sv = lk?.horizontal, let mm = mm, e.window === sv.window,
                      sv.bounds.contains(sv.convert(e.locationInWindow, from: nil)) else { return e }
                let sens = MontageModel.zoomSens
                let step = pow(max(0.2, 1 + Double(e.magnification)), 0.6 * sens)
                // один щипок не должен проходить весь диапазон: шаг одного события ограничен (при высокой чувствительности — шире)
                let cap = max(1, sens)
                mm.zoomSoft(min(max(step, pow(0.8, cap)), pow(1.25, cap)))
                return nil
            }
            wheelMonitor.token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak lk, weak mm] e in
                guard e.modifierFlags.contains(.control), let sv = lk?.horizontal, let mm = mm, e.window === sv.window,
                      sv.bounds.contains(sv.convert(e.locationInWindow, from: nil)) else { return e }
                let dy = Double(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.012 : 0.1) * MontageModel.zoomSens
                guard abs(dy) > 0.0001 else { return nil }
                mm.zoomSoft(exp(dy))
                return nil
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if m.sourcePath != nil { m.closeSource() } })      // любой щелчок по столу (линейка, названия дорожек) возвращает показ и фокус на монтаж
        .onDisappear { ticker.stop(); if let t = wheelMonitor.token { NSEvent.removeMonitor(t); wheelMonitor.token = nil }; if let t = magnifyMonitor.token { NSEvent.removeMonitor(t); magnifyMonitor.token = nil } }
        .onChange(of: followMarker) { on in if on { centerOn(m.playhead) } }      // включили слежение: сразу ставим маркер на середину
        .onAppear {
            // перед каждой сменой масштаба запоминаем середину видимой шкалы: масштаб идёт от неё в стороны
            let lk = link, mm = m
            mm.scrollXNow = { [weak lk] in lk?.horizontal?.contentView.bounds.minX ?? 0 }
            ticker.fire = { edgeTick() }
            ticker.start(0.03)
            // пользователь листает стол, пока слежение идёт: проигрывание перематывается как при движении ползунка
            lk.onUserScroll = { [weak mm] d in
                guard let mm = mm, UserDefaults.standard.bool(forKey: "montageFollowMarker"), mm.playerURL != nil || mm.restarting, mm.isPlaying else { return }
                let t = min(max(0, mm.estimatedPlayhead(Date()) + Double(d) / mm.pps), mm.total)
                mm.playhead = t
                if mm.playerURL != nil { mm.userSeek?(t) } else { mm.restartPreviewSoon() }
            }
            // Сеанс масштабирования: серия шагов с паузами короче 0,4 с (ползунок, щипок, колесо). Маркер был на экране в начале —
            // масштаб идёт от него. Не было — от середины; если маркер въезжает в экран с любой стороны, он доезжает примерно до середины
            // (проходит её или попадает в узкую полосу вокруг неё) и дальше масштаб идёт от него
            var zoomAt = Date.distantPast
            var zoomFromMarker = false
            var zoomSide: Double? = nil
            mm.zoomHook = { [weak mm] new in
                guard let mm = mm else { return }
                lk.targetPps = new
                guard lk.pending == nil, let sv = lk.horizontal else { return }
                let vis = sv.contentView.bounds
                let old = mm.pps
                let px = CGFloat(mm.playhead) * CGFloat(old)
                let visible = px >= vis.minX && px <= vis.maxX
                let now = Date()
                if now.timeIntervalSince(zoomAt) > 0.4 {          // новый сеанс
                    // стол прижат к началу: если маркер левее середины или в самой узкой полосе около неё — сначала растёт вправо, маркер подхватится по дороге к середине;
                    // если маркер правее этой полосы — масштаб идёт от него сразу
                    zoomFromMarker = visible && (vis.minX >= 2 || Double(px - (vis.minX + vis.width / 2)) > Double(vis.width) * 0.03)
                    zoomSide = nil
                }
                zoomAt = now
                if visible {
                    let d = Double(px - (vis.minX + vis.width / 2))
                    if !zoomFromMarker, abs(d) < Double(vis.width) * 0.03 || (zoomSide.map { $0 * d < 0 } ?? false) { zoomFromMarker = true }
                    zoomSide = d
                } else { zoomSide = nil }
                if zoomFromMarker && visible { lk.pending = (mm.playhead, px - vis.minX) }      // от маркера: он остаётся на том же месте экрана
                else if vis.minX < 2 { lk.pending = (0, 0) }      // стол прижат к началу: левый край остаётся на месте, масштаб растёт только вправо
                else { lk.pending = (Double((vis.minX + vis.width / 2) / CGFloat(old)), vis.width / 2) }      // иначе от середины видимой шкалы
                for d in [0.1] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { lk.applyPending() } }
            }
        }
    }

    /// Линейка времени с закладками: не прокручивается по вертикали
    private var header: some View {
        let bl = barLanes
        return ZStack(alignment: .topLeading) {
            MRuler(pps: m.pps, width: contentWidth, height: rulerH)
                .background(Color(nsColor: .controlBackgroundColor))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("mtlH")).onChanged { v in
                    rulerDrag = true
                    m.playhead = max(0, Double(v.location.x) / m.pps)
                }.onEnded { _ in rulerDrag = false })
                .simultaneousGesture(TapGesture(count: 2).onEnded { m.playFromMarker() })
                .help(T("Щелчок — поставить маркер, двойной щелчок — играть с этого места"))
            if m.hasMarks {
                let a = CGFloat((m.project.markIn ?? 0) * m.pps), b = CGFloat((m.project.markOut ?? m.total) * m.pps)
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Color.accentColor.opacity(0.18)).frame(width: max(0, b - a), height: rulerH).offset(x: a)
                    if m.project.markIn != nil { Text("I").font(.system(size: 9, weight: .bold)).foregroundColor(.white).padding(.horizontal, 3).background(Color.accentColor).offset(x: a, y: rulerH - 12) }
                    if m.project.markOut != nil { Text("O").font(.system(size: 9, weight: .bold)).foregroundColor(.white).padding(.horizontal, 3).background(Color.accentColor).offset(x: b - 10, y: rulerH - 12) }
                }
                .allowsHitTesting(false)
            }
            ForEach(m.project.bookmarks ?? []) { mk in
                let col = MMarkPalette.color(mk.color)
                let lane = bl.lanes[mk.id] ?? 0
                // маркер стоит на закладке: её надпись видна сама, а закладка не мешает тянуть маркер — у него приоритет
                let atHead = abs(m.playhead - mk.time) * m.pps < 3 && markDrag?.id != mk.id
                HStack(spacing: 3) {
                    Image(systemName: "bookmark.fill").font(.system(size: 13, weight: .medium)).foregroundColor(col)
                        .shadow(color: .black.opacity(0.5), radius: 1)
                    if (m.timelineLabelsOn || openMark == mk.id || hoverMark == mk.id || atHead) && !mk.text.isEmpty {
                        Text(mk.text).font(.system(size: 9, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(col))
                            .allowsHitTesting(m.timelineLabelsOn || hoverMark == mk.id)
                    }
                }
                .fixedSize()
                .scaleEffect(markDrag?.id == mk.id ? 1.25 : 1, anchor: .bottomLeading)
                .contentShape(Rectangle())
                .offset(x: CGFloat(mk.time * m.pps) - 5, y: 1 + CGFloat(lane) * 14)
                .help(mtTime(mk.time) + (mk.text.isEmpty ? "" : " — " + mk.text) + "\n" + T("Зажать и тянуть — перенести"))
                .allowsHitTesting(!atHead)
                .zIndex(openMark == mk.id || hoverMark == mk.id || atHead || markDrag?.id == mk.id ? 1 : 0)
                .onHover { h in
                    if h { hoverMark = mk.id } else if hoverMark == mk.id { hoverMark = nil }
                }
                // зажали и потянули — закладка переносится (с прилипанием к краям клипов); одна отмена возвращает её на место
                .gesture(LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("mtlH")))
                    .onChanged { v in
                        guard case .second(true, let d) = v else { return }
                        if markDrag?.id != mk.id { markDrag = (mk.id, mk.time); m.checkpoint() }
                        guard let d = d, let md = markDrag else { return }
                        let t = max(0, md.t0 + Double(d.translation.width) / m.pps)
                        m.updateTimelineMark(mk.id, time: m.snapped(t, excluding: nil))
                    }
                    .onEnded { _ in markDrag = nil })
                // щелчков у закладки нет: надпись видна при наведении, а сама закладка только перетаскивается
                .contextMenu {
                    Button(T("Переименовать")) {
                        if let t = askMontageName(T("Закладка на") + " " + mtTime(mk.time), initial: mk.text, allowEmpty: true) { m.renameTimelineMark(mk.id, t) }
                    }
                    Menu(T("Цвет")) {
                        ForEach(0..<MMarkPalette.colors.count, id: \.self) { ci in
                            Button(T(MMarkPalette.names[ci])) { m.updateTimelineMark(mk.id, color: ci) }
                        }
                    }
                    Button(T("Удалить")) { m.deleteTimelineMark(mk.id) }
                }
            }
            MLive(m: m) { t in
                ZStack(alignment: .top) { MPlayheadLine().frame(height: rulerH); MPlayheadHead() }
                    .frame(width: 11, height: rulerH, alignment: .top)
                    .offset(x: CGFloat(t * m.pps) - 5.5, y: 0)
            }
                .frame(width: contentWidth, height: rulerH, alignment: .topLeading)
                .opacity(followActive ? 0 : 1)
                .allowsHitTesting(false)
        }
        .frame(width: contentWidth, height: rulerH, alignment: .topLeading)
        .coordinateSpace(name: "mtlH")
        .onChange(of: m.playhead) { t in
            followPlayhead(t)
            // любое дальнейшее действие (маркер ушёл с закладки) закрывает надпись
            if let id = openMark, let mk = (m.project.bookmarks ?? []).first(where: { $0.id == id }), abs(mk.time - t) > 0.001 { openMark = nil }
        }
        .onChange(of: m.timelineLabelsOn) { _ in openMark = nil }
    }

    /// Дорожки с клипами: прокручиваются по вертикали
    private var tracksArea: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(Array(MTracks.order.enumerated()), id: \.element) { i, t in
                    Rectangle().fill(m.litTrack == t ? Color.accentColor.opacity(0.18) : rowColor(t, i)).frame(width: contentWidth, height: rowH)
                        .overlay(m.trackLocked(t) ? Color.orange.opacity(0.10) : Color.clear)
                        .overlay(Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1), alignment: .bottom)
                        .contentShape(Rectangle())
                        .onTapGesture { m.selection = nil; m.activeTrack = t; m.markerToHover() }      // любой щелчок по дорожке — маркер сюда
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { m.selection = nil }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("mtl"))
                .onChanged { v in
                    if marquee == nil { marqueeBase = NSEvent.modifierFlags.contains(.shift) ? m.selectedIDs : [] }
                    let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                                   width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                    marquee = r
                    var ids = marqueeBase
                    for c in m.project.clips where !ids.contains(c.id) {
                        let row = MTracks.order.firstIndex(of: c.track) ?? 0
                        let cr = CGRect(x: CGFloat(c.start * m.pps), y: CGFloat(row) * rowH + 3,
                                        width: max(10, CGFloat(c.duration * m.pps)), height: rowH - 6)
                        if cr.intersects(r) { ids.append(c.id) }
                    }
                    if ids.isEmpty { m.extra.removeAll(); m.selection = nil }
                    else { m.extra = Set(ids.dropFirst()); m.selection = ids[0] }
                }
                .onEnded { _ in marquee = nil; marqueeBase = [] })
            // по времени начала: правый клип рисуется поверх левого — нахлёст перехода и его оранжевая полоса не прячутся под соседом
            ForEach(m.project.clips.sorted { $0.start < $1.start }) { c in
                MClipView(m: m, clip: c, rowH: rowH, rulerH: 0)
            }
            MRecLiveView(m: m, rowH: rowH)       // идёт запись голоса: растущий клип с волной
            MSkimOverlay(m: m).frame(width: contentWidth, height: rowsH)     // просмотр наведением: кадр под мышью, маркер стоит
            if let r = marquee {
                Rectangle().fill(Color.accentColor.opacity(0.15))
                    .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
            }
            // границы зоны «вход»–«выход»: пунктир через весь стол
            ForEach([m.project.markIn, m.project.markOut].compactMap { $0 }, id: \.self) { t in
                Path { p in p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 0, y: rowsH)) }
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .frame(width: 1, height: rowsH)
                    .offset(x: CGFloat(t * m.pps), y: 0)
                    .allowsHitTesting(false)
            }
            ForEach(m.project.bookmarks ?? []) { mk in
                Rectangle().fill(MMarkPalette.color(mk.color).opacity(0.45))
                    .frame(width: 1, height: rowsH)
                    .offset(x: CGFloat(mk.time * m.pps), y: 0)
                    .allowsHitTesting(false)
            }
            MLive(m: m) { t in
                MPlayheadLine().frame(height: rowsH)
                    .offset(x: CGFloat(t * m.pps) - 0.625, y: 0)
            }
                .frame(width: contentWidth, height: rowsH, alignment: .topLeading)
                .opacity(followActive ? 0 : 1)
                .allowsHitTesting(false)
        }
        .frame(width: contentWidth, height: rowsH, alignment: .topLeading)
        .coordinateSpace(name: "mtl")
        // исходник был показан в окне просмотра: щелчок в любом месте монтажа возвращает просмотр к монтажу
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in
            if m.sourcePath != nil { m.closeSource() }
            if openMark != nil { openMark = nil }
        })
        .onDrop(of: [UTType.plainText], delegate: MontageDrop(m: m, rowH: rowH, rulerH: 0))
    }
}

/// Красный маркер при слежении: стол плавно едет под ним каждый кадр экрана, положение маркера между обновлениями плеера оценивается по времени
/// Живое время маркера: во время проигрывания — прямо у плеера, с заданной частотой (модель маркер не публикует, чтобы не пересчитывать
/// весь интерфейс); на паузе — сам маркер. Внутри — только то, что должно двигаться вживую
struct MLive<Content: View>: View {
    let m: MontageModel
    var fps: Double = 30
    @ViewBuilder let content: (Double) -> Content
    var body: some View {
        if m.playerURL != nil && m.isPlaying {
            TimelineView(.animation(minimumInterval: 1 / fps)) { ctx in content(m.estimatedPlayhead(ctx.date)) }
        } else {
            content(m.playhead)
        }
    }
}

struct MFollowLine: View {
    @ObservedObject var m: MontageModel
    let link: MScrollLink

    var body: some View {
        TimelineView(.animation) { ctx in
            let x = drive(m.estimatedPlayhead(ctx.date))
            ZStack(alignment: .top) { MPlayheadLine().frame(maxHeight: .infinity); MPlayheadHead() }
                .frame(width: 11)
                .frame(maxHeight: .infinity)
                .offset(x: x - 5.5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .allowsHitTesting(false)
    }

    /// Ставит стол так, чтобы маркер был посередине (у краёв — как получится); возвращает положение маркера на экране
    private func drive(_ est: Double) -> CGFloat {
        guard let sv = link.horizontal else { return -10 }
        link.cancelAnim()
        let vis = sv.contentView.bounds
        let docW = sv.documentView?.frame.width ?? 0
        let px = CGFloat(est * m.pps)
        let want = min(max(0, px - vis.width / 2), max(0, docW - vis.width))
        var now = want
        let gap = want - vis.minX
        if abs(gap) > 8 {
            // маркер далеко от середины (слежение только включили или стол листали): догоняем плавно, с поправкой на ход проигрывания
            now = vis.minX + gap * 0.2 + CGFloat(m.pps / 60)
            now = min(max(0, now), max(0, docW - vis.width))
            if (gap > 0 && now > want) || (gap < 0 && now < want) { now = want }
        }
        if abs(now - vis.minX) > 0.05 { link.scrollH(to: now) }
        return px - now
    }
}

struct MRuler: View {
    let pps: Double
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let steps: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
            let step = steps.first { $0 * pps >= 70 } ?? 600
            // мелкие деления между крупными: сколько частей и подходит ли такая частота при этом масштабе
            let parts: [Double: Int] = [0.5: 5, 1: 5, 2: 4, 5: 5, 10: 5, 15: 3, 30: 6, 60: 6, 120: 4, 300: 5, 600: 5]
            let n = parts[step] ?? 5
            let minorPx = step * pps / Double(n)
            var t = 0.0
            while t * pps < Double(size.width) {
                let x = CGFloat(t * pps)
                if minorPx >= 6 {
                    var minor = Path()
                    for k in 1..<n {
                        let mx = CGFloat((t + step * Double(k) / Double(n)) * pps)
                        minor.move(to: CGPoint(x: mx, y: height - 4))
                        minor.addLine(to: CGPoint(x: mx, y: height))
                    }
                    ctx.stroke(minor, with: .color(.secondary.opacity(0.7)), lineWidth: 1)
                }
                var path = Path()
                path.move(to: CGPoint(x: x, y: height - 8))
                path.addLine(to: CGPoint(x: x, y: height))
                ctx.stroke(path, with: .color(.secondary), lineWidth: 1)
                ctx.draw(Text(mtTime(t)).font(.system(size: 10)).foregroundColor(.secondary),
                         at: CGPoint(x: x + 3, y: 9), anchor: .leading)
                t += step
            }
        }
        .frame(width: width, height: height)
        .background(Color.primary.opacity(0.04))
    }
}

struct MClipView: View {
    @ObservedObject var m: MontageModel
    let clip: MClip
    let rowH: CGFloat
    let rulerH: CGFloat
    @State private var orig: MClip?
    @State private var trimOrig: MClip?
    @State private var fineMode = 0          // 1 — slip (⌥ на теле клипа), 2 — slide (⌘ на теле клипа)
    @State private var hoverMark: UUID?      // жёлтая закладка файла под мышью: рядом видна её надпись
    @State private var rollEdge = false      // ⌥ на краю: тянется стык с соседом
    @State private var trimMates: [MClip] = []

    private static let compoundColor = Color(red: 0.58, green: 0.30, blue: 0.85)

    private var color: Color {
        if clip.compound != nil { return Self.compoundColor }
        switch clip.kind {
        case .video: return Color(red: 0.20, green: 0.45, blue: 0.85)
        case .image: return Color(red: 0.10, green: 0.60, blue: 0.62)
        case .audio: return Color(red: 0.20, green: 0.62, blue: 0.35)
        case .title: return Color(red: 0.80, green: 0.45, blue: 0.15)
        }
    }

    private var label: String {
        var s = clip.kind == .title ? clip.text.replacingOccurrences(of: "\n", with: " ") : clip.name
        if m.isLocked(clip) { s = "🔒 " + s }
        if clip.kind == .video || clip.kind == .audio, abs(clip.speed - 1) > 0.01 { s += "  ×" + String(format: "%g", clip.speed) }
        if clip.kind == .video && clip.muted { s += "  🔇" }
        return s
    }

    private var linkColor: Color? {
        clip.linkID == nil ? nil : Color.red
    }

    private var titleFont: Font {
        var f = Font.custom((clip.fontName?.isEmpty == false) ? clip.fontName! : "Arial", size: 15)
        if clip.bold == true { f = f.bold() }
        if clip.italic == true { f = f.italic() }
        return f
    }

    var body: some View {
        let selected = m.isSelected(clip.id)
        let partner = m.partners(ofSelected: clip)
        let w = max(10, CGFloat(clip.duration * m.pps))
        let row = MTracks.order.firstIndex(of: clip.track) ?? 0
        let shape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
        ZStack(alignment: .leading) {
            shape.fill(color.opacity(selected ? 1 : 0.6))
            if clip.kind == .title {
                shape.fill(Color.black.opacity(0.45))
                Text(clip.text.replacingOccurrences(of: "\n", with: " "))
                    .font(titleFont).lineLimit(1)
                    .foregroundColor(mtNamedColor(clip.textColor))
                    .shadow(color: clip.shadow == false ? .clear : Color.black.opacity(0.8), radius: 1, x: 1, y: 1)
                    .padding(.horizontal, 12)
            } else {
                MClipFace(clip: clip, width: w, origin: CGFloat(clip.start * m.pps)).clipShape(shape).opacity(selected ? 1 : 0.85)
            }
            if m.missingPaths.contains(clip.path) {
                shape.fill(Color.red.opacity(0.35))
                shape.stroke(Color.red, lineWidth: 2)
            }
            // объём: мягкий блик сверху и лёгкое затемнение снизу, тонкий контур — клип не выглядит плоским прямоугольником
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.16), .clear, Color.black.opacity(0.10)], startPoint: .top, endPoint: .bottom)).allowsHitTesting(false)
            shape.strokeBorder(Color.black.opacity(selected ? 0.2 : 0.32), lineWidth: 0.75).allowsHitTesting(false)
            if partner { shape.stroke(Color.red, style: StrokeStyle(lineWidth: 3, dash: [6, 3])) }
            // выделение — синяя рамка с белой каймой внутри (видна и на светлых, и на тёмных клипах), поверх красного
            if selected {
                shape.strokeBorder(Color(red: 0.1, green: 0.42, blue: 1.0), lineWidth: 2.5)
                shape.strokeBorder(Color.white.opacity(0.9), lineWidth: 0.75).padding(2.5)
            }
            // красная связь: яркая полоса сверху клипа, внутри рамки выделения; видна у выбранного клипа и его связанных
            if let lc = linkColor, selected || partner {
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2).fill(lc).frame(height: 6)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.white.opacity(0.85), lineWidth: 0.75))
                        .padding(.horizontal, selected ? 5 : 3).padding(.top, selected ? 4.5 : 2.5)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }
            // появление и затухание: серый длинный треугольник на соответствующем краю клипа
            if clip.fadeIn > 0.01 || clip.fadeOut > 0.01 {
                GeometryReader { g in
                    let fi = min(CGFloat(clip.fadeIn) * CGFloat(m.pps), g.size.width / 2)
                    let fo = min(CGFloat(clip.fadeOut) * CGFloat(m.pps), g.size.width / 2)
                    Path { p in
                        if clip.fadeIn > 0.01 {
                            p.move(to: CGPoint(x: 0, y: g.size.height)); p.addLine(to: CGPoint(x: fi, y: g.size.height))
                            p.addLine(to: CGPoint(x: fi, y: 0)); p.closeSubpath()
                        }
                        if clip.fadeOut > 0.01 {
                            let x0 = g.size.width - fo
                            p.move(to: CGPoint(x: x0, y: 0)); p.addLine(to: CGPoint(x: x0, y: g.size.height))
                            p.addLine(to: CGPoint(x: g.size.width, y: g.size.height)); p.closeSubpath()
                        }
                    }
                    .fill(Color.gray.opacity(0.6))
                }
                .clipShape(shape)
                .allowsHitTesting(false)
            }
            if clip.compound != nil {      // составной клип: фиолетовая полоса снизу и значок «стопка» — отличается от обычного даже в середине стола
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle().fill(Self.compoundColor).frame(height: 6)
                }
                .clipShape(shape)
                .allowsHitTesting(false)
                shape.stroke(Self.compoundColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    .allowsHitTesting(false)
            }
            if clip.kind != .title {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        if clip.compound != nil {
                            Image(systemName: "square.stack.3d.up.fill").font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Capsule().fill(Self.compoundColor))
                                .help(T("Составной клип: несколько клипов, собранных в один"))
                        }
                        if m.missingPaths.contains(clip.path) { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9, weight: .medium)) }
                        if clip.linkID != nil { Image(systemName: "link").font(.system(size: 9, weight: .semibold)) }
                        if clip.isRev {      // разворот: двойная стрелка «назад» (как перемотка)
                            Image(systemName: "backward.fill").font(.system(size: 9, weight: .semibold))
                                .help(T("Играется задом наперёд"))
                        }
                        if clip.transition != .none && clip.isVisual {
                            Image(systemName: "sparkles").font(.system(size: 9, weight: .medium))
                        }
                        Text(label).font(.system(size: 10, weight: .medium)).lineLimit(1)
                    }
                    .foregroundColor(.white)
                    .shadow(color: .black, radius: 2)
                    .padding(.top, 5)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
            }
            if clip.kind == .video || clip.kind == .audio, let marks = m.media(path: clip.path)?.marks, clip.outPoint > clip.inPoint {
                ZStack(alignment: .bottomLeading) {
                    ForEach(marks) { mk in
                        let fr0 = (mk.time - clip.inPoint) / (clip.outPoint - clip.inPoint)
                        let frac = clip.isRev ? 1 - fr0 : fr0
                        if frac >= 0 && frac <= 1 {
                            HStack(spacing: 3) {
                                Image(systemName: "bookmark.fill").font(.system(size: 11, weight: .medium)).foregroundColor(mk.pt != nil ? .cyan : .yellow)
                                    .shadow(color: .black, radius: 1)
                                if hoverMark == mk.id {
                                    Text(mk.text.isEmpty ? mtTime(mk.time) : mk.text)
                                        .font(.system(size: 9, weight: .semibold)).foregroundColor(.black).lineLimit(1)
                                        .padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(Capsule().fill(mk.pt != nil ? Color.cyan : Color.yellow))
                                        .shadow(color: .black.opacity(0.4), radius: 1)
                                }
                            }
                                .fixedSize()
                                .contentShape(Rectangle())
                                .onHover { h in
                                    if h { hoverMark = mk.id } else if hoverMark == mk.id { hoverMark = nil }
                                }
                                .zIndex(hoverMark == mk.id ? 1 : 0)
                                .offset(x: CGFloat(frac) * w - 5)
                                .contextMenu {
                                    // голубая закладка найденного объекта: маска по этому объекту (окно маски открывается на этом кадре с уже выбранным объектом)
                                    if mk.pt != nil {
                                        Button(T("Построить маску по объекту…")) { m.maskFromMark(clip, mk) }
                                        Divider()
                                    }
                                    // обычная закладка на линии времени в том же месте и с тем же названием; жёлтая остаётся
                                    Button(T("Сделать закладкой на линии времени")) {
                                        let t = clip.start + (clip.isRev ? (clip.outPoint - mk.time) : (mk.time - clip.inPoint)) / clip.speed
                                        if (m.project.bookmarks ?? []).contains(where: { abs($0.time - t) < 0.02 && $0.text == mk.text }) {
                                            m.message = T("Такая закладка на линии времени уже есть")
                                        } else {
                                            m.addTimelineMark(at: t, text: mk.text)
                                        }
                                    }
                                }
                                .help(mtTime(mk.time) + (mk.text.isEmpty ? "" : " — " + mk.text))
                                .onTapGesture { m.playhead = clip.start + (clip.isRev ? (clip.outPoint - mk.time) : (mk.time - clip.inPoint)) / clip.speed }
                        }
                    }
                }
                .frame(width: w, height: rowH - 6, alignment: .bottomLeading)
            }
            if let ks = clip.keys, !ks.isEmpty {
                ZStack(alignment: .topLeading) {
                    ForEach(ks) { k in
                        let badges = mKeyBadges(clip, k)
                        if !badges.isEmpty {
                            HStack(spacing: 2) {
                                ForEach(badges, id: \.symbol) { bd in
                                    Image(systemName: bd.symbol).font(.system(size: 7, weight: .semibold)).foregroundColor(.white)
                                }
                            }
                            .padding(.horizontal, 3).padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .fixedSize()
                            .frame(width: 0, height: 0, alignment: .center)
                            .offset(x: CGFloat(k.t * m.pps), y: rowH - 6 - 13 - 6)
                            .allowsHitTesting(false)
                            .help(badges.map { $0.name }.joined(separator: ", "))
                        }
                        Image(systemName: "diamond.fill").font(.system(size: 9, weight: .medium)).foregroundColor(.orange)
                            .shadow(color: .black, radius: 1)
                            .offset(x: CGFloat(k.t * m.pps) - 4.5, y: rowH - 6 - 13)
                            .onTapGesture { m.playhead = clip.start + k.t }
                            .help(T("Потяните, чтобы передвинуть ключ"))
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 3)
                                    .onChanged { v in
                                        m.dragKey(clip.id, k.id, dx: Double(v.translation.width))
                                    }
                                    .onEnded { _ in m.endKeyDrag() }
                            )
                    }
                }
                .frame(width: w, height: rowH - 6, alignment: .topLeading)
            }
            HStack(spacing: 0) {
                handle(left: true)
                Spacer(minLength: 0)
                handle(left: false)
            }
        }
        .frame(width: w, height: rowH - 6)
        .overlay(Group {
            if clip.kind != .title && (clip.off == true || (clip.isVisual && !m.trackPictureShown(clip.track)) || (clip.kind == .audio && !m.trackAudible(clip.track))) {      // выключенный клип (или дорожка: камера, звук, solo) на столе темнеет
                RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.5)).allowsHitTesting(false)
            }
        })
        // переход в начале клипа: оранжевая полоса на всю заданную длительность (размер меняется только ползунком и длиной клипа);
        // часть, где переход реально идёт (нахлёст с левым клипом), плотнее — 70%, остальная — 35%
        .overlay(Group {
            if clip.transition != .none && clip.isVisual {
                let want = min(3, clip.transitionDur ?? 0.6, clip.duration / 2)
                let tin = MontageRender.transitionIn(clip, among: m.project.clips)
                let real = tin?.prev?.track == clip.track ? min(want, tin?.d ?? 0) : 0       // плотная часть — только нахлёст с левым клипом той же дорожки (transitionIn без соседа отдаёт заданную длину, а клип с другой дорожки в зазоре не в счёт)
                let orange = Color(red: 1.0, green: 0.58, blue: 0.0)
                let total = min(w, max(4, CGFloat(want * m.pps)))
                let realW = real > 0.01 ? min(total, max(4, CGFloat(real * m.pps))) : 0
                HStack(spacing: 0) {
                    if realW > 0 { Rectangle().fill(orange.opacity(0.70)).frame(width: realW)
                        .overlay(Rectangle().fill(Color.white.opacity(0.7)).frame(width: 1), alignment: .trailing) }
                    if total - realW > 0.5 { Rectangle().fill(orange.opacity(0.35)).frame(width: total - realW) }
                }
                .frame(width: total, height: rowH - 6, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .allowsHitTesting(false)
                .help(T("Переход"))
            }
        }, alignment: .leading)
        .opacity(clip.kind == .title && (clip.off == true || !m.trackPictureShown(clip.track)) ? 0.35 : 1)       // титры и слои и так тёмные: выключенные бледнеют
        .contentShape(Rectangle())
        .offset(x: CGFloat(clip.start * m.pps), y: rulerH + CGFloat(row) * rowH + 3)
        .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("mtl")).onEnded { v in
            // выбор образца цвета: щелчок по клипу — кадр образца берётся там, где щёлкнули (жест работает только в этом режиме)
            if clip.kind == .video || clip.kind == .image { m.finishMatchColor(reference: clip, at: Double(v.location.x) / max(1, m.pps)) } else { m.cancelMatchColorPick() }
        }, including: m.matchPicking ? .all : .none)
        .onTapGesture {
            if !m.matchPicking && m.linkingFrom == nil { m.markerToHover() }      // любой щелчок по клипу — маркер сюда (кроме выбора образца и связывания)
            if m.matchPicking {
                // клип-образец уже выбран жестом выше
            } else if let from = m.linkingFrom, from != clip.id {      // режим «Связать»: этот клип связывается с выбранным ранее
                m.link(from, clip.id)
                m.linkingFrom = nil
                m.extra.removeAll()
                m.selection = from
            } else if NSEvent.modifierFlags.contains(.shift) {  // ⇧-щелчок: добавить клип в выбор или убрать из него
                m.toggleSelect(clip.id)
            } else {
                m.extra.removeAll()
                m.selection = clip.id
            }
        }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("mtl"))
                .onChanged { v in
                    if orig == nil {
                        orig = clip; m.checkpoint(); m.touch(clip.id); m.beginDrag()
                        m.dragGrab = max(0, min(clip.duration, Double(v.startLocation.x) / m.pps - clip.start))
                        let f = NSEvent.modifierFlags
                        fineMode = 0
                        if clip.kind == .video || clip.kind == .audio {
                            if f.contains(.option) { fineMode = 1 }
                            else if f.contains(.command), m.hasNeighbor(clip.id, left: true), m.hasNeighbor(clip.id, left: false) { fineMode = 2 }
                        }
                    }
                    dragStep(v.translation.width, v.translation.height)
                    m.noteDrag(v.translation.width, v.translation.height) { w, h in dragStep(w, h) }
                }
                .onEnded { _ in m.endDrag(); orig = nil; if fineMode != 0 { fineMode = 0; m.scrubTime = nil; m.requestFrame(delay: 0) } }
        )
    }

    /// Один шаг перетаскивания клипа; tw/th — сдвиг мыши с начала перетаскивания (при автопрокрутке стола считается заново без движения мыши)
    private func dragStep(_ tw: CGFloat, _ th: CGFloat) {
                    guard !m.dragCancelled, let o = orig else { return }
                    if fineMode != 0 {
                        let d = Double(tw) / m.pps
                        if fineMode == 1 { m.slip(o.id, by: -d) } else { m.slide(o.id, by: d) }
                        if let nc = m.clip(o.id) { m.scrubTime = fineMode == 1 ? nc.start + 0.02 : nc.start + 0.02; m.requestFrame(delay: 0.03) }
                        return
                    }
                    var ns = max(0, o.start + Double(tw) / m.pps)
                    if NSEvent.modifierFlags.contains(.control) || NSEvent.modifierFlags.contains(.shift) {
                        ns = o.start        // с ⌃ или ⇧ — только по вертикали: время клипа не меняется, синхронизация не сбивается
                    } else {
                    // прилипание — только для видео, картинок и звука; титры встают точно куда их поставили
                    // группа (выделенные и связанные клипы) прилипает краями всей группы, а не только главного клипа
                    var loOff = 0.0, hiOff = o.duration
                    let mates = m.companions(of: o.id)
                    if !mates.isEmpty {
                        let baseClips = m.dragBase?.clips ?? m.project.clips
                        let mem = baseClips.filter { c in c.id == o.id || mates.contains(where: { $0.id == c.id }) }
                        if let lo = mem.map({ $0.start }).min(), let hi = mem.map({ $0.end }).max() {
                            let o0 = baseClips.first(where: { $0.id == o.id })?.start ?? o.start
                            loOff = lo - o0; hiOff = hi - o0
                        }
                    }
                    let a = o.kind == .title ? ns : m.snapped(ns + loOff, excluding: o.id) - loOff
                    let b = o.kind == .title ? ns : m.snapped(ns + hiOff, excluding: o.id) - hiOff
                    // сработавшая привязка (начала или конца клипа); если сработали обе — ближайшая
                    let da = abs(a - ns), db = abs(b - ns)
                    if da > 0.0001 && (db <= 0.0001 || da <= db) { ns = a } else if db > 0.0001 { ns = b }
                    }
                    let row0 = MTracks.order.firstIndex(of: o.track) ?? 0
                    let dyRows = Double(th / rowH)
                    let rowShift = (dyRows < 0 ? -1 : 1) * Int((abs(dyRows) + 0.2).rounded(.down))      // на соседнюю дорожку — только когда пройдено около 0,8 высоты строки, а не половина
                    let nr = min(max(row0 + rowShift, 0), MTracks.count - 1)
                    m.move(o.id, start: max(0, ns), track: MTracks.order[nr])
    }

    /// Один шаг обрезки края клипа (см. dragStep)
    private func trimStep(left: Bool, _ tw: CGFloat) {
                        guard !m.dragCancelled, let o = trimOrig else { return }
                        if rollEdge {
                            let raw = (left ? o.start : o.end) + Double(tw) / m.pps
                            m.roll(o.id, left: left, to: m.snapped(raw, excluding: o.id))
                            if let nc = m.clip(o.id) {
                                m.scrubTime = left ? nc.start + 0.02 : max(nc.start, nc.end - 0.04)
                                m.requestFrame(delay: 0.03)
                            }
                            return
                        }
                        if left {
                            let t = o.kind == .title ? max(0, o.start + Double(tw) / m.pps) : m.snapped(o.start + Double(tw) / m.pps, excluding: o.id)
                            m.trimLeft(o.id, to: t)
                            m.trimMates(o.id, left: true, delta: (m.clip(o.id)?.start ?? t) - o.start, origs: trimMates)
                        } else {
                            let t = o.kind == .title ? o.end + Double(tw) / m.pps : m.snapped(o.end + Double(tw) / m.pps, excluding: o.id)
                            m.trimRightRipple(o.id, to: t, mates: trimMates)        // выделенные тянутся блоком и толкают
                            if o.kind == .title { m.trimMates(o.id, left: false, delta: (m.clip(o.id)?.end ?? t) - o.end, origs: trimMates) }
                        }
                        // в окне просмотра — кадр на том крае, который тянут
                        if let nc = m.project.clips.first(where: { $0.id == o.id }) {
                            m.scrubTime = left ? nc.start + 0.02 : max(nc.start, nc.end - 0.04)
                            m.requestFrame(delay: 0.03)
                        }
    }

    private func handle(left: Bool) -> some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.38))
            Capsule().fill(Color.black.opacity(0.55)).frame(width: 2, height: 16)
        }
        .frame(width: 11)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .help(clip.kind == .title || clip.kind == .image
              ? T("Потяните за край, чтобы изменить длительность")
              : T("Потяните за край, чтобы обрезать клип с этой стороны. С ⌥ двигается стык с соседним клипом (один короче, другой длиннее)"))
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("mtl"))
                    .onChanged { v in
                        if trimOrig == nil {
                            trimOrig = clip; m.checkpoint()
                            if !m.isSelected(clip.id) { m.extra.removeAll(); m.selection = clip.id }
                            trimMates = m.expandedSelection().filter { $0.id != clip.id }
                            rollEdge = NSEvent.modifierFlags.contains(.option) && (clip.kind == .video || clip.kind == .audio) && m.hasNeighbor(clip.id, left: left)
                            m.beginDrag()
                        }
                        trimStep(left: left, v.translation.width)
                        m.noteDrag(v.translation.width, 0) { w, _ in trimStep(left: left, w) }
                    }
                    .onEnded { _ in
                        m.endDrag(); rollEdge = false
                        trimOrig = nil; trimMates = []
                        m.scrubTime = nil
                        m.requestFrame(delay: 0)   // снова кадр под красным маркером
                    }
            )
    }
}

// MARK: - Свойства клипа

struct PosGrid: View {
    @Binding var value: Int

    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { c in
                        let i = r * 3 + c
                        Button { value = i } label: {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(value == i ? Color.accentColor : Color.primary.opacity(0.15))
                                .frame(width: 22, height: 14)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct MontageInspector: View {
    @ObservedObject var m: MontageModel
    @State private var pathAmp = 0.2
    @State private var pathTurns = 1.0

    private func bind<V>(_ c: MClip, _ kp: WritableKeyPath<MClip, V>) -> Binding<V> {
        Binding(get: { m.project.clips.first(where: { $0.id == c.id })?[keyPath: kp] ?? c[keyPath: kp] },
                set: { v in m.editSelected { $0[keyPath: kp] = v } })
    }

    @ViewBuilder
    private func keyframeSection(_ c: MClip) -> some View {
        if m.selectedIDs.count == 1 {
            Divider()
            sectionHeader("anim", T("Анимация"))
            if isOpen("anim") {
            Button { m.addKey(c.id) } label: { Label(T("Ключ на маркере"), systemImage: "diamond") }
                .buttonStyle(MButtonStyle())
                .help(T("Запомнить положение клипа на месте красного маркера"))
            if c.hasMotion {
                let kindNames = [T("Анимация: ручные ключи"), T("Анимация: путь по фигуре"), T("Анимация: наезд или панорама"), T("Анимация: камера (вписывание)"), T("Анимация: движение титра")]
                HStack(spacing: 8) {
                    Text(kindNames[min(4, max(0, c.motionKind))]).font(.caption).foregroundColor(.secondary)
                    if c.motionKind != 0 {
                        Button(T("Сделать ручной")) { m.makeAnimManual(c.id) }
                            .buttonStyle(MButtonStyle())
                            .help(T("Рамка в кадре начнёт править ключ на маркере, а не весь путь"))
                    }
                }
                .help(c.motionKind == 0 ? T("Рамка в кадре правит ключ на маркере (или ставит новый); с ⌥ — сдвигает весь путь") : T("Рамка в кадре сдвигает и растягивает весь путь; с ⌥ — правит ключ на маркере, и анимация становится ручной"))
            }
            if c.kind == .video || c.kind == .image || c.kind == .title {
                MFrozenMenu(key: mfKey("L3466")) {
                    Button(T("Круг")) { m.applyPath(0, turns: pathTurns, amount: pathAmp) }
                    Button(T("Овал")) { m.applyPath(1, turns: pathTurns, amount: pathAmp) }
                    Button(T("Восьмёрка")) { m.applyPath(2, turns: pathTurns, amount: pathAmp) }
                    Button(T("Волна")) { m.applyPath(3, turns: pathTurns, amount: pathAmp) }
                    Button(T("Зигзаг")) { m.applyPath(4, turns: pathTurns, amount: pathAmp) }
                    Button(T("Спираль")) { m.applyPath(5, turns: pathTurns, amount: pathAmp) }
                    Button(T("Отскок")) { m.applyPath(6, turns: pathTurns, amount: pathAmp) }
                    Button(T("Облёт")) { m.applyPath(7, turns: pathTurns, amount: pathAmp) }
                } label: { Label(T("Путь по фигуре"), systemImage: "scribble.variable") }
                    .help(T("Расставить ключи по готовой траектории вокруг текущего положения"))
                HStack {
                    Text(T("Размах")).font(.caption).foregroundColor(.secondary)
                    // на уже стоящем пути ползунок сразу растягивает или сжимает его; для новой фигуры — её размах
                    Slider(value: Binding(get: { pathAmp }, set: { v in
                        let old = pathAmp
                        pathAmp = v
                        if let cc = m.clip(c.id), cc.hasMotion, old > 0 { m.scalePath(c.id, by: v / old) }
                    }), in: 0.05...0.5)
                    .help(T("Размах пути: для новой фигуры — её размер, на уже стоящем пути — растягивает или сжимает его, картинка своего размера не меняет"))
                }
                Stepper(Tf("Витков: %@", String(format: "%g", pathTurns)), value: $pathTurns, in: 0.5...8, step: 0.5).font(.caption)
            }
            if c.kind == .video || c.kind == .image || c.kind == .title {
                Button { MAnimWindow.shared.show(m) } label: { Label(T("Расширенные…"), systemImage: "slider.horizontal.3") }
                    .buttonStyle(MButtonStyle())
                    .help(T("Отдельное окно: готовые пути, плавная кривая через ключи, скорость каждого отрезка"))
            }
            if let ks = c.keys, !ks.isEmpty {
                ForEach(ks.sorted { $0.t < $1.t }) { k in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "diamond.fill").foregroundColor(.orange).font(.caption)
                            Button(mtTime(k.t)) { m.playhead = c.start + k.t }.buttonStyle(.link)
                                .help(T("Перейти к этому ключу"))
                            Button { m.setKeyTime(c.id, k.id, k.t - 0.04) } label: { Image(systemName: "chevron.left") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Ключ на кадр раньше"))
                            Button { m.setKeyTime(c.id, k.id, k.t + 0.04) } label: { Image(systemName: "chevron.right") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Ключ на кадр позже"))
                            Button { m.setKeyTime(c.id, k.id, m.playhead - c.start) } label: { Image(systemName: "scope") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Перенести ключ на маркер"))
                            if c.kind == .video || c.kind == .image {
                                Text(String(format: "x %d%%  y %d%%  %d×%d%%", Int(k.x * 100), Int(k.y * 100), Int(k.w * 100), Int(k.h * 100)))
                                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button { m.deleteKey(c.id, k.id) } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить ключ"))
                        }
                        if c.kind != .title { keyProps(c, k) }
                    }
                }
                Button(T("Убрать анимацию")) { m.clearKeys(c.id) }
                Text(c.kind == .title
                     ? T("Передвиньте маркер, добавьте ключ и потяните титр или его уголки в окне просмотра — текст поедет и изменит размер от ключа к ключу.")
                     : (c.kind == .audio
                        ? T("Добавьте ключи в разных местах клипа и задайте громкость в «Свойствах ключа» — между ключами она меняется плавно.")
                        : T("Передвиньте маркер, добавьте ключ и поменяйте положение или размер рамки в окне просмотра — клип поедет от ключа к ключу.")))
                    .font(.caption).foregroundColor(.secondary)
            } else {
                Text(T("Ключевые кадры двигают и меняют размер клипа по ходу ролика."))
                    .font(.caption).foregroundColor(.secondary)
            }
            }
        }
    }

    /// Что запоминает ключ, кроме положения и размера: громкость, яркость, обрезка, размер текста
    @ViewBuilder
    private func keyProps(_ c: MClip, _ k: MKey) -> some View {
        DisclosureGroup(T("Свойства ключа")) {
            VStack(alignment: .leading, spacing: 4) {
                if c.kind == .title {
                    row("X") {
                        Slider(value: Binding(get: { k.x }, set: { v in m.editKey(c.id, k.id) { $0.x = v } }), in: 0...1)
                        Text("\(Int((k.x * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                    row("Y") {
                        Slider(value: Binding(get: { k.y }, set: { v in m.editKey(c.id, k.id) { $0.y = v } }), in: 0...1)
                        Text("\(Int((k.y * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                    row(T("Размер")) {
                        Slider(value: Binding(get: { k.tsize ?? c.textSize }, set: { v in m.editKey(c.id, k.id) { $0.tsize = v } }), in: 0.03...0.25)
                        Text("\(Int(((k.tsize ?? c.textSize) * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                }
                if c.hasOwnSound {
                    row(T("Громкость")) {
                        Slider(value: Binding(get: { min(1, k.vol ?? c.volume) }, set: { v in m.editKey(c.id, k.id) { $0.vol = v < 0.03 ? 0 : v } }), in: 0...1)     // до 100 %: больше движок просмотра не умеет
                        Text("\(Int((k.vol ?? c.volume) * 100))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                }
                if c.kind == .video || c.kind == .image {
                    let b = c.color ?? MColorAdj()
                    keyNum(c, k, T("Непрозрачность"), \.opa, c.opacity ?? 1, 0...1, pct: true)
                    keyNum(c, k, T("Яркость"), \.bri, b.brightness, -1...1, pct: true)
                    keyNum(c, k, T("Контраст"), \.con, b.contrast, 0.2...2, pct: true)
                    keyNum(c, k, T("Цветность"), \.sat, b.saturation, 0...3, pct: true)
                    keyNum(c, k, T("Гамма"), \.gam, b.gamma, 0.5...2, pct: false)
                    keyNum(c, k, T("Оттенок"), \.hue, b.hue, -180...180, pct: false, unit: "°")
                    keyNum(c, k, T("Теплота"), \.warm, b.warmth, -1...1, pct: true)
                    keyNum(c, k, T("Резкость"), \.sharp, b.sharpness, 0...2, pct: false)
                    keyNum(c, k, T("Размытие"), \.blur, b.blur, 0...20, pct: false)
                }
                if c.hasOwnSound {
                    keyNum(c, k, T("Низкие"), \.eqL, c.eqLow ?? 0, -15...15, pct: false, unit: " dB")
                    keyNum(c, k, T("Средние"), \.eqM, c.eqMid ?? 0, -15...15, pct: false, unit: " dB")
                    keyNum(c, k, T("Высокие"), \.eqH, c.eqHigh ?? 0, -15...15, pct: false, unit: " dB")
                }
            }
            .padding(.top, 4)
        }
        .font(.caption)
    }

    /// Строка свойства ключа: показывает значение ключа (или обычное, пока ключ его не задал) и записывает только в этот ключ
    private func keyNum(_ c: MClip, _ k: MKey, _ title: String, _ kp: WritableKeyPath<MKey, Double?>, _ base: Double,
                        _ range: ClosedRange<Double>, pct: Bool, unit: String = "") -> some View {
        let val = k[keyPath: kp] ?? base
        return row(title) {
            Slider(value: Binding(get: { k[keyPath: kp] ?? base }, set: { v in m.editKey(c.id, k.id) { $0[keyPath: kp] = v } }), in: range)
            Text(pct ? "\(Int((val * 100).rounded()))%" : (unit == "°" || unit == " dB" ? "\(Int(val.rounded()))\(unit)" : String(format: "%.1f", val)))
                .mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16, height: 1)
        }
    }

    // MARK: подложка титра (графическая вставка)

    /// Строка панели подложки: узкая панель, поэтому подпись переносится по словам, а содержимое сжимается по ширине
    private func plateRow<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(title).font(.callout).foregroundColor(.secondary).multilineTextAlignment(.trailing)
                .lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                .frame(width: 82, alignment: .trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func plateSlider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ set: @escaping (inout MClip, Double) -> Void) -> some View {
        plateRow(title) {
            Slider(value: Binding(get: { value }, set: { v in m.editSelected { set(&$0, v) } }), in: range)
            Text("\(Int((value * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
    }

    @ViewBuilder private func plateSection(_ c: MClip) -> some View {
        let cur = m.project.clips.first(where: { $0.id == c.id }) ?? c
        let st = MPlateStyle(rawValue: cur.plate ?? "") ?? .paper
        let defHex = String(format: "0x%06X", st.defaultColor)
        Divider()
        sectionHeader("plate", T("Подложка"))
        if isOpen("plate") {
            plateRow(T("Вид")) {
                Picker("", selection: Binding<String>(get: { cur.plate ?? "" }, set: { v in m.editSelected { $0.plate = v } })) {
                    ForEach(MPlateStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden()
            }
            if st == .custom {
                plateRow(T("Картинка")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cur.plateImage.map { ($0 as NSString).lastPathComponent } ?? T("не выбрана")).font(.caption).lineLimit(1).truncationMode(.middle)
                        if let pth = cur.plateImage, !FileManager.default.fileExists(atPath: pth) {
                            Label(T("Файл не найден"), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.red)
                        }
                        Button(cur.plateImage == nil ? T("Выбрать файл…") : T("Заменить файл…")) {
                            let pn = NSOpenPanel()
                            pn.allowedContentTypes = [.image]
                            pn.allowsMultipleSelection = false
                            pn.message = T("Выберите картинку для подложки (лучше PNG с прозрачным фоном)")
                            if pn.runModal() == .OK, let u = pn.url { m.editSelected { $0.plate = "custom"; $0.plateImage = u.path } }
                        }
                    }
                }
                plateRow(T("Размер картинки")) {
                    Toggle(T("Вписать с сохранением пропорций"), isOn: Binding(get: { cur.plateFit ?? true }, set: { v in m.editSelected { $0.plateFit = v ? nil : false } }))
                }
            }
            plateRow(st == .custom ? T("Окрасить") : T("Цвет")) {
                ColorPicker("", selection: Binding(get: { Self.color(from: cur.plateColor ?? defHex) },
                                                   set: { v in m.editSelected { $0.plateColor = Self.hex(v) } }), supportsOpacity: false)
                    .labelsHidden()
                Button(T("Родной")) { m.editSelected { $0.plateColor = nil } }.disabled(cur.plateColor == nil)
            }
            if st == .custom, cur.plateColor != nil {
                plateRow(T("Способ окраски")) {
                    Picker("", selection: Binding<Bool>(get: { cur.plateSolid == true }, set: { v in m.editSelected { $0.plateSolid = v ? true : nil } })) {
                        Text(T("Тонировка")).tag(false)
                        Text(T("Заливка")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .help(T("Тонировка: цвет умножается на картинку, светлое становится цветным, тени и рисунок остаются. Заливка: вся форма картинки закрашивается одним цветом, как силуэт."))
                }
            }
            plateSlider(T("Прозрачность"), cur.plateOpacity ?? 1, 0.05...1) { $0.plateOpacity = $1 >= 0.995 ? nil : $1 }
            plateSlider(T("Неровность краёв"), (cur.plateRough ?? 1) / 2, 0...1) { $0.plateRough = $1 * 2 }
            plateSlider(T("Мягкость краёв"), cur.plateFeather ?? 0, 0...1) { $0.plateFeather = $1 < 0.01 ? nil : $1 }
            plateSlider(T("Тень"), (cur.plateShadow ?? 1) / 2, 0...1) { $0.plateShadow = $1 * 2 }
            plateSlider(T("Контур"), (cur.plateBorder ?? 0) / 0.08, 0...1) { $0.plateBorder = $1 < 0.01 ? nil : $1 * 0.08 }
            plateRow(T("Цвет контура")) {
                ColorPicker("", selection: Binding(get: { Self.color(from: cur.plateBorderColor ?? "0x000000") },
                                                   set: { v in m.editSelected { $0.plateBorderColor = Self.hex(v) } }), supportsOpacity: false)
                    .labelsHidden()
            }
        }
        Divider()
        sectionHeader("plateFrame", T("Размер и место подложки"))
        if isOpen("plateFrame") {
            plateSlider(T("Ширина"), cur.plateW ?? 0.8, 0.1...1) { $0.plateW = $1 }
            plateSlider(T("Высота"), cur.plateH ?? 0.2, 0.04...0.8) { $0.plateH = $1 }
            plateSlider(T("По горизонтали"), cur.tx ?? 0.5, 0...1) { $0.tx = $1 }
            plateSlider(T("По вертикали"), cur.ty ?? 0.5, 0...1) { $0.ty = $1 }
            Button(T("Сохранить в «Мои титры»…")) {
                if let n = mtAskName(T("Название титра"), T("Мой титр")) { m.saveUserPlate(c.id, name: n) }
            }
            .help(T("Подложка (и связанный с ней текст) попадёт в набор «Мои титры» в библиотеке титров; своя картинка копируется в папку программы"))
            Button(T("Вернуть оформление")) {
                m.editSelected {
                    $0.plateColor = nil; $0.plateOpacity = nil; $0.plateRough = nil; $0.plateBorder = nil
                    $0.plateBorderColor = nil; $0.plateShadow = nil; $0.plateFeather = nil
                }
            }
        }
    }

    /// Длительность, скорость, появление и затухание — над первым раскрывающимся разделом (у титров тоже)
    /// У корректирующего слоя и скрытия области — только длительность (появление, затухание и заезд на них не действуют)
    private func adjDuration(_ c: MClip) -> some View {
        row(T("Длительность")) {
            Stepper(value: Binding(get: { c.outPoint }, set: { v in m.editSelected { $0.outPoint = max(0.5, v) } }),
                    in: 0.5...600, step: 0.5) { Text(String(format: "%.1f", c.outPoint) + " " + T("с")) }
        }
    }

    @ViewBuilder
    private func timingRows(_ c: MClip, _ sel: [MClip]) -> some View {
        if sel.allSatisfy({ $0.kind == .image || $0.kind == .title }) {
            row(T("Длительность")) {
                Stepper(value: Binding(get: { c.outPoint }, set: { v in m.editSelected { $0.outPoint = max(0.5, v) } }),
                        in: 0.5...600, step: 0.5) { Text(String(format: "%.1f", c.outPoint) + " " + T("с")) }
            }
        }

        if sel.allSatisfy({ $0.kind == .video || $0.kind == .audio }) {
            row(T("Скорость")) {
                // готовые значения и своя скорость (от ×0,1 до ×10); своя, если выбрана, тоже стоит в списке
                let presets = [0.25, 0.5, 1.0, 1.5, 2.0, 4.0]
                let cur = (m.project.clips.first(where: { $0.id == c.id }) ?? c).speed
                MFrozenMenu(key: mfKey("sp\(cur)")) {
                    ForEach(presets, id: \.self) { v in
                        Toggle("×" + String(format: "%g", v), isOn: Binding(get: { abs(cur - v) < 0.0005 }, set: { _ in m.setSpeed(v) }))
                    }
                    if !presets.contains(where: { abs($0 - cur) < 0.0005 }) {
                        Divider()
                        Toggle("×" + String(format: "%g", cur), isOn: .constant(true))
                    }
                    Divider()
                    Button(T("Своя скорость…")) {
                        let txt = askMontageName(T("Скорость клипа: от 0,1 до 10 (например, 0,8 или 1,25)"), initial: String(format: "%g", cur).replacingOccurrences(of: ".", with: ","))
                        if let t = txt, let v = Double(t.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "×", with: "").trimmingCharacters(in: .whitespaces)) {
                            m.setSpeed(min(10, max(0.1, (v * 1000).rounded() / 1000)))
                        }
                    }
                } label: { Text("×" + String(format: "%g", cur)) }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            if sel.count == 1, c.freeze != true, !c.isRev {
                row(T("Скорость плавно")) {
                    MFrozenMenu(key: mfKey("L3740")) {
                        ForEach([2.0, 3.0, 4.0], id: \.self) { v in Button(T("Разгон до") + " ×" + String(format: "%g", v)) { m.rampSpeed(to: v) } }
                        ForEach([0.5, 0.25], id: \.self) { v in Button(T("Замедление до") + " ×" + String(format: "%g", v)) { m.rampSpeed(to: v) } }
                    } label: { Text(T("Выбрать…")) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help(T("Скорость плавно меняется от текущей до выбранной по всему клипу (клип режется на ступеньки, связанные части тоже)"))
                }
            }
            if sel.count == 1, c.freeze == true {
                row(T("Стоп-кадр")) {
                    Button(T("Убрать и склеить")) { m.removeFreeze(c.id) }
                        .help(T("Стоп-кадр убирается, остальное сдвигается назад, а разрезанный клип склеивается обратно. Длительность стоп-кадра меняется обрезкой его края на столе."))
                }
            }
            if sel.count == 1, c.kind == .video, c.freeze != true {
                row(T("Стоп-кадр")) {
                    MFrozenMenu(key: mfKey("L3756")) {
                        ForEach([1.0, 2.0, 3.0, 5.0, 10.0], id: \.self) { v in Button("\(Int(v)) " + T("с")) { m.insertFreeze(v) } }
                    } label: { Text(T("На маркере…")) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help(T("Кадр под маркером замирает на выбранное время, остальное сдвигается вправо"))
                }
            }
            if sel.allSatisfy({ $0.kind == .video && $0.freeze != true }) {
                row(T("Стабилизация")) {
                    Picker("", selection: Binding(get: { (m.project.clips.first(where: { $0.id == c.id }) ?? c).stab ?? 0 },
                                                  set: { v in m.editSelected { $0.stab = v == 0 ? nil : v } })) {
                        Text(T("Нет")).tag(0); Text(T("Слабая")).tag(1); Text(T("Средняя")).tag(2); Text(T("Сильная")).tag(3)
                    }
                    .labelsHidden().fixedSize()
                    .help(T("Убирает дрожание камеры; изображение чуть увеличивается по краям. Сильная стабилизация дольше собирается."))
                }
            }
            if c.freeze != true { row(T("Разворот")) {
                Toggle(isOn: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.reversed == true },
                                     set: { v in m.setReversed(v) })) {
                    HStack(spacing: 4) {
                        Image(systemName: "backward.fill").font(.system(size: 10, weight: .medium)).foregroundColor(.secondary)
                        Text(T("Задом наперёд")).lineLimit(1)
                    }
                    .fixedSize()
                }
                .toggleStyle(.checkbox)
                .help(T("Клип играется задом наперёд в своих границах: место на столе, длина и обрезка те же, звук тоже идёт назад. Края обрезки меняются местами сами."))
                Spacer(minLength: 0)
            } }
        }
        row(T("Появление")) {
            Slider(value: bind(c, \.fadeIn), in: 0...10)
            Text(String(format: "%.1f", c.fadeIn)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
        row(T("Затухание")) {
            Slider(value: bind(c, \.fadeOut), in: 0...10)
            Text(String(format: "%.1f", c.fadeOut)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
        if c.kind == .title, c.crawl != true { animRows(c) }
        if sel.count == 1, c.compound != nil {
            row(T("Составной клип")) {
                Button(T("Развернуть")) { m.expandCompound() }
                    .help(T("Вернуть отдельные клипы на их дорожки. Работает, если длина и скорость составного клипа не менялись."))
            }
        }
    }

    /// Анимация появления и ухода титра и подложки (заезд сбоку, масштаб текста, «стирание» подложки)
    @ViewBuilder
    private func animRows(_ c: MClip) -> some View {
        let isPlate = c.plate != nil
        let opts: [(String, String)] = [("", T("Нет")), ("left", T("Слева")), ("right", T("Справа")), ("top", T("Сверху")), ("bottom", T("Снизу")),
                                        isPlate ? ("wipe", T("Стирание")) : ("zoom", T("Масштаб"))]
        row(T("Вход")) {
            Picker("", selection: Binding(get: { c.animIn ?? "" }, set: { v in m.editSelected { $0.animIn = v.isEmpty ? nil : v } })) {
                ForEach(opts, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden().fixedSize()
                .help(T("Как титр появляется: выезжает сбоку, нарастает или, у подложки, «стирается» слева направо. Работает вместе с «Появлением» (плавным проявлением). Не действует у титров с ключевыми кадрами и у наклонной строки."))
        }
        row(T("Уход")) {
            Picker("", selection: Binding(get: { c.animOut ?? "" }, set: { v in m.editSelected { $0.animOut = v.isEmpty ? nil : v } })) {
                ForEach(opts, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden().fixedSize()
        }
        if c.animIn != nil || c.animOut != nil {
            row(T("Длительность хода")) {
                Slider(value: Binding(get: { c.animDur ?? 0.6 }, set: { v in m.editSelected { $0.animDur = abs(v - 0.6) < 0.02 ? nil : v } }), in: 0.2...2)
                Text(String(format: "%.1f", c.animDur ?? 0.6)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16, height: 1)
            }
        }
    }

    /// Ползунок сдвига центра от середины кадра: 0 — по центру (так стоит клип по умолчанию и после «Вернуть размер и место»)
    private func offsetRow(_ c: MClip, _ title: String, horizontal: Bool) -> some View {
        let value = Binding<Double>(
            get: {
                guard let cc = m.project.clips.first(where: { $0.id == c.id }), let o = m.centerOffset(cc) else { return 0 }
                let v = (horizontal ? o.x : o.y) * 2
                return abs(v) < 0.005 ? 0 : min(max(v, -1), 1)
            },
            set: { v in
                let off = (abs(v) < 0.015 ? 0 : v) / 2
                if horizontal { m.setCenterOffset(c.id, x: off) } else { m.setCenterOffset(c.id, y: off) }
            })
        return row(title) {
            Slider(value: value, in: -1...1)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { value.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("По центру"))
        }
    }

    private func eqRow(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MClip, Double?>) -> some View {
        let b = Binding<Double>(
            get: { (m.project.clips.first(where: { $0.id == c.id }) ?? c)[keyPath: kp] ?? 0 },
            set: { v in m.editSelected { $0[keyPath: kp] = abs(v) < 0.05 ? nil : v } })
        return row(title) {
            Slider(value: b, in: -15...15)
            Text(String(format: "%+.0f дБ", b.wrappedValue)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { b.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }

    // MARK: Звук: очистка, тембр, динамика, эффекты

    private func voiceSet(_ f: @escaping (inout MVoice) -> Void) {
        m.editSelected { var v = $0.voice ?? MVoice(); f(&v); $0.voice = v.isActive ? v : nil }
    }

    private func fxSet(_ f: @escaping (inout MAudioFx) -> Void) {
        m.editSelected { var x = $0.fx ?? MAudioFx(); f(&x); $0.fx = x.isActive ? x : nil }
    }

    private func fxSliderT(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ text: String, reset: Double? = nil, _ set: @escaping (Double) -> Void) -> some View {
        let t = text.replacingOccurrences(of: "кГц", with: T("кГц")).replacingOccurrences(of: "Гц", with: T("Гц"))
            .replacingOccurrences(of: "дБ", with: T("дБ")).replacingOccurrences(of: "мс", with: T("мс"))
        return row(title) {
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range)
            Text(t).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            if let d = reset {
                Button { set(d) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
                    .opacity(abs(value - d) > 0.0005 ? 1 : 0.35)
            } else { Color.clear.frame(width: 16, height: 1) }
        }
    }

    private func fxSlider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ fmt: String, _ set: @escaping (Double) -> Void) -> some View {
        fxSliderT(title, value, range, String(format: fmt, value), set)
    }

    @State private var noisePick: Int?

    private func subhead(_ t: String) -> some View {
        Text(t).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }

    /// Одно изменение голоса и эффектов сразу: одна запись в истории отмены
    private func soundSet(_ f: @escaping (inout MVoice, inout MAudioFx) -> Void) {
        m.editSelected {
            var v = $0.voice ?? MVoice(), x = $0.fx ?? MAudioFx()
            f(&v, &x)
            $0.voice = v.isActive ? v : nil
            $0.fx = x.isActive ? x : nil
        }
    }

    @ViewBuilder
    private func soundRows(_ c: MClip) -> some View {
        let cl = m.project.clips.first(where: { $0.id == c.id }) ?? c
        let vc = cl.voice ?? MVoice(), cur = cl.fx ?? MAudioFx()
        // способы убрать шум собраны в один список: быстрые уровни, точная настройка и вычитание по образцу
        let mode = cur.profile != nil ? 5 : (cur.nr != nil ? 4 : (noisePick == 5 ? 5 : vc.noise))

        row(T("Готовые")) {
            MFrozenMenu(key: mfKey("nz\(vc.isActive)\(cur.isActive)\(mode)")) {
                Button(T("Выключить всё")) { soundSet { v, x in v = MVoice(); x = MAudioFx() } }
                Divider()
                Button(T("Чистый голос (шумодав, срез низких, мягкий компрессор)")) { soundSet { v, _ in v = MVoice(noise: 2, comp: 1, lowCut: true) } }
                Button(T("Изоляция голоса (только речь, без фона)")) { soundSet { v, _ in v = MVoice(noise: 0, comp: 1, lowCut: true, iso: true) } }
                Button(T("Радио (сильнее сжатие)")) { soundSet { v, _ in v = MVoice(noise: 2, comp: 3, lowCut: true) } }
                Divider()
                Button(T("Голос: тепло и чёткость")) {
                    soundSet { _, x in x.bands = [MEQBand(f: 120, g: 2.5, q: 0.9), MEQBand(f: 3200, g: 3, q: 1.0), MEQBand(f: 9000, g: 1.5, q: 0.8)] }
                }
                Button(T("Телефон")) {
                    soundSet { _, x in x.bands = [MEQBand(f: 300, g: -9, q: 0.5), MEQBand(f: 1800, g: 5, q: 0.8), MEQBand(f: 5000, g: -10, q: 0.5)] }
                }
                Button(T("Убрать гул и бубнение")) {
                    soundSet { _, x in x.bands = [MEQBand(f: 100, g: -6, q: 1.2), MEQBand(f: 350, g: -3, q: 1.0)] }
                }
            } label: { Text(vc.isActive || cur.isActive ? T("Включены") : T("Выбрать…")) }
                .menuStyle(.borderlessButton).fixedSize()
                .help(T("Готовые настройки звука: обработка голоса и эквалайзер. Работают в просмотре и в готовом файле."))
        }

        subhead(T("Очистка"))
        row(T("Шум")) {
            Picker("", selection: Binding(get: { mode }, set: { v in
                noisePick = v == 5 ? 5 : nil
                soundSet { vo, x in
                    vo.noise = (1...3).contains(v) ? v : 0
                    x.nr = v == 4 ? (x.nr ?? 15) : nil
                    if v != 5 { x.profile = nil }
                }
            })) {
                Text(T("Нет")).tag(0); Text(T("Слабый")).tag(1); Text(T("Средний")).tag(2); Text(T("Сильный")).tag(3)
                Text(T("Точная настройка")).tag(4); Text(T("По образцу")).tag(5)
            }.labelsHidden().fixedSize()
        }
        if mode == 4, let nr = cur.nr {
            fxSlider(T("Сила"), nr, 1...40, "%.0f дБ") { v in fxSet { $0.nr = v } }
            fxSlider(T("Уровень шума"), cur.nf, -80...(-20), "%.0f дБ") { v in fxSet { $0.nf = v } }
        }
        if mode == 5 {
            row(T("Образец")) {
                MFrozenMenu(key: mfKey("pr\(cur.profile != nil)")) {
                    Button(T("Между метками «вход» и «выход»")) { m.captureNoise(c.id, kind: 0) }
                    Button(T("Первая секунда клипа")) { m.captureNoise(c.id, kind: 1) }
                    Button(T("Секунда от маркера")) { m.captureNoise(c.id, kind: 2) }
                } label: { Text(cur.profile != nil ? T("Образец взят") : T("Взять образец…")) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(T("Выделите участок, где слышен только шум (комната, гул, шипение), и программа вычтет именно этот шум из всего клипа"))
            }
            if cur.profile != nil {
                fxSlider(T("Сила"), cur.profileAmount, 0...1, "%.2f") { v in fxSet { $0.profileAmount = v } }
            }
        }
        row("") { Toggle(T("Срез низких (гул, вздохи)"), isOn: Binding(get: { vc.lowCut }, set: { v in voiceSet { $0.lowCut = v } })).toggleStyle(.checkbox) }
        row("") {
            Toggle(T("Изоляция голоса"), isOn: Binding(get: { vc.iso == true }, set: { v in voiceSet { $0.iso = v ? true : nil } })).toggleStyle(.checkbox)
                .help(T("Оставляет речь и убирает фон: срез всего, что вне полосы голоса, шумоподавление и «ворота», закрывающие шум между словами. Сильнее обычного шумоподавления; если обрезает тихие слова — выключите."))
        }

        subhead(T("Тембр"))
        Group {
            eqRow(c, T("Низкие"), \.eqLow).disabled(c.animEqL)
            eqRow(c, T("Средние"), \.eqMid).disabled(c.animEqM)
            eqRow(c, T("Высокие"), \.eqHigh).disabled(c.animEqH)
        }
        ForEach(Array(cur.bands.enumerated()), id: \.element.id) { i, b in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(T("Полоса") + " \(i + 1)").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button { fxSet { if i < $0.bands.count { $0.bands.remove(at: i) } } } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).foregroundColor(.secondary).help(T("Убрать полосу"))
                }
                fxSliderT(T("Частота"), log10(b.f), log10(20)...log10(20000), b.f >= 1000 ? String(format: "%.1f кГц", b.f / 1000) : String(format: "%.0f Гц", b.f)) { v in fxSet { if i < $0.bands.count { $0.bands[i].f = pow(10, v) } } }
                fxSlider(T("Усиление"), b.g, -18...18, "%+.1f дБ") { v in fxSet { if i < $0.bands.count { $0.bands[i].g = v } } }
                fxSlider(T("Добротность"), b.q, 0.2...8, "%.1f") { v in fxSet { if i < $0.bands.count { $0.bands[i].q = v } } }
            }
        }
        if cur.bands.count < 6 {
            row("") { Button(T("Добавить полосу эквалайзера")) { fxSet { if $0.bands.count < 6 { $0.bands.append(MEQBand()) } } }.controlSize(.small) }
        }

        subhead(T("Динамика"))
        row(T("Компрессор")) {
            Picker("", selection: Binding(get: { vc.comp }, set: { v in voiceSet { $0.comp = v } })) {
                Text(T("Нет")).tag(0); Text(T("Мягкий")).tag(1); Text(T("Средний")).tag(2); Text(T("Сильный")).tag(3)
            }.labelsHidden().fixedSize()
        }
        row(T("Ограничитель")) {
            Toggle("", isOn: Binding(get: { cur.limit != nil }, set: { v in fxSet { $0.limit = v ? -3 : nil } })).toggleStyle(.checkbox).labelsHidden()
        }
        if let l = cur.limit {
            fxSlider(T("Потолок"), l, -24...0, "%.1f дБ") { v in fxSet { $0.limit = v } }
        }

        subhead(T("Эффекты"))
        row(T("Эхо")) {
            Toggle("", isOn: Binding(get: { cur.echoMs != nil }, set: { v in fxSet { $0.echoMs = v ? 300 : nil } })).toggleStyle(.checkbox).labelsHidden()
        }
        if let e = cur.echoMs {
            fxSlider(T("Задержка"), e, 20...1000, "%.0f мс") { v in fxSet { $0.echoMs = v } }
            fxSlider(T("Повторы"), cur.echoDecay, 0.05...0.9, "%.2f") { v in fxSet { $0.echoDecay = v } }
        }
        row(T("Реверберация")) {
            Picker("", selection: Binding(get: { cur.reverb }, set: { v in fxSet { $0.reverb = v } })) {
                Text(T("Нет")).tag(0); Text(T("Комната")).tag(1); Text(T("Зал")).tag(2); Text(T("Собор")).tag(3)
            }.labelsHidden().fixedSize()
        }
        if cur.reverb > 0 {
            fxSlider(T("Сила"), cur.reverbMix, 0.05...1, "%.2f") { v in fxSet { $0.reverbMix = v } }
        }
    }

    // MARK: Кеинг

    private static var colorSampler: NSColorSampler?

    /// Строка кеинга: подпись над элементами, на всю ширину панели (в узкой панели строка с подписью слева расползается)
    @ViewBuilder
    private func keyBlock<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !title.isEmpty { Text(title).font(.caption).foregroundColor(.secondary) }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func keyingOf(_ c: MClip) -> MKeying? { m.project.clips.first(where: { $0.id == c.id })?.keying }
    private func setKeying(_ f: @escaping (inout MKeying) -> Void) {
        m.editSelected { var k = $0.keying ?? MKeying(); f(&k); $0.keying = k }
    }
    private func keyColor(_ hex: String) -> Color {
        let v = Int(hex, radix: 16) ?? 0
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }

    private func keySlider(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MKeying, Double>, _ range: ClosedRange<Double>, _ def: Double,
                           pct: Bool = true, help: String) -> some View {
        let b = Binding<Double>(get: { (keyingOf(c) ?? MKeying())[keyPath: kp] }, set: { v in setKeying { $0[keyPath: kp] = v } })
        let v = b.wrappedValue
        return keyBlock(title) {
            Slider(value: b, in: range)
            Text(pct ? "\(Int((v * 100).rounded()))%" : String(format: "%.1f", v)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { b.wrappedValue = def } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
        .help(help)
    }

    private func maskSet(_ f: @escaping (inout MAutoMask) -> Void) {
        m.editSelected { if var a = $0.amask { f(&a); $0.amask = a } }
    }

    @ViewBuilder
    private func autoMaskSection(_ c: MClip) -> some View {
        if c.kind == .video && c.freeze != true {
            Divider()
            collapsible("automask", T("Маска по человеку и предмету")) {
                let cur = m.project.clips.first(where: { $0.id == c.id }) ?? c
                if let am = cur.amask {
                    if cur.maskStale {
                        Text(T("Клип длиннее обработанного куска, развёрнут, или кадры маски удалены: маска не действует.")).font(.caption).foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    row(T("Фон")) {
                        Picker("", selection: Binding<Int>(get: { am.mode }, set: { v in maskSet { $0.mode = v } })) {
                            ForEach(0..<MAutoMask.names.count, id: \.self) { Text(T(MAutoMask.names[$0])).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    if am.mode == 4 {
                        fxSliderT(T("Экспозиция"), am.cExp, -2...2, String(format: "%+.1f", am.cExp), reset: 0) { v in maskSet { $0.cExp = v } }
                        fxSliderT(T("Цветность"), am.cSat, 0...2, "\(Int((am.cSat * 100).rounded()))%", reset: 1) { v in maskSet { $0.cSat = v } }
                        fxSliderT(T("Теплота"), am.cWarm, -1...1, "\(Int((am.cWarm * 100).rounded()))%", reset: 0) { v in maskSet { $0.cWarm = v } }
                    } else if am.mode != 0 {
                        fxSliderT(T("Сила"), am.amount, 0...1, "\(Int((am.amount * 100).rounded()))%", reset: 0.7) { v in maskSet { $0.amount = v } }
                    }
                    fxSliderT(T("Край"), Double(am.grow), -6...6, am.grow == 0 ? T("как есть") : (am.grow > 0 ? "+\(am.grow)" : "\(am.grow)"), reset: 0) { v in maskSet { $0.grow = Int(v.rounded()) } }
                        .help(T("Сжать (минус) или расширить (плюс) границу маски: убирает ореол по контуру или возвращает срезанные волосы."))
                    fxSliderT(T("Мягкость края"), am.feather, 0...1, "\(Int((am.feather * 100).rounded()))%", reset: 0.3) { v in maskSet { $0.feather = v } }
                    row("") {
                        Toggle(T("Инвертировать (эффект на самом объекте)"), isOn: Binding(get: { am.invert }, set: { v in maskSet { $0.invert = v } })).toggleStyle(.checkbox)
                            .help(T("Эффект действует на человека или предмет, а фон остаётся как есть: например, размыть лицо или номер."))
                    }
                    Text(String(format: T("Найдено: %@%@%@"), am.people ? T("только люди") : T("люди и предметы"), am.picked ? ", " + T("один объект") : "", am.area ? ", " + T("в рамке") : ""))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button { m.openAutoMaskPanel() } label: { Label(cur.amask == nil ? T("Сделать маску…") : T("Объект и область…"), systemImage: "person.crop.rectangle") }
                        .buttonStyle(MButtonStyle()).disabled(!m.canAutoMask || m.busyText != nil)
                        .help(T("Покажет кадр клипа: щёлкните по нужному человеку или предмету, протяните рамку, чтобы ограничить область. Программа найдёт их в кадрах клипа (до 3 минут). Фон потом можно убрать, размыть, сделать чёрно-белым или затемнить. Кеинг и цвет остаются как были."))
                    if cur.amask != nil {
                        Button(T("Убрать маску")) { m.removeAutoMask() }
                    }
                }
                Text(T("Зачем это нужно: маска отделяет человека или предмет от фона и сама следует за ним. Клип с убранным фоном можно положить на дорожку выше: под ним будет виден другой фон или копия этого же клипа с размытием или другим цветом. Так получаются движущиеся маски."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func keyingSection(_ c: MClip) -> some View {
        Divider()
        collapsible("keying", T("Кеинг (вырезание фона)")) {
            let kg = keyingOf(c)
            keyBlock("") {
                Toggle(T("Вырезать фон"), isOn: Binding(get: { keyingOf(c)?.on ?? false }, set: { on in setKeying { $0.on = on } }))
                    .toggleStyle(.checkbox)
                    .help(T("Включает или выключает только само вырезание: настройки ниже остаются и доступны всегда. Фон выбранного цвета становится прозрачным (хромакей), под клипом видно то, что лежит на дорожках ниже. Не связан с ключевыми кадрами: настройки одни на весь клип."))
            }
            do {
                let k = kg ?? MKeying()
                keyBlock(T("Цвет фона")) {
                    HStack(spacing: 5) {
                        ForEach(0..<MKeying.presets.count, id: \.self) { i in
                            let pr = MKeying.presets[i]
                            Circle().fill(keyColor(pr.hex)).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Color.primary.opacity(0.35), lineWidth: 1))
                                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2.5).padding(-3).opacity(k.color.uppercased() == pr.hex ? 1 : 0))
                                .contentShape(Circle())
                                .onTapGesture { setKeying { $0.color = pr.hex } }
                                .help(T(pr.name))
                        }
                        Spacer(minLength: 0)
                    }
                }
                keyBlock("") {
                    HStack(spacing: 8) {
                        Button {
                            // пипетка: цвет любой точки экрана, в том числе из окна просмотра
                            NSApp.activate(ignoringOtherApps: true)
                            let sampler = NSColorSampler()
                            Self.colorSampler = sampler
                            sampler.show { picked in
                                Self.colorSampler = nil
                                guard let col = picked?.usingColorSpace(.sRGB) else { return }
                                let hex = String(format: "%02X%02X%02X", Int((col.redComponent * 255).rounded()), Int((col.greenComponent * 255).rounded()), Int((col.blueComponent * 255).rounded()))
                                setKeying { $0.color = hex }
                            }
                        } label: { Label(T("Пипетка"), systemImage: "eyedropper") }
                            .buttonStyle(MButtonStyle()).controlSize(.small)
                            .help(T("Взять цвет фона с экрана: щёлкните по фону в окне просмотра. Esc — отмена."))
                        ColorPicker("", selection: Binding(get: { keyColor(keyingOf(c)?.color ?? "00B140") },
                                                           set: { col in
                                                               guard let n = NSColor(col).usingColorSpace(.sRGB) else { return }
                                                               let hex = String(format: "%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
                                                               setKeying { $0.color = hex }
                                                           }), supportsOpacity: false)
                            .labelsHidden().frame(width: 44).help(T("Выбрать цвет вручную"))
                        Text("#" + k.color.uppercased()).font(.caption.monospaced()).foregroundColor(.secondary)
                        Spacer(minLength: 0)
                    }
                }
                keyBlock(T("Метод")) {
                    Picker("", selection: Binding(get: { keyingOf(c)?.rgbMode ?? false }, set: { v in setKeying { $0.rgbMode = v } })) {
                        Text(T("По цветности")).tag(false)
                        Text("RGB").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .help(T("По цветности (YUV) лучше для видео с зелёным или синим экраном. RGB — для ровных цветных фонов и картинок."))
                }
                keySlider(c, T("Допуск"), \.similarity, 0.01...0.5, 0.05, help: T("Насколько цвет может отличаться от выбранного и всё равно вырезаться. Больше — вырезается больше, но можно задеть предмет."))
                keySlider(c, T("Мягкость края"), \.blend, 0...0.5, 0.08, help: T("Плавный переход между вырезанным и оставшимся: убирает рваный край."))
                keySlider(c, T("Подавление отсвета"), \.despill, 0...1, 0.10, help: T("Убирает зелёный или синий отсвет фона на краях и волосах предмета."))
                keyBlock(T("Сжатие края")) {
                    Stepper(value: Binding(get: { keyingOf(c)?.shrink ?? 0 }, set: { v in setKeying { $0.shrink = v } }), in: 0...6) {
                        Text("\(k.shrink) px").mNum(10.5)
                    }
                    .help(T("Подтачивает край предмета на несколько пикселей: убирает светлую кайму."))
                }
                keySlider(c, T("Растушёвка края"), \.feather, 0...8, 0, pct: false, help: T("Размывает край предмета, чтобы он естественно вписался в новый фон."))
                keyBlock("") {
                    Toggle(T("Показать маску"), isOn: Binding(get: { keyingOf(c)?.showMask ?? false }, set: { v in setKeying { $0.showMask = v } }))
                        .toggleStyle(.checkbox)
                        .help(T("Показывает маску: белое остаётся, чёрное вырезано. Так проще подбирать допуск и край. Перед выводом в файл выключите."))
                }
                Text(T("Совет: подберите допуск, включив «Показать маску», затем выключите её."))
                    .font(.caption).foregroundColor(.secondary)
                Button(T("Сбросить кеинг")) { m.editSelected { var n = MKeying(); n.on = $0.keying?.on ?? false; $0.keying = n } }
            }
        }
    }

    private func colorRow(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MColorAdj, Double>,
                          _ range: ClosedRange<Double>, _ def: Double, pct: Bool, unit: String = "") -> some View {
        let b = Binding<Double>(
            get: { (m.project.clips.first(where: { $0.id == c.id })?.color ?? MColorAdj())[keyPath: kp] },
            set: { v in m.editSelected { var k = $0.color ?? MColorAdj(); k[keyPath: kp] = v; $0.color = k.isActive ? k : nil } })
        let v = b.wrappedValue
        let text = pct ? "\(Int((v * 100).rounded()))%" : String(format: "%.1f", v) + unit
        return row(title) {
            Slider(value: b, in: range)
            Text(text).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { b.wrappedValue = def } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }

    private func cropRow(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MCrop, Double>) -> some View {
        let b = Binding<Double>(
            get: { (m.project.clips.first(where: { $0.id == c.id }).flatMap { m.cropAt($0) } ?? MCrop())[keyPath: kp] },
            set: { v in m.editSelected { m.editCrop(&$0) { $0[keyPath: kp] = v } } })
        return row(title) {
            Slider(value: b, in: 0...0.8)
            Text("\(Int(b.wrappedValue * 100))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true).frame(width: 82, alignment: .trailing).foregroundColor(.secondary).font(.system(size: 11.5, weight: .medium))
            content()
            Spacer(minLength: 0)
        }
    }

    /// Основные цвета титров: имя для ffmpeg, цвет в интерфейсе, подсказка
    private let colors: [(String, Color, String)] = [
        ("white", .white, T("Белый")), ("black", .black, T("Чёрный")), ("gray", .gray, T("Серый")),
        ("red", .red, T("Красный")), ("orange", .orange, T("Оранжевый")), ("yellow", .yellow, T("Жёлтый")),
        ("lime", Color(red: 0.2, green: 0.9, blue: 0.2), T("Салатовый")), ("green", Color(red: 0, green: 0.5, blue: 0), T("Зелёный")),
        ("cyan", .cyan, T("Голубой")), ("blue", .blue, T("Синий")), ("navy", Color(red: 0, green: 0, blue: 0.5), T("Тёмно-синий")),
        ("purple", .purple, T("Фиолетовый")), ("magenta", Color(red: 1, green: 0, blue: 1), T("Пурпурный")),
        ("pink", .pink, T("Розовый")), ("brown", .brown, T("Коричневый")), ("gold", Color(red: 1, green: 0.84, blue: 0), T("Золотой"))]

    private static func color(from name: String) -> Color {
        if name.hasPrefix("0x"), let v = UInt32(name.dropFirst(2), radix: 16) {
            return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
        }
        return .white
    }

    private static func hex(_ c: Color) -> String {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
        return String(format: "0x%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
    }

    /// Раскрытые разделы панели свойств запоминаются между запусками; по умолчанию все свёрнуты
    @AppStorage("montageInspectorOpen") private var openRaw = ""
    private func isOpen(_ key: String) -> Bool { openRaw.split(separator: ",").contains(Substring(key)) }
    private func toggleSection(_ key: String) {
        var parts = openRaw.split(separator: ",").map(String.init)
        if let i = parts.firstIndex(of: key) { parts.remove(at: i) } else { parts.append(key) }
        withAnimation(.easeInOut(duration: 0.22)) { openRaw = parts.joined(separator: ",") }
    }
    private static let sectionSymbols: [String: String] = [
        "text": "textformat", "color": "paintpalette", "crop": "crop", "anim": "diamond",
        "sound": "speaker.wave.2", "transition": "square.on.square", "frame": "aspectratio", "keying": "wand.and.stars", "automask": "person.crop.rectangle"]
    /// Цвета значков разделов — в стиле значков категорий главного меню; один раздел везде одного цвета
    private static let sectionColors: [String: Color] = [
        "text": Color(red: 0.45, green: 0.35, blue: 0.85), "color": Color(red: 0.92, green: 0.35, blue: 0.55),
        "crop": Color(red: 0.96, green: 0.55, blue: 0.10), "anim": Color(red: 0.90, green: 0.25, blue: 0.25),
        "sound": Color(red: 0.25, green: 0.70, blue: 0.40), "transition": Color(red: 0.20, green: 0.65, blue: 0.85),
        "frame": Color(red: 0.04, green: 0.40, blue: 0.95), "keying": Color(red: 0.20, green: 0.72, blue: 0.55),
        "automask": Color(red: 0.55, green: 0.40, blue: 0.85)]
    private func sectionHeader(_ key: String, _ title: String) -> some View {
        let open = isOpen(key)
        let tint = Self.sectionColors[key] ?? Color.gray
        return Button { toggleSection(key) } label: {
            HStack(spacing: 7) {
                Image(systemName: Self.sectionSymbols[key] ?? "square.grid.2x2")
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(LinearGradient(colors: [tint, tint.opacity(0.78)], startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.32), Color.black.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
                    .frame(width: 22)
                Text(title).font(.system(size: 12, weight: .semibold)).tracking(0.1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .foregroundColor(open ? tint : .secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .animation(.spring(response: 0.28, dampingFraction: 0.78), value: open)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(MSectionHeaderStyle(open: open, tint: tint))
        .help(isOpen(key) ? T("Свернуть раздел") : T("Развернуть раздел"))
    }
    @ViewBuilder
    private func collapsible<Content: View>(_ key: String, _ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(key, title)
            if isOpen(key) {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .padding(.leading, 7)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill((Self.sectionColors[key] ?? Color.gray).opacity(0.38)).frame(width: 2).padding(.vertical, 2)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }

    /// Сброс свойств выбранных клипов к исходным (после подтверждения): место на столе, обрезка по файлу, скорость и текст титров не трогаются
    private func confirmResetProps() {
        let cnt = m.selectedClips.count
        let al = NSAlert()
        al.messageText = T("Сбросить свойства?")
        al.informativeText = cnt > 1 ? String(format: T("Все свойства выбранных клипов (%d) вернутся к исходным значениям: цвет, эффекты, размер и положение, анимация, звук, переходы."), cnt)
            : T("Все свойства клипа вернутся к исходным значениям: цвет, эффекты, размер и положение, анимация, звук, переходы.")
        al.alertStyle = .warning
        al.addButton(withTitle: T("Сбросить"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        m.editSelected { c in
            c.volume = 1; c.eqLow = nil; c.eqMid = nil; c.eqHigh = nil; c.normalize = nil; c.gainDB = nil; c.normGain = nil
            c.stab = nil; c.voice = nil; c.fx = nil; c.pan = nil; c.muted = false; c.fadeIn = 0; c.fadeOut = 0
            c.transition = .none; c.transitionDur = nil; c.transitionMask = nil; c.transitionMaskLight = nil
            c.scale = 1; c.pos = 4; c.crop = nil; c.color = nil
            c.keys = nil; c.keyEase = nil; c.animKind = nil; c.pathSpline = nil; c.linearKeys = nil; c.box = nil
            c.blendMode = nil; c.opacity = nil; c.posX = nil; c.posY = nil; c.angle = nil; c.rot = nil; c.flipH = nil; c.flipV = nil
            c.hide = nil; c.keying = nil; c.amask = nil; c.animIn = nil; c.animOut = nil; c.animDur = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // заголовок и кнопки закреплены, прокручивается только содержимое ниже
            VStack(alignment: .leading, spacing: 10) {
            HStack {
                MZoneTitle(title: T("Свойства"), symbol: "slider.horizontal.3")
                Spacer()
                if m.selected != nil {
                    // значками, а не словами: заголовок панели не переносится в узком окне
                    Button { confirmResetProps() } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(MButtonStyle()).controlSize(.small)
                        .foregroundColor(.accentColor)
                        .help(T("Сбросить") + ": " + T("Вернуть все свойства выбранных клипов к исходным значениям"))
                    Button { openRaw = "" } label: { Image(systemName: "rectangle.compress.vertical") }
                        .buttonStyle(MButtonStyle()).controlSize(.small)
                        .foregroundColor(.accentColor)
                        .help(T("Свернуть все") + ": " + T("Свернуть все разделы панели свойств"))
                }
            }
                Divider()
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let c = m.selected {
                        clipControls(c)
                    } else {
                        Text(T("Выберите клип на дорожке, чтобы изменить его свойства.")).foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    private func clipControls(_ c: MClip) -> some View {
        let sel = m.selectedClips
        let single = sel.count <= 1
        if single {
            Text(c.hide != nil ? T("Скрытие области") : c.adj == true ? T("Корректирующий слой") : c.kind == .title ? T("Титр") : c.name).font(.headline).lineLimit(2)
            HStack {
                Text(T("Начало") + " " + mtTime(c.start) + "  ·  " + T("длина") + " " + mtTime(c.duration))
                    .font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 4)
                Toggle(T("Выкл."), isOn: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.off == true },
                                                set: { v in m.editSelected { $0.off = v ? true : nil } }))
                    .toggleStyle(.checkbox).font(.caption)
                    .help(T("Выключить клип: картинка исчезает (на столе клип темнеет), звук не играет. Клип остаётся на месте, его можно включить обратно."))
            }
        } else {
            Text(T("Выбрано клипов") + ": \(sel.count)").font(.headline)
            Text(T("Показаны только общие свойства, правка применяется ко всем выбранным."))
                .font(.caption).foregroundColor(.secondary)
        }
        if single && m.missingPaths.contains(c.path) {
            Label(T("Файл не найден"), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.red)
            Button(T("Найти файл…")) { m.relinkAsk(c.path) }
        }
        if single && c.linkID != nil {
            VStack(alignment: .leading, spacing: 3) {
                Label(T("Связан с") + ":", systemImage: "link").font(.caption).foregroundColor(.red)
                ForEach(m.linkedNames(c.id), id: \.self) { Text($0).font(.caption).foregroundColor(.secondary).lineLimit(1) }
                Button(T("Отвязать")) { m.unlinkSelected() }
            }
        }

        if single, c.adj == true, let hd = c.hide {
            adjDuration(c)
            hideSection(c, hd)
        } else if single, c.adj == true {
            adjDuration(c)
            adjustmentSection(c)
        } else if single, c.plate != nil {
            timingRows(c, sel)
            plateSection(c)
        } else if sel.allSatisfy({ $0.kind == .title }) && !sel.allSatisfy({ $0.adj != true && $0.plate == nil && $0.hide == nil }) {
            // смесь обычных титров, корректирующих слоёв, скрытия области и значков: общее у них только длительность
            timingRows(c, sel)
        } else if sel.allSatisfy({ $0.kind == .title }) {
            if single {
                TextEditor(text: bind(c, \.text)).frame(height: 62)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.2)))
            }
            timingRows(c, sel)
            collapsible("text", T("Текст")) {
            row(T("Шрифт")) {
                Picker("", selection: Binding<String>(
                    get: { m.project.clips.first(where: { $0.id == c.id })?.fontName ?? "" },
                    set: { v in m.editSelected { $0.fontName = v.isEmpty ? nil : v } })) {
                    Text(T("Стандартный")).tag("")
                    ForEach(MFonts.families, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
            row(T("Начертание")) {
                Toggle(isOn: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.bold ?? false },
                                     set: { v in m.editSelected { $0.bold = v ? true : nil } })) {
                    Text("B").bold().frame(width: 16)
                }
                .toggleStyle(.button).help(T("Жирный"))
                Toggle(isOn: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.italic ?? false },
                                     set: { v in m.editSelected { $0.italic = v ? true : nil } })) {
                    Text("I").italic().frame(width: 16)
                }
                .toggleStyle(.button).help(T("Курсив"))
                Toggle(isOn: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.shadow ?? true },
                                     set: { v in m.editSelected { $0.shadow = v ? nil : false } })) {
                    Text(T("Тень")).frame(minWidth: 30)
                }
                .toggleStyle(.button).help(T("Тень под текстом"))
            }
            row(T("Выравнивание")) {
                Picker("", selection: Binding<Int>(
                    get: { m.project.clips.first(where: { $0.id == c.id })?.textAlign ?? 0 },
                    set: { v in m.editSelected { $0.textAlign = v == 0 ? nil : v } })) {
                    Image(systemName: "text.alignleft").tag(0).help(T("По левому краю"))
                    Image(systemName: "text.aligncenter").tag(1).help(T("По центру"))
                    Image(systemName: "text.alignright").tag(2).help(T("По правому краю"))
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help(T("Выравнивание строк, если текст в несколько строк"))
            }
            row(T("Цвет")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<2, id: \.self) { rowIndex in
                        HStack(spacing: 5) {
                            ForEach(Array(colors.enumerated()).filter { $0.offset / 8 == rowIndex }, id: \.element.0) { e in
                                let item = e.element
                                Button { m.editSelected { $0.textColor = item.0 } } label: {
                                    Circle().fill(item.1).frame(width: 17, height: 17)
                                        .overlay(Circle().stroke(c.textColor == item.0 ? Color.accentColor : Color.gray.opacity(0.5),
                                                                 lineWidth: c.textColor == item.0 ? 3 : 1))
                                }
                                .buttonStyle(.plain).help(item.2)
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        ColorPicker(T("Другой цвет"), selection: Binding(
                            get: { Self.color(from: m.project.clips.first(where: { $0.id == c.id })?.textColor ?? c.textColor) },
                            set: { v in m.editSelected { $0.textColor = Self.hex(v) } }), supportsOpacity: false)
                            .labelsHidden()
                        Text(T("Другой цвет")).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            }
            Divider()
            sectionHeader("frame", T("Размер и место"))
            if isOpen("frame") {
                let st = m.titleState(c, local: m.keyLocal(c))
                Button(T("Вернуть настройки")) { if let id = m.selection { m.resetGeometry(id) } }
                    .disabled(!(c.tx != nil || c.ty != nil || c.textPos != 7 || abs(c.textSize - 0.08) > 0.0005 || c.angle != nil || c.keys?.isEmpty == false))
                row(T("Размер")) {
                    Slider(value: Binding(get: { st.size }, set: { v in m.editSelected { m.applyTitleState(&$0, size: v) } }), in: 0.03...0.25)
                    Text("\(Int((st.size * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("По горизонтали")) {
                    Slider(value: Binding(get: { (st.fx - 0.5) * 2 },
                                          set: { v in m.editSelected { m.applyTitleState(&$0, fx: 0.5 + (abs(v) < 0.03 ? 0 : v) / 2) } }), in: -1...1)
                    Text("\(Int(((st.fx - 0.5) * 200).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("По вертикали")) {
                    Slider(value: Binding(get: { (st.fy - 0.5) * 2 },
                                          set: { v in m.editSelected { m.applyTitleState(&$0, fy: 0.5 + (abs(v) < 0.03 ? 0 : v) / 2) } }), in: -1...1)
                    Text("\(Int(((st.fy - 0.5) * 200).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("Поворот")) {
                    Slider(value: Binding(get: { m.angleAt(c) }, set: { v in m.setAngle(c.id, abs(v) < 1.5 ? 0 : v.rounded()) }), in: -180...180)
                    Text("\(Int(m.angleAt(c).rounded()))°").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("Место")) {
                    PosGrid(value: Binding(get: { min(2, Int((st.fx * 2).rounded())) + 3 * min(2, Int((st.fy * 2).rounded())) },
                                           set: { v in m.editSelected { m.applyTitleState(&$0, fx: Double(v % 3) / 2, fy: Double(v / 3) / 2) } }))
                }
            }
            keyframeSection(c)
        }

        if !sel.allSatisfy({ $0.kind == .title }) { timingRows(c, sel) }
        soundSection(c, sel)
        if sel.allSatisfy({ $0.kind == .audio }) { keyframeSection(c) }

        if sel.allSatisfy({ $0.kind == .video || $0.kind == .image }) {
            frameSection(c, sel)
            transitionSection(c, sel)
            colorSection(c, sel)
            imageFxSection(c)
            deformSection(c)
            lightSection(c)
            lookSection(c)
            keyframeSection(c)
            keyingSection(c)
            autoMaskSection(c)
        }
    }

    @ViewBuilder
    private func soundSection(_ c: MClip, _ sel: [MClip]) -> some View {
        if sel.allSatisfy({ ($0.kind == .video && $0.hasAudio) || $0.kind == .audio }) {
            sectionHeader("sound", T("Звук"))
        }
        if isOpen("sound"), sel.allSatisfy({ $0.kind == .video && $0.hasAudio }) {
            row("") { Toggle(T("Без звука"), isOn: bind(c, \.muted)).toggleStyle(.checkbox) }
        }
        if isOpen("sound"), sel.allSatisfy({ ($0.kind == .video && $0.hasAudio) || $0.kind == .audio }) {
            row(T("Громкость")) {
                Slider(value: Binding(get: { min(1, c.volume) }, set: { v in bind(c, \.volume).wrappedValue = v < 0.03 ? 0 : v }), in: 0...1)     // до 100 %: больше движок просмотра не умеет
                Text("\(Int(c.volume * 100))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16, height: 1)
            }
            .disabled(c.animVol)
            row(T("Панорама")) {
                let pb = Binding<Double>(
                    get: { (m.project.clips.first(where: { $0.id == c.id }) ?? c).pan ?? 0 },
                    set: { v in m.editSelected { $0.pan = abs(v) < 0.04 ? nil : v } })
                Slider(value: pb, in: -1...1)
                Text(abs(pb.wrappedValue) < 0.04 ? T("центр") : (pb.wrappedValue < 0 ? "Л" : "П") + " \(Int(abs(pb.wrappedValue) * 100))%")
                    .mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { pb.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }
        }
        if isOpen("sound"), sel.allSatisfy({ ($0.kind == .video && $0.hasAudio) || $0.kind == .audio }) {
            // постобработка звука клипа: нормализация по пику и усиление
            row("") {
                Toggle(T("Нормализация"), isOn: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.normalize == true },
                                                         set: { v in m.editSelected { $0.normalize = v ? true : nil } }))
                    .toggleStyle(.checkbox)
                    .help(T("Если запись перегружена, пик звука клипа опускается до −1 дБ, чтобы громкое не хрипело. Тихий звук не поднимается"))
            }
            row(T("Усиление")) {
                let gb = Binding<Double>(get: { (m.project.clips.first(where: { $0.id == c.id }) ?? c).gainDB ?? 0 },
                                         set: { v in m.editSelected { $0.gainDB = abs(v) < 0.25 ? nil : (v * 2).rounded() / 2 } })
                Slider(value: gb, in: -24...12)    // вверх — с ограничителем на −1 дБ, громкое не хрипит
                Text((abs(gb.wrappedValue) < 0.25 ? "0" : String(format: "%+.1f", gb.wrappedValue)) + " " + T("дБ"))
                    .mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { gb.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }
            .help(T("Усиление записи: вниз — тише, вверх до +12 дБ — громче тихой записи. Выше нуля работает ограничитель: громкие места не хрипят. Громкость — отдельно, её можно менять по ключам."))
            soundRows(c).disabled(sel.contains { $0.kind == .video && $0.muted })
            Button(T("Сбросить звук")) {
                let al = NSAlert()
                al.messageText = T("Сбросить звук?")
                al.informativeText = T("Громкость, панорама, эквалайзер, нормализация, усиление, голос, эффекты и затухания вернутся к исходным значениям.")
                al.alertStyle = .warning
                al.addButton(withTitle: T("Сбросить звук"))
                al.addButton(withTitle: T("Отмена"))
                guard al.runModal() == .alertFirstButtonReturn else { return }
                m.editSelected { c in
                    c.volume = 1; c.eqLow = nil; c.eqMid = nil; c.eqHigh = nil; c.normalize = nil; c.gainDB = nil; c.normGain = nil
                    c.voice = nil; c.fx = nil; c.pan = nil; c.muted = false; c.fadeIn = 0; c.fadeOut = 0
                }
            }
            .disabled(!(sel.contains(where: { $0.muted || abs($0.volume - 1) > 0.001 || $0.pan != nil || $0.eqLow != nil || $0.eqMid != nil || $0.eqHigh != nil || $0.normalize != nil || $0.gainDB != nil || $0.voice != nil || $0.fx != nil || $0.fadeIn > 0 || $0.fadeOut > 0 })))
        }
    }

    @ViewBuilder
    private func frameSection(_ c: MClip, _ sel: [MClip]) -> some View {
            Divider()
            sectionHeader("frame", T("Размер и место"))
            if isOpen("frame") {
            Button(T("Вернуть настройки")) { if let id = m.selection { m.resetGeometry(id) } }
                .disabled(!(c.box != nil || c.crop != nil || c.keys?.isEmpty == false || c.rot != nil || c.flipH != nil || c.flipV != nil || c.angle != nil || c.scale < 0.999 || c.posX != nil ))
            row(T("Наезд / отъезд")) {
                MFrozenMenu(key: mfKey("L4563")) {
                    Button(T("Без эффекта")) { m.kenBurns(-1, amount: 0) }
                    Divider()
                    ForEach([(0, T("Наезд")), (1, T("Отъезд")), (2, T("Панорама вправо")), (3, T("Панорама влево")), (4, T("Панорама вверх")), (5, T("Панорама вниз"))], id: \.0) { item in
                        Menu(item.1) {
                            // наезд и отъезд — до 60 %, панорама — до 50 %
                            let steps: [Int] = item.0 <= 1 ? [15, 30, 45, 60] : [10, 20, 35, 50]
                            let names = [T("Слабо"), T("Средне"), T("Сильно"), T("Очень сильно")]
                            ForEach(0..<4, id: \.self) { i in
                                Button("\(names[i]) (\(steps[i])%)") { m.kenBurns(item.0, amount: Double(steps[i]) / 100) }
                            }
                        }
                    }
                } label: { Text(T("Выбрать…")) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(T("Медленное приближение, отдаление или проезд по кадру на всё время клипа (эффект Кена Бёрнса): особенно хорошо для фото. Ключи можно править дальше; «Вернуть настройки» убирает эффект."))
            }
            row(T("Размер кадра")) {
                // шкала логарифмическая: 100 % (вписан в кадр) посередине, влево до 25 %, вправо до 400 %
                let pos = Binding<Double>(
                    get: { guard let cc = m.project.clips.first(where: { $0.id == c.id }) else { return 0.5 }
                           return 0.5 + log(min(4, max(0.25, m.sizeFactor(cc)))) / (2 * log(4)) },
                    set: { v in
                        var f = pow(4, 2 * v - 1)
                        if abs(f - 1) < 0.04 { f = 1 }
                        m.setSizeFactor(c.id, f)
                    })
                let pct = Int(((m.project.clips.first(where: { $0.id == c.id }).map { m.sizeFactor($0) } ?? 1) * 100).rounded())
                Slider(value: pos, in: 0...1)
                Text("\(pct)%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { m.setSizeFactor(c.id, 1) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Вписать в кадр (100%)"))
            }
            Group {
                offsetRow(c, T("По горизонтали"), horizontal: true)
                offsetRow(c, T("По вертикали"), horizontal: false)
            }
            .disabled(m.centerOffset(c) == nil)
            if c.kind == .video || c.kind == .image {
                row(T("Поворот")) {
                    Slider(value: Binding(get: { m.project.clips.first(where: { $0.id == c.id }).map { m.angleAt($0) } ?? 0 },
                                          set: { v in m.setAngle(c.id, abs(v) < 1.5 ? 0 : v.rounded()) }), in: -180...180)
                    Text("\(Int(m.angleAt(c).rounded()))°").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("Отражение")) {
                    let cc = m.project.clips.first(where: { $0.id == c.id }) ?? c
                    Button { m.flipClip(c.id, horizontal: true) } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                        .buttonStyle(.bordered).foregroundColor(cc.flipH == true ? .accentColor : .primary).help(T("Отразить слева направо"))
                    Button { m.flipClip(c.id, horizontal: false) } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }
                        .buttonStyle(.bordered).foregroundColor(cc.flipV == true ? .accentColor : .primary).help(T("Отразить сверху вниз"))
                    Spacer()
                }
            }
            Group {
                row(T("Место")) {
                    PosGrid(value: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.pos ?? c.pos },
                                           set: { v in m.editSelected { $0.pos = v; $0.posX = nil; $0.posY = nil; $0.box = nil } }))
                }
                Text(T("Клип можно перетащить мышкой прямо в окне просмотра; кнопки выше — готовые места."))
                    .font(.caption).foregroundColor(.secondary)
                Text(T("Уменьшенный клип на верхней дорожке ложится поверх нижних («картинка в картинке»)."))
                    .font(.caption).foregroundColor(.secondary)
            }
            .disabled(!(c.scale < 0.999))
            }
            Divider()
            collapsible("crop", T("Обрезка кадра")) {
            cropRow(c, T("Слева"), \.l)
            cropRow(c, T("Справа"), \.r)
            cropRow(c, T("Сверху"), \.t)
            cropRow(c, T("Снизу"), \.b)
            Button(T("Сбросить")) { m.editSelected { m.resetCrop(&$0) } }
            .disabled(!(c.crop?.isActive == true || m.cropAt(c)?.isActive == true))
            }
    }

    @ViewBuilder
    private func transitionSection(_ c: MClip, _ sel: [MClip]) -> some View {
            Divider()
            sectionHeader("transition", T("Переход"))
            if isOpen("transition") {
            row(T("Тип")) {
                let cur = m.project.clips.first(where: { $0.id == c.id })?.transition ?? c.transition
                MFrozenMenu(key: mfKey("tr\(cur.rawValue)")) {
                    Button(MTransition.none.title) { m.setTransition(.none) }
                    Divider()
                    ForEach(MTransition.groups, id: \.title) { g in
                        Menu(g.title) {
                            ForEach(g.items) { t in
                                Button((t == cur ? "✓ " : "") + t.title) { m.setTransition(t) }
                            }
                        }
                    }
                } label: { Text(cur.title) }
                    .menuStyle(.borderlessButton).fixedSize()
                MTransitionTryButton(m: m, cur: cur)
            }
            if c.transition == .mask {
                let cc = m.project.clips.first(where: { $0.id == c.id }) ?? c
                row(T("Маска")) {
                    Button(T("Выбрать…")) {
                        let p = NSOpenPanel()
                        p.allowedContentTypes = [.image]
                        p.allowsMultipleSelection = false
                        if p.runModal() == .OK, let u = p.url { m.editSelected { $0.transitionMask = u.path } }
                    }
                    Text(cc.transitionMask.map { URL(fileURLWithPath: $0).lastPathComponent } ?? T("Не выбрана"))
                        .font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                }
                row(T("Открывается первым")) {
                    Picker("", selection: Binding(get: { cc.transitionMaskLight == true }, set: { v in m.editSelected { $0.transitionMaskLight = v ? true : nil } })) {
                        Text(T("Тёмное")).tag(false)
                        Text(T("Светлое")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                Text(T("Чёрно-белая картинка: новый клип открывается по её яркости, как по узору — сначала там, где маска темнее (или светлее). Картинка растягивается на весь кадр."))
                    .font(.caption).foregroundColor(.secondary)
            }
            if c.transition != .none {
                row(T("Длительность")) {
                    Slider(value: Binding(get: { m.project.clips.first(where: { $0.id == c.id })?.transitionDur ?? 0.6 },
                                          set: { v in m.setTransitionDur(v) }), in: 0.2...3,
                           onEditingChanged: { editing in editing ? m.beginGesture() : m.endGesture() })
                    Text(String(format: "%.1f", c.transitionDur ?? 0.6)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                Text(T("Переход идёт по нахлёсту с предыдущим клипом — на этой или на другой дорожке (клип начинается поверх другого и тот кончается внутри него). Без нахлёста переход идёт поверх того, что лежит ниже, или поверх чёрного."))
                    .font(.caption).foregroundColor(.secondary)
                if sel.count == 1, let _ = m.abutPrevious(of: c) {
                    row(T("Стык")) {
                        MFrozenMenu(key: mfKey("L4693")) {
                            Button(T("Сдвинуть назад (проект короче)")) { m.makeJunction(c.id, pullBack: true) }
                            Button(T("За счёт запаса предыдущего клипа")) { m.makeJunction(c.id, pullBack: false) }
                        } label: { Text(T("Сделать нахлёст…")) }
                            .menuStyle(.borderlessButton).fixedSize()
                            .help(T("Клип стоит встык с предыдущим: сделать нахлёст на длину перехода. «Сдвинуть назад» — клип и всё правее сдвигаются влево; «За счёт запаса» — предыдущий клип удлиняется, длина проекта не меняется (нужен запас в файле после его конца)."))
                    }
                } else if sel.count == 1, m.overlapWithPrevious(of: c) > 0.05 {
                    Text(T("Нахлёст с предыдущим клипом:") + " " + String(format: "%.1f", m.overlapWithPrevious(of: c)) + " " + T("с") + " — " + T("так задаётся длина перехода"))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            }
    }

    /// Свойства корректирующего слоя: цвет, размытие и виньетка для всего, что лежит под ним
    private func hideSection(_ c: MClip, _ h: MHide) -> some View {
        func set(_ f: @escaping (inout MHide) -> Void) { m.editSelected { var k = $0.hide ?? MHide(); f(&k); $0.hide = k } }
        return VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(T("Рамка в окне просмотра закрывает то, что нужно скрыть: лицо, номер, экран. Двигайте указатель и рамку — между ключами она едет плавно, либо нажмите «Следить» — рамка пойдёт за предметом сама.")).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            row(T("Способ")) {
                Picker("", selection: Binding<Int>(get: { h.mode }, set: { v in set { $0.mode = v } })) {
                    Text(T("Размытие")).tag(0)
                    Text(T("Мозаика")).tag(1)
                }.pickerStyle(.menu).labelsHidden().fixedSize()
            }
            row(T("Форма")) {
                Picker("", selection: Binding<Bool>(get: { h.ellipse }, set: { v in set { $0.ellipse = v } })) {
                    Text(T("Прямоугольник")).tag(false)
                    Text(T("Овал")).tag(true)
                }.pickerStyle(.menu).labelsHidden().fixedSize()
            }
            row(T("Сила")) {
                Slider(value: Binding<Double>(get: { h.mode == 1 ? min(h.power, 2) : min(h.power, 1) }, set: { v in set { $0.power = v } }), in: 0...(h.mode == 1 ? 2 : 1))
                Text("\(Int((h.power * 100).rounded()))%").mNum(10.5).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16)
            }
            row(T("Мягкость")) {
                Slider(value: Binding<Double>(get: { h.feather }, set: { v in set { $0.feather = v } }), in: 0...1)
                Text("\(Int((h.feather * 100).rounded()))%").mNum(10.5).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16)
            }
            HStack {
                Button { m.trackHide(c.id) } label: { Label(T("Следить"), systemImage: "scope") }
                    .help(T("Рамка пойдёт за предметом от указателя до конца слоя. Работает, если ролик под слоем занимает весь кадр."))
                Button(T("Убрать ключи")) { m.clearHideKeys(c.id) }.disabled((c.keys?.count ?? 0) < 2)
            }.fixedSize()
        }
    }

    private func adjustmentSection(_ c: MClip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(T("Действует на всё, что лежит под слоем на нижних дорожках, пока слой стоит на столе."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            colorRow(c, T("Яркость"), \.brightness, -1...1, 0, pct: true)
            colorRow(c, T("Контраст"), \.contrast, 0.2...2, 1, pct: true)
            colorRow(c, T("Цветность"), \.saturation, 0...3, 1, pct: true)
            colorRow(c, T("Гамма"), \.gamma, 0.5...2, 1, pct: false)
            colorRow(c, T("Оттенок"), \.hue, -180...180, 0, pct: false, unit: "°")
            colorRow(c, T("Теплота"), \.warmth, -1...1, 0, pct: true)
            colorRow(c, T("Резкость"), \.sharpness, 0...2, 0, pct: false)
            colorRow(c, T("Размытие"), \.blur, 0...20, 0, pct: false)
            colorRow(c, T("Мозаика"), \.mosaic, 0...1, 0, pct: true)
            row(T("Виньетка")) {
                let b = Binding<Double>(get: { m.project.clips.first(where: { $0.id == c.id })?.vignette ?? 0 },
                                        set: { v in m.editSelected { $0.vignette = v < 0.01 ? nil : v } })
                Slider(value: b, in: 0...1)
                Text("\(Int((b.wrappedValue * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { b.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }
            Button { MGradeWindow.shared.show(m) } label: { Label(T("Цветокоррекция…"), systemImage: "circle.lefthalf.filled") }
                .buttonStyle(MButtonStyle())
            Button(T("Сбросить цвет")) { m.editSelected { $0.color = nil; $0.vignette = nil } }
            .disabled(!(c.color?.isActive == true || c.vignette != nil))
        }
    }

    @ViewBuilder
    private func colorSection(_ c: MClip, _ sel: [MClip]) -> some View {
            Divider()
            collapsible("color", T("Цвет и изображение")) {
            if c.kind == .video || c.kind == .image {
                row(T("Наложение")) {
                    Picker("", selection: Binding<String>(get: { m.project.clips.first(where: { $0.id == c.id })?.blendMode ?? "" },
                                                          set: { v in m.editSelected { $0.blendMode = v.isEmpty ? nil : v } })) {
                        Text(T("Обычное")).tag("")
                        Divider()
                        ForEach(MBlend.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .help((MBlend(rawValue: c.blendMode ?? "")?.help) ?? T("Как слой ложится на всё, что под ним: обычно (по прозрачности) или смешиванием цветов — умножение, экран, перекрытие и другие. Видно, когда под клипом на нижней дорожке что-то лежит."))
                }
            }
            row(T("Прозрачность")) {
                let b = Binding<Double>(get: { 1 - (m.project.clips.first(where: { $0.id == c.id })?.opacity ?? 1) },
                                        set: { v in m.editSelected { $0.opacity = v < 0.01 ? nil : 1 - v } })
                Slider(value: b, in: 0...1)
                Text("\(Int((b.wrappedValue * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { b.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }.disabled(c.animOpa)
            colorRow(c, T("Яркость"), \.brightness, -1...1, 0, pct: true).disabled(c.animBri)
            colorRow(c, T("Контраст"), \.contrast, 0.2...2, 1, pct: true).disabled(c.animCon)
            colorRow(c, T("Цветность"), \.saturation, 0...3, 1, pct: true).disabled(c.animSat)
            colorRow(c, T("Гамма"), \.gamma, 0.5...2, 1, pct: false).disabled(c.animGam)
            colorRow(c, T("Оттенок"), \.hue, -180...180, 0, pct: false, unit: "°").disabled(c.animHue)
            colorRow(c, T("Теплота"), \.warmth, -1...1, 0, pct: true).disabled(c.animWarm)
            colorRow(c, T("Резкость"), \.sharpness, 0...2, 0, pct: false).disabled(c.animSharp)
            colorRow(c, T("Размытие"), \.blur, 0...20, 0, pct: false).disabled(c.animBlur)
            colorRow(c, T("Мозаика"), \.mosaic, 0...1, 0, pct: true)
            Button { MGradeWindow.shared.show(m) } label: { Label(T("Цветокоррекция…"), systemImage: "circle.lefthalf.filled") }
                .buttonStyle(MButtonStyle())
                .help(T("Отдельное окно: цветовые колёса, кривые, таблица цвета (LUT), осциллограф и вектороскоп"))
            Button { m.startMatchColorPick() } label: { Label(T("Подобрать по образцу…"), systemImage: "eyedropper") }
                .buttonStyle(MButtonStyle()).disabled(!m.canMatchColor)
                .help(T("Нажмите и щёлкните по клипу на столе — он станет образцом. Выбранные клипы подгоняются под его цвет по яркости, контрасту, цветности и теплоте (кадр образца — в точке щелчка). Прежние яркость, контраст, цветность, теплота и тон выбранных клипов заменяются."))
            HStack(spacing: 8) {
                Button { m.autoColor(whiteBalanceOnly: false) } label: { Label(T("Автоцвет"), systemImage: "wand.and.stars") }
                    .buttonStyle(MButtonStyle()).disabled(!m.canMatchColor || m.busyText != nil)
                    .help(T("По кадру на маркере (или из середины клипа) сами подбираются яркость, контраст, цветность, теплота и тон. Результат можно поправить ползунками."))
                Button { m.autoColor(whiteBalanceOnly: true) } label: { Label(T("Баланс белого"), systemImage: "circle.lefthalf.striped.horizontal") }
                    .buttonStyle(MButtonStyle()).disabled(!m.canMatchColor || m.busyText != nil)
                    .help(T("Убирает цветной оттенок кадра: подбирает только теплоту и тон, чтобы нейтральные места стали серыми. Остальной цвет не меняется."))
            }
            Button(T("Сбросить цвет")) { m.editSelected { $0.color = nil } }
            .disabled(!(c.color?.isActive == true))
            }
    }

    /// Деформация кадра
    @ViewBuilder
    private func deformSection(_ c: MClip) -> some View {
        Divider()
        collapsible("deform", T("Деформация")) {
            colorRow(c, T("Выпуклость"), \.bulge, -1...1, 0, pct: true)
                .help(T("Плюс — центр кадра выпячивается, минус — сжимается (сферизация и сжатие)."))
            colorRow(c, T("Рыбий глаз"), \.fisheye, 0...1, 0, pct: true)
            colorRow(c, T("Закручивание"), \.twirl, -1...1, 0, pct: true)
            colorRow(c, T("Рябь"), \.ripple, 0...1, 0, pct: true)
                .help(T("Круги, расходящиеся от центра, как по воде. Движутся во времени."))
            colorRow(c, T("Волна"), \.wave, 0...1, 0, pct: true)
                .help(T("Волнистое искажение кадра, движется во времени."))
            colorRow(c, T("Перспектива по горизонтали"), \.keyH, -1...1, 0, pct: true)
                .help(T("Наклон кадра как трапеция: левый или правый край ближе. Привязать четыре угла по отдельности пока нельзя."))
            colorRow(c, T("Перспектива по вертикали"), \.keyV, -1...1, 0, pct: true)
            colorRow(c, T("Калейдоскоп"), \.kaleido, 0...1, 0, pct: true)
                .help(T("Кадр складывается секторами: чем больше значение, тем больше секторов (от 3 до 12)."))
            row(T("Зеркало")) {
                Picker("", selection: Binding(get: { (m.project.clips.first(where: { $0.id == c.id })?.color ?? MColorAdj()).mirrorMode },
                                              set: { v in m.editSelected { var k = $0.color ?? MColorAdj(); k.mirrorMode = v; $0.color = k.isActive ? k : nil } })) {
                    Text(T("Нет")).tag(0)
                    Text(T("Левая половина")).tag(1)
                    Text(T("Правая половина")).tag(2)
                    Text(T("Верхняя половина")).tag(3)
                    Text(T("Нижняя половина")).tag(4)
                }
                .labelsHidden()
            }
            row(T("Полярные координаты")) {
                Toggle("", isOn: Binding(get: { (m.project.clips.first(where: { $0.id == c.id })?.color ?? MColorAdj()).polar },
                                         set: { v in m.editSelected { var k = $0.color ?? MColorAdj(); k.polar = v; $0.color = k.isActive ? k : nil } }))
                    .labelsHidden()
                Spacer()
            }
            Button(T("Сбросить деформацию")) {
                m.editSelected { var k = $0.color ?? MColorAdj()
                    k.bulge = 0; k.fisheye = 0; k.twirl = 0; k.ripple = 0; k.wave = 0; k.keyH = 0; k.keyV = 0; k.kaleido = 0; k.mirrorMode = 0; k.polar = false
                    $0.color = k.isActive ? k : nil }
            }
            .disabled(!(c.color?.hasGeo == true))
        }
    }

    /// Свет, блики и вспышки
    @ViewBuilder
    private func lightSection(_ c: MClip) -> some View {
        Divider()
        collapsible("light", T("Свет и вспышки")) {
            colorRow(c, T("Рассеивание"), \.bloom, 0...1, 0, pct: true)
                .help(T("Мягкий широкий ореол вокруг светлых мест (блум). Шире и слабее, чем «Свечение»."))
            colorRow(c, T("Анаморфные блики"), \.anamorphic, 0...1, 0, pct: true)
                .help(T("Голубоватые горизонтальные полосы от ярких мест, как у анаморфного объектива."))
            colorRow(c, T("Лучи света"), \.rays, 0...1, 0, pct: true)
                .help(T("Яркие места тянутся лучами к точке над центром кадра."))
            colorRow(c, T("Блики объектива"), \.flare, 0...1, 0, pct: true)
                .help(T("Источник света в левом верхнем углу и цепочка бликов через кадр."))
            colorRow(c, T("Неон"), \.neon, 0...1, 0, pct: true)
                .help(T("Контуры предметов светятся своим цветом."))
            colorRow(c, T("Вспышки"), \.flash, 0...1, 0, pct: true)
                .help(T("Короткие вспышки яркости через равные промежутки."))
            colorRow(c, T("Интервал вспышек"), \.flashEvery, 0.2...4, 1, pct: false, unit: " " + T("с"))
                .disabled((c.color?.flash ?? 0) <= 0.01)
            colorRow(c, T("Стробоскоп"), \.strobe, 0...1, 0, pct: true)
                .help(T("Кадр быстро мигает чёрным. Чем больше значение, тем чаще."))
            Button(T("Сбросить свет")) {
                m.editSelected { var k = $0.color ?? MColorAdj()
                    k.bloom = 0; k.anamorphic = 0; k.rays = 0; k.flare = 0; k.neon = 0; k.flash = 0; k.flashEvery = 1; k.strobe = 0
                    $0.color = k.isActive ? k : nil }
            }
            .disabled(!(c.color?.hasLight == true || c.color?.hasTiming == true))
        }
    }

    /// Готовые стили: VHS, кинескоп, рисунок, мультфильм, приборы ночного видения и тепловизор
    @ViewBuilder
    private func lookSection(_ c: MClip) -> some View {
        Divider()
        collapsible("look", T("Стиль и помехи")) {
            let cur = MLook(rawValue: (m.project.clips.first(where: { $0.id == c.id })?.color ?? MColorAdj()).look) ?? .none
            row(T("Стиль")) {
                MFrozenMenu(key: mfKey("lk\(cur.rawValue)")) {
                    Button(MLook.none.title) { setLook(c.id, .none) }
                    Divider()
                    ForEach(MLook.groups, id: \.title) { g in
                        Menu(g.title) {
                            ForEach(g.items) { l in
                                Button((l == cur ? "✓ " : "") + l.title) { setLook(c.id, l) }
                            }
                        }
                    }
                } label: { Text(cur.title) }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            Group {
                colorRow(c, T("Сила"), \.lookAmount, 0...1, 1, pct: true)
                    .help(T("Насколько стиль перекрывает исходный кадр: 100 % — полностью, меньше — смешивается с оригиналом."))
            }
            .disabled(cur == .none)
        }
    }

    private func setLook(_ id: UUID, _ l: MLook) {
        m.editSelected { var k = $0.color ?? MColorAdj(); k.look = l.rawValue; if l == .none { k.lookAmount = 1 }; $0.color = k.isActive ? k : nil }
    }

    @ViewBuilder
    private func imageFxSection(_ c: MClip) -> some View {
        Divider()
        collapsible("imgfx", T("Шум, плёнка и объектив")) {
            if c.kind == .video {
                colorRow(c, T("Шум по кадру"), \.denoiseS, 0...1, 0, pct: true)
                    .help(T("Сглаживает зернистый шум внутри кадра (тёмные сцены, высокий ISO). Сильное значение размывает мелкие детали."))
                colorRow(c, T("Шум по времени"), \.denoiseT, 0...1, 0, pct: true)
                    .help(T("Убирает шум, сравнивая соседние кадры: на неподвижных местах чище всего, у быстро движущегося может оставлять лёгкий шлейф."))
                colorRow(c, T("Мерцание"), \.deflicker, 0...1, 0, pct: true)
                    .help(T("Выравнивает скачки яркости от кадра к кадру: мерцание ламп, таймлапс. Чем больше, тем сильнее усреднение."))
            }
            colorRow(c, T("Искажение"), \.lensK1, -1...1, 0, pct: true)
                .help(T("Исправляет искажение объектива: минус — выпрямляет «бочку» широкоугольника, плюс — «подушку». Кадр при этом немного увеличивается или обрезается по краям."))
            colorRow(c, T("Края объектива"), \.lensK2, -1...1, 0, pct: true)
                .help(T("То же искажение, но сильнее у краёв кадра: для экшн-камер и очень широких объективов."))
            colorRow(c, T("Зерно"), \.grain, 0...1, 0, pct: true)
                .help(T("Плёночное зерно, оно меняется от кадра к кадру."))
            colorRow(c, T("Свечение"), \.glow, 0...1, 0, pct: true)
                .help(T("Светлые места мягко светятся (глоу)."))
            colorRow(c, T("Гало"), \.halation, 0...1, 0, pct: true)
                .help(T("Красно-оранжевое свечение вокруг светов, как на киноплёнке."))
            Button(T("Сбросить шум и плёнку")) {
                m.editSelected { var k = $0.color ?? MColorAdj()
                    k.denoiseS = 0; k.denoiseT = 0; k.deflicker = 0; k.lensK1 = 0; k.lensK2 = 0; k.grain = 0; k.glow = 0; k.halation = 0
                    $0.color = k.isActive ? k : nil }
            }
            .disabled(!(c.color?.hasFx == true))
        }
    }
}

// MARK: - Вывод в файл

struct MontageExportSheet: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var s: MontageExportSettings
    let close: () -> Void
    private var hardwareAvailable: Bool { ToolsManager.shared.tools?.has(encoder: "h264_videotoolbox") == true && [.mp4, .mov, .mkv].contains(s.format) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("Вывод в файл")).font(.headline)
            Text(T("Те же форматы и готовые настройки, что в конвертере видео.")).font(.caption).foregroundColor(.secondary)
            Group {
                OptionRow(L("pre.title"), alignment: .center) { PresetBar(presets: s.presets) }
                if m.hasMarks {
                    OptionRow(T("Отрезок")) {
                        Toggle(T("Только между отметками") + " " + mtTime(m.exportRange.from) + " — " + mtTime(m.exportRange.to), isOn: $s.useRange).toggleStyle(.checkbox)
                    }
                }
                OptionRow(T("Громкость")) {
                    Toggle(T("Выровнять до") + " " + String(format: "%.0f", s.loudTarget) + " LUFS", isOn: $s.loudness).toggleStyle(.checkbox)
                        .help(T("Стандарт громкости для видео и подкастов (−16 — ролики и подкасты, −14 — YouTube и музыка): звук не будет тише или громче других роликов"))
                }
                if !m.subtitleClips.isEmpty {
                    OptionRow(T("Субтитры")) {
                        Toggle(T("Вшить в картинку"), isOn: $s.burnSubs).toggleStyle(.checkbox)
                            .help(T("Выключено: в картинке субтитров нет, а рядом с роликом сохраняется файл .srt"))
                    }
                }
                OptionRow(T("Библиотека")) {
                    Toggle(T("Добавлять собранное в библиотеку"), isOn: $s.addToLibrary).toggleStyle(.checkbox)
                }
                OptionRow(L("vid.sound")) {
                    Picker("", selection: $s.sound) {
                        ForEach(SoundMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .disabled(!s.format.hasAudio)
                }
                if s.soundOnly {
                    OptionRow(L("common.format")) {
                        Picker("", selection: $s.audioFormat) {
                            ForEach(AudioFormat.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    OptionRow(L("common.quality")) {
                        if s.audioFormat.isLossy {
                            Picker("", selection: $s.audioKbps) {
                                ForEach([128, 192, 256, 320], id: \.self) { Text(LF("aud.kbps", String($0))).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        } else {
                            Text(L("aud.lossless")).foregroundColor(.secondary)
                        }
                    }
                } else {
                    OptionRow(L("common.format")) {
                        Picker("", selection: $s.format) {
                            ForEach(VideoFormat.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    OptionRow("") { HintText(s.format.hint) }
                    if s.format.usesCodecChoice {
                        OptionRow(L("vid.codec")) {
                            Picker("", selection: $s.codec) {
                                ForEach(Codec.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                    }
                    OptionRow(L("common.quality")) {
                        Picker("", selection: $s.quality) {
                            ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    if s.format != .gif {
                        OptionRow(L("vid.bitrate")) {
                            HStack(spacing: 8) {
                                Toggle(L("vid.bitrate.on"), isOn: $s.customBitrate).toggleStyle(.checkbox).fixedSize()
                                if s.customBitrate {
                                    TextField("8", text: $s.bitrateMbps).textFieldStyle(MFieldStyle()).frame(width: 60)
                                    Text(L("vid.bitrate.unit")).foregroundColor(.secondary)
                                }
                            }
                        }
                        if s.customBitrate {
                            OptionRow("") {
                                if let v = s.bitrateValue {
                                    let mb = (v * 1000 + 160) * 60 / 8 / 1000
                                    HintText(LF("vid.bitrate.hint", String(format: "%.0f", mb)))
                                } else {
                                    Text(L("vid.bitrate.bad")).font(.caption).foregroundColor(.red)
                                }
                            }
                        }
                    }
                    OptionRow(T("Скорость")) {
                        Picker("", selection: $s.speed) {
                            ForEach(MSpeed.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .disabled(s.hardware && hardwareAvailable)
                    }
                    if hardwareAvailable {
                        OptionRow("") {
                            Toggle(T("Аппаратное ускорение (видеокарта Мака)"), isOn: $s.hardware).toggleStyle(.checkbox)
                                .help(T("Чтение и кодирование видео силами видеокарты: в несколько раз быстрее, файл при том же качестве крупнее. Работает для MP4, MOV и MKV (H.264, HEVC)."))
                        }
                    }
                    OptionRow(L("vid.resize")) {
                        Picker("", selection: $s.size) {
                            ForEach(VideoSize.allCases.filter { $0 != .custom }) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().fixedSize().disabled(s.format == .gif)
                    }
                }
            }
            .disabled(m.exporting != nil)
            Divider()
            if m.exporting == nil, let est = m.exportEstimate(s, hardware: hardwareAvailable) {
                Text(T("Прогноз:") + " " + est).font(.caption).foregroundColor(.secondary)
                    .help(T("Грубая оценка размера по настройкам вывода: он зависит от картинки. Во время вывода прогноз уточняется и показывается оставшееся время."))
            }
            if let p = m.exporting {
                HStack {
                    ProgressView(value: p).frame(maxWidth: .infinity)
                    Text("\(Int(p * 100))%").monospacedDigit()
                    Button(T("Остановить")) { m.cancelWork() }
                }
                if let info = m.exportInfo {
                    Text(info).font(.callout).monospacedDigit()
                }
            } else if let r = m.exportResult {
                HStack {
                    Text(r).lineLimit(2)
                    Spacer()
                    if let u = m.exportedURL {
                        Button(T("Показать в Finder")) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                    }
                }
            }
            HStack {
                Spacer()
                Button(T("Закрыть")) { close() }.keyboardShortcut(.cancelAction)
                Button(T("Сохранить как…")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(m.exporting != nil || ToolsManager.shared.tools == nil)
            }
        }
        .padding(20)
        .frame(width: 680)
        .onAppear { m.exportSheetOpen = true }
        .onDisappear { m.exportSheetOpen = false }
    }

    private func save() {
        let p = NSSavePanel()
        if let t = UTType(filenameExtension: s.ext) { p.allowedContentTypes = [t] }
        p.nameFieldStringValue = T("Монтаж") + "." + s.ext
        p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard p.runModal() == .OK, let u = p.url else { return }
        m.export(s, to: u)
        if m.exporting != nil { close() }          // вывод пошёл в фоне: окно закрываем, ход виден слева внизу
    }
}


// MARK: - Компоненты

/// Компонент монтажа — ffmpeg (как в конвертере): состояние, обновление, повторная загрузка; плюс то, что нужно монтажу
struct MontageComponentsSheet: View {
    let close: () -> Void
    @ObservedObject var tm = ToolsManager.shared

    private func caps() -> [(String, Bool)] {
        guard let t = tm.tools else { return [] }
        return [(T("Титры (drawtext)"), t.filters.contains(" drawtext ")),
                (T("HDR → SDR (zscale, tonemap)"), t.hasToneMapping),
                (T("Плавное движение и поворот (perspective)"), t.filters.contains(" perspective ")),
                (T("Аппаратное кодирование H.264 (VideoToolbox)"), t.has(encoder: "h264_videotoolbox")),
                (T("Аппаратное кодирование HEVC (VideoToolbox)"), t.has(encoder: "hevc_videotoolbox")),
                (T("Кодек H.264 (libx264)"), t.has(encoder: "libx264")),
                (T("Кодек HEVC (libx265)"), t.has(encoder: "libx265"))]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("Компоненты")).font(.headline)
            ToolsBanner()
            DCComponentsView(ffmpegOnly: true).frame(height: 150)
            if !caps().isEmpty {
                Divider()
                Text(T("Что нужно монтажу")).font(.subheadline.bold())
                ForEach(caps(), id: \.0) { c in
                    HStack(spacing: 8) {
                        Image(systemName: c.1 ? "checkmark.circle.fill" : "minus.circle").foregroundColor(c.1 ? .green : .secondary)
                        Text(c.0).font(.callout)
                    }
                }
                Text(T("Чего нет в сборке, того монтаж не использует или сообщит при выводе. Обновление ffmpeg обычно добавляет недостающее."))
                    .font(.caption).foregroundColor(.secondary)
            }
            HStack { Spacer(); Button(T("Закрыть")) { close() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { tm.checkUpdates() }
    }
}


/// Что записано в ключе: маленькие значки над ромбиком ключа на линии клипа
func mKeyBadges(_ c: MClip, _ k: MKey) -> [(symbol: String, name: String)] {
    var r: [(symbol: String, name: String)] = []
    if c.kind == .title {
        r.append(("arrow.up.and.down.and.arrow.left.and.right", T("Место")))
        if k.ang != nil { r.append(("rotate.right", T("Поворот"))) }
        if k.tsize != nil { r.append(("textformat.size", T("Размер текста"))) }
        return r
    }
    if c.kind == .video || c.kind == .image {
        r.append(("arrow.up.left.and.arrow.down.right", T("Размер и место")))
        if k.ang != nil { r.append(("rotate.right", T("Поворот"))) }
        if k.crop != nil { r.append(("crop", T("Обрезка"))) }
        if k.opa != nil { r.append(("circle.lefthalf.filled", T("Прозрачность"))) }
        if k.bri != nil || k.con != nil || k.sat != nil || k.gam != nil || k.hue != nil || k.warm != nil || k.sharp != nil || k.blur != nil {
            r.append(("slider.horizontal.3", T("Настройки видео")))
        }
    }
    if k.vol != nil { r.append(("speaker.wave.2.fill", T("Громкость"))) }
    if k.eqL != nil || k.eqM != nil || k.eqH != nil { r.append(("waveform", T("Эквалайзер"))) }
    return r
}


/// Пока идёт запись голоса: красная метка со временем и кнопкой «стоп» (сама запись включается в меню «Звук»)
struct MontageRecordControl: View {
    @ObservedObject var m: MontageModel
    @ObservedObject private var rec = MontageRecorder.shared

    var body: some View {
        Group {
            if rec.state != .idle {
                Button { rec.stop() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "stop.circle.fill").foregroundColor(.red)
                        Text(label).mNum(11).lineLimit(1).fixedSize()
                    }
                }
                .help(T("Остановить запись"))
            }
        }
        .onChange(of: rec.message) { t in if let t = t { m.message = t } }
    }

    private var label: String {
        switch rec.state {
        case .idle: return ""
        case .preparing(let k, let n): return T("Подготовка") + " \(k)/\(n)"
        case .waiting: return "…"
        case .recording: return mtTime(rec.elapsed)
        }
    }
}

/// Индикатор уровня звука (примерный, по форме звука файлов): дорожка или весь проект
final class MLevelHold { var v: Float = 0 }

struct MLevelBar: View {
    let m: MontageModel
    var track: Int? = nil
    var vertical = true
    @State private var hold = MLevelHold()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12)) { ctx in
            let playing = m.playerURL != nil && m.isPlaying && m.rendering == nil
            let now = playing ? m.estimatedPlayhead(ctx.date) : m.playhead
            // в новом движке — настоящий уровень того, что звучит (после громкости, эквалайзера, дакинга); иначе — по форме волны
            let eng = playing && m.engineActive && m.playerURL == MEngine.liveURL && MEngineMeter.live
            let raw: Float = !playing ? 0 : eng
                ? (track.map { MEngineMeter.trackLevel($0, at: now) } ?? min(1, MEngineMeter.master(at: now) * Float(m.master)))
                : (track.map { m.trackLevel($0, at: now) } ?? m.masterLevel(at: now))
            let level = decayed(raw)
            let db = 20 * log10(max(level, 0.0001))
            let f = CGFloat(min(1, max(0, (db + 48) / 48)))
            GeometryReader { g in
                let len = vertical ? g.size.height : g.size.width
                ZStack(alignment: vertical ? .bottom : .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.10))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [.green, .green, .yellow, .red], startPoint: vertical ? .bottom : .leading, endPoint: vertical ? .top : .trailing))
                        .frame(width: vertical ? g.size.width : len * f, height: vertical ? len * f : g.size.height)
                }
            }
        }
    }

    private func decayed(_ raw: Float) -> Float {
        hold.v = max(raw, hold.v * 0.8)
        return hold.v
    }
}

/// Общая громкость проекта и индикатор: слева от «Исходник»
struct MMasterControl: View {
    @ObservedObject var m: MontageModel
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: m.master < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill").foregroundColor(.secondary)
                .onTapGesture { m.setMaster(m.master < 0.01 ? 1 : 0) }
            Slider(value: Binding(get: { m.master }, set: { m.setMaster($0) }), in: 0...1).frame(minWidth: 50, maxWidth: 90)
            Text("\(Int(m.master * 100))%").mNum(10.5).foregroundColor(.secondary).lineLimit(1).fixedSize().frame(width: 36, alignment: .trailing)
            MLevelBar(m: m, track: nil, vertical: false).frame(minWidth: 30, maxWidth: 70).frame(height: 8)
        }
        .help(T("Общая громкость проекта и уровень звука (примерный). В просмотре меняется сразу, в готовый файл попадает при выводе."))
    }
}


/// Хранит обработчик колеса мыши стола, чтобы его можно было снять
final class MWheelMonitor { var token: Any? }


/// «0,5×», «1×», «1,5×», «2×»
func mSpeedText(_ s: Double) -> String {
    let v = (s * 10).rounded() / 10
    return (v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")) + "×"
}

/// Ручка шторки «до и после» в окне просмотра: узкая полоса по линии шторки и кружок посередине; шторку можно тянуть мышью, в том числе во время проигрывания
struct MSplitDrag: View {
    @ObservedObject var m: MontageModel
    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            let x = w * CGFloat(m.splitCompare ?? 0.5)
            ZStack {
                Circle().fill(Color.white).frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundColor(.black.opacity(0.7)))
                    .position(x: x, y: g.size.height / 2).allowsHitTesting(false)
                Color.clear.frame(width: 22, height: g.size.height).contentShape(Rectangle())
                    .position(x: x, y: g.size.height / 2)
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("mSplitFrame")).onChanged { v in
                        m.splitCompare = Double(min(max(v.location.x / w, 0.02), 0.98))
                    })
            }
            .frame(width: g.size.width, height: g.size.height)
            .coordinateSpace(name: "mSplitFrame")
        }
    }
}

/// Шторка «до и после» поверх кадра: слева без цветокоррекции и эффектов, справа как есть; тянется за ручку
struct MSplitHandle: View {
    @ObservedObject var m: MontageModel
    let at: Double
    var body: some View {
        GeometryReader { g in
            let x = g.size.width * CGFloat(at)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.white).frame(width: 2, height: g.size.height)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .offset(x: x - 1).allowsHitTesting(false)
                Text(T("До")).font(.caption2.weight(.semibold)).foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.black.opacity(0.55)))
                    .offset(x: max(4, x - 34), y: 6).allowsHitTesting(false)
                Text(T("После")).font(.caption2.weight(.semibold)).foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.black.opacity(0.55)))
                    .offset(x: min(g.size.width - 52, x + 6), y: 6).allowsHitTesting(false)
                // шторка не тянется: кадр делится пополам, этого достаточно, чтобы сравнить
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .coordinateSpace(name: "mSplit")
        }
    }
}


/// Примерка переходов: список, где наведение сразу показывает стык с переходом в просмотре, щелчок — ставит
struct MTransitionTryButton: View {
    @ObservedObject var m: MontageModel
    let cur: MTransition
    @State private var open = false
    var body: some View {
        Button { open = true } label: { Image(systemName: "eye") }
            .buttonStyle(.borderless)
            .help(T("Примерить переход: наведите на название — стык сразу повторяется в просмотре с этим переходом; щелчок — поставить"))
            .disabled(!m.engineActive || m.selectedIDs.count != 1)
            .popover(isPresented: $open, arrowEdge: .leading) {
                MTransitionPicker(m: m, cur: cur) { open = false }
            }
            .onChange(of: open) { v in if !v { m.endTransitionPreview() } }
    }
}

struct MTransitionPicker: View {
    let m: MontageModel
    let cur: MTransition
    let close: () -> Void
    @State private var hover: MTransition?
    @State private var work: DispatchWorkItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(T("Наведите — стык повторяется в просмотре с этим переходом. Щелчок — поставить."))
                    .font(.caption).foregroundColor(.secondary)
                tile(.none)
                ForEach(MTransition.groups, id: \.title) { g in
                    Text(g.title).font(.caption.bold()).padding(.top, 2)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 4)], alignment: .leading, spacing: 4) {
                        ForEach(g.items) { t in tile(t) }
                    }
                }
            }
            .padding(10)
        }
        .frame(width: 430, height: 440)
        .onDisappear { work?.cancel(); m.endTransitionPreview() }
    }

    private func tile(_ t: MTransition) -> some View {
        Text((t == cur ? "✓ " : "") + t.title)
            .font(.system(size: 11)).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(hover == t ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
            .onHover { inside in
                work?.cancel()
                if inside {
                    hover = t
                    let w = DispatchWorkItem { m.previewTransition(t) }
                    work = w
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
                } else if hover == t { hover = nil }
            }
            .onTapGesture { work?.cancel(); m.applyTriedTransition(t); close() }
    }
}


/// Минимальная ширина окна по содержимому: при сужении окно не режет панели, а упирается в этот предел
struct MWindowMinWidth: NSViewRepresentable {
    let width: CGFloat
    let height: CGFloat
    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            let need = NSSize(width: ceil(width), height: max(height, w.contentMinSize.height))
            if w.contentMinSize != need { w.contentMinSize = need }
            if let cv = w.contentView, cv.frame.width < need.width - 0.5 {
                var f = w.frame
                f.size.width += need.width - cv.frame.width
                w.setFrame(f, display: true, animate: false)
            }
        }
    }
}


/// Кнопка-плитка со скобкой (начало и конец диапазона), в том же стиле, что MIconTile
struct MBracketTile: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .bold, design: .rounded)).foregroundColor(.white)
            .frame(width: 18, height: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [MTint.sky.color, MTint.sky.color.opacity(0.78)], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.32), Color.black.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
    }
}
