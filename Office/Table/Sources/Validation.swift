// Проверка данных: выпадающие списки и условия на то, что можно ввести в ячейку.
import AppKit
import SwiftUI

struct RuleBox {
    var kind = "list", op = "between", a = "", b = "", stop = "stop", title = "", error = "", hint = "", blank = true
    static let kinds: [(id: String, title: String)] = [("none", "Любое значение"), ("list", "Список"), ("whole", "Целое число"), ("decimal", "Число"), ("date", "Дата"), ("time", "Время"), ("textLength", "Длина текста"), ("custom", "Своя формула")]
    static let ops: [(id: String, title: String)] = [("between", "между"), ("notBetween", "вне"), ("equal", "равно"), ("notEqual", "не равно"), ("greaterThan", "больше"), ("lessThan", "меньше"), ("greaterThanOrEqual", "не меньше"), ("lessThanOrEqual", "не больше")]
    init() {}
}

extension Editor {
    private static func areas(_ n: XNode) -> [Area] { (n["sqref"] ?? "").split(separator: " ").compactMap { Area(String($0)) } }
    func ruleAt(_ s: Sheet, _ p: Pos) -> (node: XNode, home: Pos)? {
        for n in s.d.shell.first("dataValidations")?.elements ?? [] { let l = Editor.areas(n); if let f = l.first, l.contains(where: { $0.has(p.r, p.c) }) { return (n, f.start) } }
        return nil
    }
    /// Области листа, где действует проверка данных
    func ruleAreas(_ s: Sheet) -> [Area] { (s.d.shell.first("dataValidations")?.elements ?? []).filter { ($0["type"] ?? "none") != "none" }.flatMap { Editor.areas($0) } }
    static var marks: Bool { Habit.flag("marks", true) }
    func toggleMarks() { Habit.set("marks", !Editor.marks); refresh(); objectWillChange.send() }
    /// Что особенного у ячейки: словами, для строки состояния
    func markText(_ s: Sheet, _ p: Pos) -> String {
        guard Editor.marks else { return "" }
        var l: [String] = []
        let open = !book.styles.look(s.d.style(p.r, p.c)).locked
        if shieldOf(s) != nil { l.append(T(open ? "Можно менять: защита на эту ячейку не действует" : "Ячейка защищена")) } else if open { l.append(T("Останется открытой, когда лист защитят")) }
        if let q = ruleAt(s, p), let kind = q.node["type"], kind != "none" {
            let n = q.node
            func value(_ k: String) -> String {
                guard let t = n.first(k)?.innerText, !t.isEmpty else { return "" }
                if let v = Double(t) { return kind == "date" ? NumFmt.of("dd.mm.yyyy").show(.num(v)).text : (kind == "time" ? NumFmt.of("hh:mm").show(.num(v)).text : NumFmt.general(v)) }
                return "=" + ((try? Formula.read(t, q.home, loc: false))?.text(p, .local) ?? t)
            }
            var t = T(RuleBox.kinds.first { $0.id == kind }?.title ?? "Проверка данных")
            if kind == "custom" { t += " " + value("formula1") } else if kind != "list" {
                let op = n["operator"] ?? "between"
                t += " " + T(RuleBox.ops.first { $0.id == op }?.title ?? "") + " " + value("formula1")
                if op == "between" || op == "notBetween" { t += " " + T("и") + " " + value("formula2") }
            }
            l.append(T("Проверка данных") + ": " + t)
        }
        return l.joined(separator: "  ·  ")
    }
    /// Что предлагает выпадающий список ячейки
    func choices(_ s: Sheet, _ p: Pos) -> [String]? {
        guard let q = ruleAt(s, p), q.node["type"] == "list", q.node.flag("showDropDown") != true, let t = q.node.first("formula1")?.innerText else { return nil }
        if t.hasPrefix("\""), t.hasSuffix("\""), t.count > 1 { return t.dropFirst().dropLast().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        guard let f = try? Formula.read(t, q.home, loc: false), let r = book.engine.sources(f, s, p).first else { return [] }
        var l: [String] = []
        r.sheet.d.each(r.area) { a, x in if !x.v.isEmpty, l.count < 5000 { l.append(shown(r.sheet, a, Int(x.c))) } }
        return l
    }
    /// Почему такое значение ввести нельзя. nil — можно
    func refusal(_ s: Sheet, _ p: Pos, _ v: Value) -> (text: String, hard: Bool)? {
        guard let q = ruleAt(s, p), let kind = q.node["type"], kind != "none" else { return nil }
        let n = q.node
        if v.isEmpty { return nil }
        guard n.flag("showErrorMessage") == true else { return nil }
        func number(_ k: String) -> Double? {
            guard let t = n.first(k)?.innerText else { return nil }
            if let d = Double(t) { return d }
            return (try? Formula.read(t, q.home, loc: false)).flatMap { book.engine.sources($0, s, p).first }.flatMap { $0.area.one ? $0.sheet.d.cell($0.area.r0, $0.area.c0)?.v.number : nil }
        }
        var ok = true
        switch kind {
        case "list":
            let l = choices(s, p) ?? [], t = ((try? Calc.text(v)) ?? "").lowercased()
            ok = l.isEmpty || l.contains { $0.lowercased() == t || Typed.read($0)?.value.same(v) == true }
        case "custom": return nil
        default:
            let x: Double
            if kind == "textLength" { x = Double(((try? Calc.text(v)) ?? "").count) } else { guard let d = v.number else { ok = false; break }; x = d }
            if kind == "whole", x != x.rounded() { ok = false; break }
            guard let a = number("formula1") else { return nil }
            let b = number("formula2") ?? a
            switch n["operator"] ?? "between" {
            case "between": ok = x >= min(a, b) && x <= max(a, b)
            case "notBetween": ok = x < min(a, b) || x > max(a, b)
            case "equal": ok = x == a
            case "notEqual": ok = x != a
            case "greaterThan": ok = x > a
            case "lessThan": ok = x < a
            case "greaterThanOrEqual": ok = x >= a
            default: ok = x <= a
            }
        }
        if ok { return nil }
        let own = n["error"] ?? ""
        return (own.isEmpty ? T(kind == "list" ? "Такого значения нет в списке этой ячейки" : "Значение не подходит под условие, заданное для этой ячейки") : own, (n["errorStyle"] ?? "stop") == "stop")
    }
    func editRule() {
        var r = RuleBox()
        let p = active
        if let q = ruleAt(sheet, p) {
            let n = q.node
            r.kind = n["type"] ?? "none"; r.op = n["operator"] ?? "between"; r.stop = n["errorStyle"] ?? "stop"; r.title = n["promptTitle"] ?? ""; r.error = n["error"] ?? ""; r.hint = n["prompt"] ?? ""; r.blank = n.flag("allowBlank") ?? false
            func shownText(_ k: String) -> String {
                guard let t = n.first(k)?.innerText else { return "" }
                if t.hasPrefix("\""), t.hasSuffix("\""), t.count > 1 { return t.dropFirst().dropLast().replacingOccurrences(of: ",", with: r.kind == "list" ? "; " : ",") }
                if let v = Double(t) { return r.kind == "date" ? NumFmt.of("dd.mm.yyyy").show(.num(v)).text : (r.kind == "time" ? NumFmt.of("hh:mm").show(.num(v)).text : NumFmt.general(v)) }
                return "=" + ((try? Formula.read(t, q.home, loc: false))?.text(p, .local) ?? t)
            }
            r.a = shownText("formula1"); r.b = shownText("formula2")
        }
        Modal.show(self, 460) { shut in RuleBoxView(e: self, r: r, close: shut) }
    }
    /// Возвращает, что не так
    func setRule(_ r: RuleBox) -> String? {
        let s = sheet, l = sel, home = l.map { $0.start }.min { ($0.r, $0.c) < ($1.r, $1.c) } ?? active
        func formula(_ t0: String) throws -> String {
            let t = t0.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { throw FileError(T("Впишите значение")) }
            if t.hasPrefix("=") { guard let f = try? Formula.read(String(t.dropFirst()), active, loc: !Loc.english), f.node != nil else { throw FileError(T("В формуле ошибка")) }; return f.text(home, .file) }
            if r.kind == "list" {
                let q = t.components(separatedBy: CharacterSet(charactersIn: ";,\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ",")
                if q.utf16.count > 255 { throw FileError(T("Список длиннее 255 знаков: впишите значения в ячейки и укажите их: =Лист1!A1:A20")) }
                return "\"" + q.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            if r.kind == "custom" { throw FileError(T("Формула начинается со знака =")) }
            guard let v = Typed.read(t)?.value.number else { throw FileError(T("Впишите число, дату или формулу со знаком =")) }
            return SheetWriter.num(v)
        }
        var n: XNode?
        if r.kind != "none" {
            let x = XNode("dataValidation", [(k: "type", v: r.kind)])
            if r.stop != "stop" { x["errorStyle"] = r.stop }
            if r.op != "between", !["list", "custom"].contains(r.kind) { x["operator"] = r.op }
            if r.blank { x["allowBlank"] = "1" }
            x["showInputMessage"] = "1"; x["showErrorMessage"] = "1"
            if !r.error.isEmpty { x["error"] = String(r.error.prefix(255)) }
            if !r.hint.isEmpty { x["prompt"] = String(r.hint.prefix(255)) }
            x["sqref"] = l.map { $0.text }.joined(separator: " ")
            do {
                x.kids.append(XNode("formula1", [], [.textNode(try formula(r.a))]))
                if ["between", "notBetween"].contains(r.op), !["list", "custom"].contains(r.kind) { x.kids.append(XNode("formula2", [], [.textNode(try formula(r.b))])) }
            } catch { return (error as? FileError)?.text }
            n = x
        }
        edit("Проверка данных") {
            let sh = s.d.shell.copy(), box = sh.first("dataValidations") ?? XNode("dataValidations")
            box.kids.removeAll { q in
                var left = Editor.areas(q)
                for a in l { left = left.flatMap { $0.minus(a) } }
                q["sqref"] = left.map { $0.text }.joined(separator: " ")
                return left.isEmpty
            }
            if let x = n { box.kids.append(x) }
            sh.remove("dataValidations")
            box["count"] = String(box.elements.count)
            if !box.elements.isEmpty { sh.insert(box, before: ["hyperlinks", "printOptions", "pageMargins", "pageSetup", "headerFooter", "rowBreaks", "colBreaks", "customProperties", "cellWatches", "ignoredErrors", "smartTags", "drawing", "legacyDrawing", "legacyDrawingHF", "picture", "oleObjects", "controls", "webPublishItems", "tableParts", "extLst"]) }
            s.d.shell = sh; s.d.touch()
        }
        return nil
    }
    /// Обводит ячейки, где уже стоит неподходящее
    func findWrong() {
        let s = sheet
        var l: [Area] = []
        for n in s.d.shell.first("dataValidations")?.elements ?? [] { for a in Editor.areas(n) { s.d.each(a) { r, x in let p = Pos(r, Int(x.c)); if l.count < 2000, refusal(s, p, x.v) != nil { l.append(Area(p)) } } } }
        if l.isEmpty { note = T("Все значения подходят под условия"); return }
        select(l, l[0].start)
        note = Tf("Не подходят под условия: %@. Они выделены", String(l.count))
    }
}

struct RuleBoxView: View {
    let e: Editor, close: () -> Void
    @State private var r: RuleBox
    @State private var bad = ""
    init(e: Editor, r: RuleBox, close: @escaping () -> Void) { self.e = e; self.close = close; _r = State(initialValue: r) }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack { Sym("checklist").foregroundColor(Tint.green); Text(T("Проверка данных")).font(.system(size: 14, weight: .bold)); Spacer(); Text(e.area.text).font(.system(size: 11.5)).foregroundColor(.secondary) }
            Picker(T("Можно ввести"), selection: $r.kind) { ForEach(RuleBox.kinds, id: \.id) { k in Text(T(k.title)).tag(k.id) } }.frame(width: 320)
            if r.kind == "list" {
                TextField(T("да; нет; не проверено"), text: $r.a).textFieldStyle(.roundedBorder)
                Text(T("Значения через точку с запятой или ячейки со списком: =Лист1!A1:A20. У ячейки появится стрелка, открыть список можно и клавишами ⌥↓.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if r.kind == "custom" {
                TextField("=A1>0", text: $r.a).textFieldStyle(.roundedBorder)
                Text(T("Условие проверит Excel. Здесь оно сохраняется, но ввод не ограничивает.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if r.kind != "none" {
                HStack {
                    Picker("", selection: $r.op) { ForEach(RuleBox.ops, id: \.id) { k in Text(T(k.title)).tag(k.id) } }.labelsHidden().frame(width: 130)
                    TextField(r.kind == "date" ? "01.01.2026" : "0", text: $r.a).textFieldStyle(.roundedBorder)
                    if ["between", "notBetween"].contains(r.op) { Text(T("и")); TextField(r.kind == "date" ? "31.12.2026" : "100", text: $r.b).textFieldStyle(.roundedBorder) }
                }
            }
            if r.kind != "none" {
                Picker(T("Если не подходит"), selection: $r.stop) { Text(T("Не принимать")).tag("stop"); Text(T("Предупредить")).tag("warning"); Text(T("Сообщить")).tag("information") }.frame(width: 320)
                TextField(T("Что сказать при ошибке"), text: $r.error).textFieldStyle(.roundedBorder)
                TextField(T("Подсказка к ячейке"), text: $r.hint).textFieldStyle(.roundedBorder)
            }
            if !bad.isEmpty { Text(bad).font(.system(size: 11.5)).foregroundColor(Tint.red).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Готово")) { if let t = e.setRule(r) { bad = t } else { close() } }.keyboardShortcut(.defaultAction) }
        }.padding(16).frame(width: 460)
    }
}
