import Foundation

/// Каталог материала хранится и в проекте: у каждого файла библиотеки лежит его описание (MMedia.catalog). Если проект открыли на другом Mac
/// или каталог на этом Mac очищен, записи возвращаются из проекта (файл узнаётся по размеру, путь может быть другим).
extension MontageModel {
    func syncCatalog() {
        let vc = VCModel.shared
        let fm = FileManager.default
        let known = Dictionary(vc.entries.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var media = project.media
        var changed = false
        var imports: [VCEntry] = []
        for i in media.indices {
            let path = media[i].path
            guard !path.isEmpty, let attrs = try? fm.attributesOfItem(atPath: path) else { continue }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if let e = known[path], abs(e.mtime - mtime) < 0.5 {
                // свежая запись каталога → в проект
                let info = MCatalogInfo(size: size, duration: e.duration, resolution: e.resolution, scene: e.scene, shot: e.shot, people: e.people,
                                        objects: e.objects, mood: e.mood, quality: e.quality, tags: e.tags, bestTime: e.bestTime)
                if media[i].catalog != info { media[i].catalog = info; changed = true }
            } else if let info = media[i].catalog, info.size == size, size > 0 {
                // в каталоге записи нет или она устарела, а в проекте есть → в каталог
                imports.append(VCEntry(path: path, mtime: mtime, duration: info.duration, resolution: info.resolution, scene: info.scene, shot: info.shot,
                                       people: info.people, objects: info.objects, mood: info.mood, quality: info.quality, tags: info.tags,
                                       bestTime: info.bestTime, thumb: nil))
            }
        }
        if changed { project.media = media }
        if !imports.isEmpty { vc.importEntries(imports) }
    }

    /// «Очистить каталог» очищает и записи в проекте, иначе они вернулись бы сами
    func clearCatalogInfo() {
        guard project.media.contains(where: { $0.catalog != nil }) else { return }
        for i in project.media.indices { project.media[i].catalog = nil }
    }
}
