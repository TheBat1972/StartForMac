import AppKit
import UniformTypeIdentifiers

extension MontageModel {
    /// Дорожки для вывода: выбранная дорожка или дорожки выбранных клипов
    var outputTracks: Set<Int> {
        // выбраны клипы — дорожки этих клипов; иначе дорожки, выбранные щелчком (⇧ — несколько)
        if selection != nil { return Set(expandedSelection().map { $0.track }) }
        guard let t = activeTrack else { return [] }
        return extraTracks.union([t])
    }
    var canExportTracks: Bool { !outputTracks.isEmpty && total > 0.1 && exporting == nil && rendering == nil && ToolsManager.shared.tools != nil }

    /// Выводит в файл только выбранные дорожки (с учётом отметок «вход» и «выход») и сразу кладёт файл в библиотеку
    func exportSelectedTracksToLibrary() {
        let tr = outputTracks
        guard !tr.isEmpty else { return }
        guard project.clips.contains(where: { tr.contains($0.track) }) else { message = T("На выбранных дорожках пока ничего нет"); return }
        let s = MontageExportSettings()
        s.useRange = true
        let panel = NSSavePanel()
        let base = (projectURL?.deletingPathExtension().lastPathComponent ?? T("Монтаж")) + " – " + T("дорожки")
        let alphaKey = "montageTracksAlpha"
        let check = NSButton(checkboxWithTitle: T("Прозрачный фон (ProRes 4444, .mov)"), target: nil, action: nil)
        check.state = UserDefaults.standard.bool(forKey: alphaKey) ? .on : .off
        check.toolTip = T("Там, где на выбранных дорожках пусто, будет прозрачность: файл можно класть на дорожку выше. Размер кадра — как у проекта, файл крупнее обычного.")
        let apply = Reset {
            let alpha = check.state == .on
            let ext = alpha ? "mov" : s.ext
            if let t = UTType(filenameExtension: ext) { panel.allowedContentTypes = [t] }
            panel.nameFieldStringValue = base + "." + ext
        }
        check.target = apply; check.action = #selector(Reset.go)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 34))
        check.frame = NSRect(x: 16, y: 6, width: 340, height: 22)
        box.addSubview(check)
        panel.accessoryView = box
        apply.f()
        let r = withExtendedLifetime(apply) { panel.runModal() }
        guard r == .OK, let url = panel.url else { return }
        let alpha = check.state == .on
        UserDefaults.standard.set(alpha, forKey: alphaKey)
        if alpha { s.compoundOut = 2; s.size = .original; s.sound = .both }
        export(s, to: url, only: tr, toLibrary: true)
    }
}
