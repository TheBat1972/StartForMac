import Cocoa

/// Расширение «Поделиться»: берёт выбранные видео, звук и картинки и передаёт их «Пуску» ссылкой startformac://convert или startformac://review.
/// Два расширения (конвертор и разбор ИИ) собираются из одного кода; какое из них запущено, видно по идентификатору пакета.
@objc(ShareViewController)
final class ShareViewController: NSViewController {
    override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1)) }

    override func viewDidAppear() {
        super.viewDidAppear()
        collect()
    }

    private func collect() {
        let host = (Bundle.main.bundleIdentifier ?? "").hasSuffix("ShareReview") ? "review" : "convert"
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let group = DispatchGroup()
        let lock = NSLock()
        var paths: [String] = []
        func add(_ u: URL) { lock.lock(); if !paths.contains(u.path) { paths.append(u.path) }; lock.unlock() }

        for item in items {
            for p in item.attachments ?? [] {
                if p.hasItemConformingToTypeIdentifier("public.file-url") {
                    group.enter()
                    p.loadItem(forTypeIdentifier: "public.file-url", options: nil) { value, _ in
                        if let u = value as? URL { add(u) }
                        else if let d = value as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { add(u) }
                        group.leave()
                    }
                } else {
                    // программа отдаёт не ссылку на файл, а само содержимое: копия кладётся во временную папку расширения
                    for type in ["public.movie", "public.audio", "public.image"] where p.hasItemConformingToTypeIdentifier(type) {
                        group.enter()
                        p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                            if let url = url {
                                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StartShare-" + UUID().uuidString, isDirectory: true)
                                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                let dst = dir.appendingPathComponent(url.lastPathComponent)
                                if (try? FileManager.default.copyItem(at: url, to: dst)) != nil { add(dst) }
                            }
                            group.leave()
                        }
                        break
                    }
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            if !paths.isEmpty {
                var comps = URLComponents()
                comps.scheme = "startformac"
                comps.host = host
                comps.queryItems = paths.map { URLQueryItem(name: "path", value: $0) }
                if let u = comps.url { NSWorkspace.shared.open(u) }
            }
            self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }
}
