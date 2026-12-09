import Foundation

extension Notification.Name { static let montageProxyChanged = Notification.Name("montageProxyChanged") }

/// Прокси-файлы: облегчённые копии тяжёлых видео (4K, HEVC и др.), по которым собирается просмотр.
/// Вывод в файл всегда берёт исходники. Копии лежат в папке приложения и делаются в фоне
enum MProxy {
    static let settingKey = "montageProxy"
    static var enabled: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac/MontageProxy", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// Имя копии: по пути, размеру и времени изменения исходника (изменился файл — делается новая копия)
    private static func fileName(_ path: String) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = (a[.size] as? NSNumber)?.int64Value ?? 0
        let mt = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        var h: UInt64 = 0xcbf29ce484222325
        for b in "\(path)|\(size)|\(Int(mt))".utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16) + ".mp4"
    }

    /// Готовая копия для файла (nil — копии нет или ещё делается)
    static func lookup(_ path: String) -> String? {
        guard let n = fileName(path) else { return nil }
        let u = dir.appendingPathComponent(n)
        return FileManager.default.fileExists(atPath: u.path) ? u.path : nil
    }

    // MARK: очередь

    private static let queue = DispatchQueue(label: "montage.proxy", qos: .utility)
    private static let lock = NSLock()
    private static var pending: Set<String> = []
    private(set) static var active = 0

    private static func changed(_ delta: Int) {
        lock.lock(); active += delta; lock.unlock()
        DispatchQueue.main.async { NotificationCenter.default.post(name: .montageProxyChanged, object: nil) }
    }

    /// Ставит в очередь (по одной копии за раз, с низким приоритетом); если копия уже есть — ничего не делает
    /// force — копия нужна, даже если лёгкие копии выключены (файл, который система не читает: без копии просмотр его не покажет)
    static func ensure(_ path: String, duration: Double?, force: Bool = false) {
        guard enabled || force, lookup(path) == nil, let name = fileName(path), let t = ToolsManager.shared.tools else { return }
        lock.lock()
        if pending.contains(path) { lock.unlock(); return }
        pending.insert(path)
        lock.unlock()
        changed(1)
        queue.async {
            let out = dir.appendingPathComponent(name)
            let part = dir.appendingPathComponent(name + ".part.mp4")
            try? FileManager.default.removeItem(at: part)
            var args = ["-y", "-hide_banner", "-i", path, "-map", "0:v:0", "-map", "0:a:0?",
                        "-vf", "scale='if(gt(iw,ih),min(iw,1280),-2)':'if(gt(iw,ih),-2,min(ih,1280))'",
                        "-pix_fmt", "yuv420p"]
            if t.has(encoder: "h264_videotoolbox") {
                args += ["-c:v", "h264_videotoolbox", "-b:v", "6M", "-g", "12", "-allow_sw", "1"]
            } else {
                args += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "24", "-g", "12"]
            }
            args += ["-c:a", "aac", "-b:a", "160k", "-ar", "48000", "-movflags", "+faststart", part.path]
            let r = FFmpegRunner.run(t.ffmpeg, args: args, duration: duration, register: { _ in }, lowPriority: true, progress: { _ in })
            if r.status == 0 {
                try? FileManager.default.removeItem(at: out)
                try? FileManager.default.moveItem(at: part, to: out)
            } else {
                try? FileManager.default.removeItem(at: part)
            }
            lock.lock(); pending.remove(path); lock.unlock()
            changed(-1)
        }
    }

    // MARK: служебное

    static var sizeBytes: Int64 {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func clear() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
        NotificationCenter.default.post(name: .montageProxyChanged, object: nil)
    }
}
