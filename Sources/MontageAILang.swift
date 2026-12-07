import Cocoa

/// Выбор языков для функций помощника: на каком языке речь в клипе и на каком писать результат
struct AILangPick {
    var speech: NSPopUpButton?
    var out: NSPopUpButton?
}

extension MontageModel {
    private static let aiOutKey = "mt.ai.out"

    /// Добавляет в нижнюю часть `box` строки «Язык клипа» и «Язык результата»; уже лежащее в `box` сдвигается вверх
    func aiAddLangRows(to box: NSView, clip: Bool = true, result: Bool) -> AILangPick {
        let langs = VRModel.langs
        let rows = (clip ? 1 : 0) + (result ? 1 : 0)
        let add = CGFloat(rows) * 30
        for v in box.subviews { v.frame.origin.y += add }
        box.setFrameSize(NSSize(width: max(box.frame.width, 320), height: box.frame.height + add))
        var pick = AILangPick()
        var y = add - 30
        func row(_ title: String) -> NSPopUpButton {
            let l = NSTextField(labelWithString: title)
            l.frame = NSRect(x: 0, y: y + 4, width: 130, height: 20)
            let p = NSPopUpButton(frame: NSRect(x: 135, y: y, width: 180, height: 26), pullsDown: false)
            box.addSubview(l); box.addSubview(p)
            y -= 30
            return p
        }
        if clip {
            let p = row(T("Язык клипа"))
            for l in langs { p.addItem(withTitle: l.name) }
            let cur = AICfg.speechLocale
            p.selectItem(at: langs.firstIndex { $0.locale == cur } ?? langs.firstIndex { cur.hasPrefix(String($0.locale.prefix(2))) } ?? 0)
            pick.speech = p
        }
        if result {
            let p = row(T("Язык результата"))
            p.addItem(withTitle: clip ? T("Как в клипе") : T("Как в названиях и титрах"))
            for l in langs { p.addItem(withTitle: l.name) }
            let saved = UserDefaults.standard.string(forKey: Self.aiOutKey) ?? ""
            p.selectItem(at: langs.firstIndex { $0.name == saved }.map { $0 + 1 } ?? 0)
            pick.out = p
        }
        return pick
    }

    /// Применяет выбор: язык клипа становится общим языком речи; возвращает язык результата (пусто — как в клипе)
    func aiReadLangs(_ p: AILangPick) -> String {
        let langs = VRModel.langs
        if let s = p.speech { AICfg.speechLocale = langs[max(0, s.indexOfSelectedItem)].locale }
        var out = ""
        if let o = p.out {
            let i = o.indexOfSelectedItem
            out = i <= 0 ? "" : langs[i - 1].name
            UserDefaults.standard.set(out, forKey: Self.aiOutKey)
        }
        return out
    }

    /// Отдельное окно выбора языков; nil — отмена, иначе язык результата (пусто — как в клипе)
    func aiLanguageDialog(_ title: String, info: String, button: String, clip: Bool = true, result: Bool = false) -> String? {
        let al = NSAlert()
        al.messageText = title
        al.informativeText = info
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 0))
        let pick = aiAddLangRows(to: box, clip: clip, result: result)
        al.accessoryView = box
        al.addButton(withTitle: button)
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return nil }
        return aiReadLangs(pick)
    }

    /// Фраза для запроса помощнику: на каком языке писать результат
    func aiLangRule(_ out: String) -> String {
        let src = VRModel.langs.first { $0.locale == AICfg.speechLocale }?.name ?? ""
        return out.isEmpty ? "Пиши на том же языке, на котором звучит речь (\(src))."
                           : "Язык речи в клипе: \(src). Весь текст результата пиши на языке: \(out) (названия и формулировки переводи)."
    }
}
