import Foundation

/// Кадры из видео и картинок для помощника, который умеет смотреть изображения: небольшие JPEG (по длинной стороне до 768 точек)
enum AIFrames {
    /// n моментов, равномерно разнесённых по отрезку [from, to]: середины равных долей
    static func evenTimes(from: Double, to: Double, count n: Int) -> [Double] {
        guard n > 0, to > from else { return [from] }
        return (0..<n).map { from + (to - from) * (Double($0) + 0.5) / Double(n) }
    }

    /// Кадры в заданные секунды файла. Блокирует поток — вызывать не из главного. Кадры, которые не получились, пропускаются
    static func extract(path: String, times: [Double], side: Int = 768, accurate: Bool = false) -> [Data] {
        guard let ff = ToolsManager.shared.tools?.ffmpeg else { return [] }
        var out: [Data] = []
        for t in times {
            let jpg = FileManager.default.temporaryDirectory.appendingPathComponent("aiframe_\(UUID().uuidString).jpg")
            defer { try? FileManager.default.removeItem(at: jpg) }
            let p = Process()
            p.executableURL = ff
            let seek = ["-ss", String(format: "%.3f", max(0, t))]
            var args: [String] = ["-hide_banner", "-nostats", "-loglevel", "error", "-y"]
            if !accurate { args += seek }
            args += ["-i", path]
            if accurate { args += seek }
            args += ["-frames:v", "1", "-vf", "scale='min(\(side),iw)':'min(\(side),ih)':force_original_aspect_ratio=decrease", "-q:v", "4", jpg.path]
            p.arguments = args
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run(); p.waitUntilExit() } catch { continue }
            if let d = try? Data(contentsOf: jpg), !d.isEmpty { out.append(d) }
        }
        return out
    }
}
