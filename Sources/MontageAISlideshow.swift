import Foundation

/// «Сделай слайд-шоу»: готовый сценарий без обращения к модели: все фото библиотеки подряд, случайные переходы, наезды и панорамы,
/// затемнение в конце последнего клипа и подходящая музыка (если звуковые файлы разобраны в каталоге)
extension MontageModel {
    static func aiIsSlideshow(_ request: String) -> Bool {
        let low = request.lowercased()
        return ["слайд-шоу", "слайдшоу", "слайд шоу", "слайд‑шоу", "слайд–шоу", "slideshow", "slide show", "slide-show"].contains { low.contains($0) }
    }

    func aiSlideshow() {
        guard busyText == nil else { return }
        syncCatalog()
        _ = aiCatalogForPrompt()                       // заполняет AISel.files: id → путь
        let ids = AISel.files.keys.sorted { (Int($0.dropFirst()) ?? 0) < (Int($1.dropFirst()) ?? 0) }.filter { id in
            guard let p = AISel.files[id], let m = media(path: p) else { return false }
            return m.isImage
        }
        guard !ids.isEmpty else { message = T("В библиотеке нет фотографий"); return }
        AISel.ids = []
        var ops: [AIOp] = [
            AIOp(kind: "assemble", clip: nil, data: ["op": "assemble", "files": ids]),
            AIOp(kind: "transition", clip: nil, data: ["op": "transition", "type": "random", "clip": "all"]),
            AIOp(kind: "kenburns", clip: nil, data: ["op": "kenburns", "kind": "random"]),
            AIOp(kind: "fadelast", clip: nil, data: ["op": "fadelast"])
        ]
        if aiMusicState().total > 0 {
            ops.append(AIOp(kind: "music", clip: nil, data: ["op": "music", "mood": "", "auto": true]))
        }
        aiRunScenario(T("Слайд-шоу"), ops: ops)
    }

    /// Затемнение в конце последнего по времени клипа рабочего набора
    func aiFadeLast() -> Bool {
        let list = AISel.ids.compactMap { clip($0) }.filter { $0.kind == .image || $0.kind == .video }
        guard let last = list.max(by: { $0.end < $1.end }), !isLocked(last) else { return false }
        let fo = min(2.5, max(0.8, last.duration * 0.5))
        checkpoint()
        editClip(last.id) { $0.fadeOut = fo }
        return true
    }
}
