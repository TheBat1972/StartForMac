import SwiftUI
import Combine
import AppKit

/// Каталог материала внутри «Монтажа»: помощник разбирает все ролики и фото библиотеки (что в кадре, план, люди, предметы,
/// настроение, качество, лучший кадр); разобранное хранится, пока каталог не очищен, и повторный запуск берёт только новое.
/// Строки каталога можно тянуть на стол и класть двойным щелчком, как файлы библиотеки.
struct MontageCatalogView: View {
    @ObservedObject var m: MontageModel

    var body: some View {
        VRPanel(m: VRModel.montage, montage: m, libraryRev: m.project.media.reduce(m.project.media.count) { $0 &+ $1.path.hashValue })
            // привязка к проекту меняет состояние модели: делаем это после отрисовки, а не во время неё, иначе первое открытие остаётся пустым
            .onAppear { DispatchQueue.main.async { VRModel.montage.bindProject(m, id: m.project.reviewID) } }
            .onReceive(m.$project.map { $0.reviewID }.removeDuplicates().dropFirst()) { id in DispatchQueue.main.async { VRModel.montage.bindProject(m, id: id) } }
    }
}

final class MontageCatalogController: NSObject, NSWindowDelegate {
    static let shared = MontageCatalogController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: min(720, vf.height - 60)),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 560, height: 460)
            w.hidesOnDeactivate = false
            w.contentView = NSHostingView(rootView: LangRefresh { MontageCatalogView(m: MontageModel.shared) }.mToolStyle())
            w.delegate = self
            if !MWindowPlace.apply(w, "MontageCatalog") {
                w.setFrameTopLeftPoint(NSPoint(x: vf.maxX - w.frame.width - 12, y: vf.maxY - 12))
            }
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Каталог материала")
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if ToolsManager.shared.tools == nil { ToolsManager.shared.prepare() }
    }

    func windowWillClose(_ notification: Notification) {
        VRModel.montage.stop()
        VRModel.montage.player.pause()
    }

    @objc private func languageChanged() { window?.title = T("Каталог материала") }
}
