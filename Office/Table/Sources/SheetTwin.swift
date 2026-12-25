// Копия листа вместе с тем, что лежит поверх ячеек: диаграммами, рисунками, фигурами и умными таблицами.
import AppKit

extension Book {
    /// Ссылки на листы в разметке диаграммы: имя → новое имя
    static func retarget(_ t: XNode, _ map: [String: String]) {
        let low = Dictionary(map.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        t.walk { x in
            guard x.local == "f", let g = try? Formula.read(x.innerText, Pos(0, 0), loc: false) else { return }
            var hit = false
            let l = g.toks.map { k -> Tok in
                switch k {
                case .ref(let s?, let r): if let n = low[s.lowercased()] { hit = true; return .ref(n, r) }
                case .area(let s?, let a, let b, let q): if let n = low[s.lowercased()] { hit = true; return .area(n, a, b, q) }
                default: break
                }
                return k
            }
            if hit { x.kids = [.textNode(Formula.of(l).text(Pos(0, 0), .file))] }
        }
    }
    /// Вызывается внутри правки сразу после того, как появился новый лист
    func twinExtras(_ a: Sheet, _ b: Sheet) {
        twinTables(a, b)
        guard let old = drawingPart(a), !a.d.arts.isEmpty else { return }
        let home = drawingHome(b)
        var map = [a.name: b.name]
        for x in a.d.arts {
            let n = x.node.copy()
            if n.descend("slicer") != nil { continue }
            var part = x.part, tree: XNode?
            if x.kind == .chart, let t0 = x.tree {
                let t = t0.copy()
                // Скрытые итоги старого листа считаются по старым ячейкам: копии нужны свои
                t.walk { q in
                    guard q.local == "f", let g = try? Formula.read(q.innerText, Pos(0, 0), loc: false), let s = engine.sources(g, a, Pos(0, 0)).first?.sheet, Book.isFold(s), map[s.name] == nil, var f = fold(s), f.home === a else { return }
                    f.home = b
                    map[s.name] = newFold(f).sheet.name
                }
                Book.retarget(t, map)
                t.remove("externalData"); t.remove("userShapes")
                if let q = t.at("pivotSource/name") {
                    let s = q.innerText, i = s.lastIndex(of: "!"), k = s.lastIndex(of: "]")
                    if let i = i { q.kids = [.textNode((k.map { String(s[...$0]) } ?? "[Book.xlsx]") + b.name + String(s[i...]))] }
                }
                let ex = ChartX.own(t)
                part = pack.free(ex ? "xl/charts/chartEx" : "xl/charts/chart", "xml")
                pack.put(part, t, type: ex ? Book.exType : Book.chartType); pack.loosen(part)
                tree = t
                let id = pack.addRel(home, kind: ex ? "chartEx" : "chart", target: part, type: ex ? Book.exRel : nil)
                n.walk { q in if q.local == "chart", let i = q.attrs.firstIndex(where: { $0.k.hasSuffix(":id") }) { q.attrs[i].v = id } }
            } else {
                // Картинка или рукописный рисунок в файле один на оба листа: место занимается один раз
                var ok = true
                n.walk { q in for i in q.attrs.indices where ["r:id", "r:embed", "r:link", "r:pict"].contains(q.attrs[i].k) && !q.attrs[i].v.isEmpty {
                    guard let r = pack.rel(old, q.attrs[i].v) else { ok = false; continue }
                    q.attrs[i].v = pack.addRel(home, kind: r.kind, target: r.target, external: r.external, type: r.type)
                } }
                if !ok { continue }
            }
            b.d.arts.append(Art(n, x.kind, part, tree))
        }
        b.d.touchArts()
    }
    private func twinTables(_ a: Sheet, _ b: Sheet) {
        guard !a.d.tables.isEmpty else { return }
        var all = sheets.flatMap { $0.d.tables.map { $0.name.lowercased() } } + names.map { $0.name.lowercased() }, id = sheets.flatMap { $0.d.tables.map { $0.id } }.max() ?? 0, renamed: [String: String] = [:]
        let sh = b.d.shell.copy(), l = sh.first("tableParts") ?? { let q = XNode("tableParts"); sh.insert(q, before: ["extLst"]); return q }()
        for t in a.d.tables {
            guard let raw = pack.tree(t.part) else { continue }
            var k = 2
            while all.contains((t.name + "_" + String(k)).lowercased()) { k += 1 }
            let name = t.name + "_" + String(k)
            all.append(name.lowercased()); id += 1; renamed[t.name.lowercased()] = name
            let n = Book.bare(raw).copy()
            n["id"] = String(id); n["name"] = name; n["displayName"] = name; n["tableType"] = nil
            for c in n.first("tableColumns")?.elements ?? [] { c["queryTableFieldId"] = nil }
            let part = pack.free("xl/tables/table", "xml")
            pack.put(part, n, type: Book.types + "table+xml"); pack.loosen(part)
            l.kids.append(XNode("tablePart", [(k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "r:id", v: pack.addRel(b.part, kind: "table", target: part))]))
            b.d.tables.append(TableArea(part: part, name: name, id: id, area: t.area, cols: t.cols, head: t.head, totals: t.totals, style: t.style, bands: t.bands, firstCol: t.firstCol, lastCol: t.lastCol))
            if var f = a.d.tableFilters[t.part] { f.table = part; b.d.tableFilters[part] = f }
        }
        l["count"] = String(l.elements.count)
        b.d.shell = sh
        // Формулы копии обращаются к своим таблицам
        for r in b.d.rows.indices { for i in b.d.rows[r].cells.indices {
            guard let f = b.d.rows[r].cells[i].f, f.toks.contains(where: { if case .table = $0 { return true }; return false }) else { continue }
            let q = f.toks.map { t -> Tok in
                guard case .table(let w) = t else { return t }
                let cut = w.firstIndex(of: "[") ?? w.endIndex
                return renamed[String(w[..<cut]).lowercased()].map { Tok.table($0 + String(w[cut...])) } ?? t
            }
            if let a = f.area { let g = Formula(q, area: a); g.cm = f.cm; b.d.rows[r].cells[i].f = g } else { b.d.rows[r].cells[i].f = Formula.of(q) }
        } }
        b.d.touch()
    }
}
