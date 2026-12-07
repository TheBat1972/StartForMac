import AppKit
import UniformTypeIdentifiers

// Снимок кадра: то, что сейчас под маркером (все слои, титры, цвет), в размере проекта.
// Либо сохраняется в PNG, либо ложится на дорожку как картинка. Файл — рядом с файлом проекта; если проекта нет, спрашиваем куда.

extension MontageModel {
    func snapshotFrame(toTimeline: Bool) {
        guard busyText == nil, let t = ToolsManager.shared.tools else { return }
        let time = playhead
        // куда писать — спрашиваем до сборки, пока пользователь у окна
        let url: URL
        let stamp = Self.snapshotStamp(time)
        let base = (projectURL?.deletingPathExtension().lastPathComponent ?? T("Проект")) + " " + stamp + ".png"
        if toTimeline, let pu = projectURL {
            var u = pu.deletingLastPathComponent().appendingPathComponent(base)
            var i = 2
            while FileManager.default.fileExists(atPath: u.path) {
                u = pu.deletingLastPathComponent().appendingPathComponent((base as NSString).deletingPathExtension + " \(i).png"); i += 1
            }
            url = u
        } else {
            let p = NSSavePanel()
            p.allowedContentTypes = [.png]
            p.nameFieldStringValue = base
            p.message = toTimeline ? T("Куда положить снимок кадра?") : T("Сохранить кадр в PNG")
            if let d = projectURL?.deletingLastPathComponent() { p.directoryURL = d }
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        let proj = viewProjectFull, dir = Self.projectDir
        busyText = T("Снимок кадра…"); busyProgress = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = false
            if let plan = try? MontageRender.plan(proj, tools: t, from: time, to: time + 0.3, mode: .still(width: proj.width), tempDir: dir) {
                if let img = MontageRender.runStill(t, plan), let tiff = img.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    ok = (try? png.write(to: url)) != nil
                }
                plan.cleanup()
            }
            DispatchQueue.main.async {
                self.busyText = nil
                guard ok else { self.message = T("Снимок не получился"); return }
                if toTimeline { self.placeSnapshot(url, at: time) }
                else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    private func placeSnapshot(_ url: URL, at time: Double) {
        var med = MMedia(path: url.path, name: url.lastPathComponent)
        med.bookmark = try? url.bookmarkData()
        med.isImage = true; med.hasVideo = true
        project.media.append(med)
        probeMissing()
        // на верхнюю свободную видеодорожку: снимок обычно кладут поверх монтажа
        let tr = MTracks.videoTracks.reversed().first(where: { tr in
            !project.clips.contains(where: { $0.track == tr && $0.start < time + 5 - 0.01 && $0.end > time + 0.01 })
        })
        add(med, track: tr, at: nil)
        if let i = project.clips.lastIndex(where: { $0.path == url.path }) { project.clips[i].start = time }
    }

    private static func snapshotStamp(_ t: Double) -> String {
        let s = Int(t), ms = Int((t - Double(s)) * 1000)
        return String(format: "%02d-%02d-%02d.%03d", s / 3600, s / 60 % 60, s % 60, ms)
    }
}
