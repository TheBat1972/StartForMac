import Cocoa

/// Сценарии одной кнопкой: готовый список действий без обращения к модели (модель нужна только для музыки) и общий ход выполнения:
/// «шаг N из M», полоса хода и «Отмена» в любой момент.
extension MontageModel {
    static let aiStepNames: [String: String] = [
        "assemble": "Собираю ролик", "transition": "Расставляю переходы", "kenburns": "Применяю наезды и панорамы",
        "fadelast": "Затемнение в конце", "music": "Подбираю музыку", "matchlook": "Выравниваю цвет клипов",
        "smartfit": "Вписываю по главному объекту", "run": "Запускаю субтитры", "pauses": "Убираю паузы", "collage": "Собираю коллаж"]

    /// Запуск готового сценария с общим ходом выполнения
    func aiRunScenario(_ title: String, ops: [AIOp]) {
        AISel.scenario = title
        aiRun(ops)
    }

    // MARK: слайд-шоу уже в MontageAISlideshow.swift (вызывает aiRunScenario)

    // MARK: вертикальное видео

    /// Для соцсетей: кадр 9:16 с «камерой» по центру, переходы между клипами и субтитры из речи. Клипы — выбранные, а без выбора все видео стола
    func aiVerticalScenario() {
        guard busyText == nil else { return }
        let sel = selectedClips.filter { $0.kind == .video }
        let list = (sel.isEmpty ? project.clips.filter { $0.kind == .video } : sel).sorted { $0.start < $1.start }
        guard !list.isEmpty else { message = T("Положите на стол видео или выберите клипы"); return }
        AISel.ids = list.map { $0.id }
        var ops: [AIOp] = [AIOp(kind: "smartfit", clip: nil, data: ["op": "smartfit"])]
        if list.count >= 2 { ops.append(AIOp(kind: "transition", clip: nil, data: ["op": "transition", "type": "random", "clip": "all"])) }
        ops.append(AIOp(kind: "run", clip: nil, data: ["op": "run", "tool": "subtitles"]))      // последним: дальше ход ведёт сама функция
        aiRunScenario(T("Вертикальное видео"), ops: ops)
    }
}

extension MontageModel {
    /// Вертикальный кадр 1080×1920 и умное вписывание: «камера» следит за главным объектом (как в «Размер кадра»)
    func aiSmartFit(_ op: AIOp, done: @escaping (Bool) -> Void) {
        let ids = Set(AISel.ids)
        let before = project.clips.filter { ids.contains($0.id) && conformable($0) }.count
        guard before > 0 else { AISel.reason = T("нет клипов на весь кадр, которые можно вписать"); done(false); return }
        smartConform(size: (1080, 1920), only: ids) { ok in done(ok) }
    }
}
