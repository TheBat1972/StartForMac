// «Монтаж»: «Мои титры» — подложки (с текстом, если он был связан), которые пользователь сохранил в библиотеку титров.
// Свои картинки подложек копируются в папку программы, так что оригинал можно убрать.

import Foundation
import AppKit
import SwiftUI

struct MUserPlate: Codable, Identifiable {
    var id: String
    var name: String
    var dur: Double
    var clips: [MClip]          // сначала текстовые слои, подложка последней; start — от начала набора
}

final class MyPlateStore: ObservableObject {
    static let shared = MyPlateStore()
    @Published private(set) var items: [MUserPlate] = []
    let dir: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        dir = base.appendingPathComponent("StartForMac", isDirectory: true).appendingPathComponent("MyPlates", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: dir.appendingPathComponent("index.json")),
           let a = try? JSONDecoder().decode([MUserPlate].self, from: d) { items = a }
    }

    private func write() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: dir.appendingPathComponent("index.json"), options: .atomic) }
    }

    /// Сохраняет набор клипов; файл своей картинки копируется в папку программы
    func add(name: String, clips src: [MClip]) {
        var clips = src
        let t0 = clips.map { $0.start }.min() ?? 0
        let pid = UUID().uuidString
        for i in clips.indices {
            clips[i].start -= t0
            clips[i].track = 0
            clips[i].linkID = nil
            if let ip = clips[i].plateImage, FileManager.default.fileExists(atPath: ip) {
                let ext = (ip as NSString).pathExtension
                let dst = dir.appendingPathComponent("\(pid)-\(i).\(ext.isEmpty ? "png" : ext)")
                try? FileManager.default.copyItem(atPath: ip, toPath: dst.path)
                if FileManager.default.fileExists(atPath: dst.path) { clips[i].plateImage = dst.path }
            }
        }
        let dur = clips.map { $0.start + $0.duration }.max() ?? 5
        items.append(MUserPlate(id: pid, name: name, dur: dur, clips: clips))
        write()
    }

    func rename(_ id: String, to name: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].name = name
        write()
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        if let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for f in files where f.hasPrefix(id + "-") { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        }
        write()
    }
}

/// Окно с одним полем: название подложки
func mtAskName(_ title: String, _ initial: String) -> String? {
    let a = NSAlert()
    a.messageText = title
    a.addButton(withTitle: T("Сохранить"))
    a.addButton(withTitle: T("Отмена"))
    let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    f.stringValue = initial
    a.accessoryView = f
    a.window.initialFirstResponder = f
    guard a.runModal() == .alertFirstButtonReturn else { return nil }
    let n = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    return n.isEmpty ? nil : n
}

/// Подтверждение удаления из «Моих титров»
func mtConfirmDelete(_ name: String) -> Bool {
    let a = NSAlert()
    a.messageText = Tf("Удалить «%@» из «Моих титров»?", name)
    a.informativeText = T("Титр и скопированная картинка будут удалены. Уже добавленные на дорожки клипы не изменятся.")
    a.alertStyle = .warning
    a.addButton(withTitle: T("Удалить"))
    a.addButton(withTitle: T("Отмена"))
    return a.runModal() == .alertFirstButtonReturn
}

/// Слой шаблона из клипа-титра (для карточки «Моих титров»)
func mtLayer(from c: MClip) -> MTitleLayer {
    MTitleLayer(text: c.text, fonts: c.fontName.map { [$0] } ?? [], size: c.textSize, color: c.textColor,
                fx: c.tx ?? Double(c.textPos % 3) / 2, fy: c.ty ?? Double(c.textPos / 3) / 2,
                bold: c.bold == true, italic: c.italic == true, align: c.textAlign ?? 0, shadow: c.shadow != false,
                outline: c.outline ?? 0, oc: c.outlineColor ?? "black", box: c.boxColor, angle: c.angle ?? 0)
}

struct MUserPlateCard: View {
    let item: MUserPlate

    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [mtTitleColor("0x66727C"), mtTitleColor("0x1E2429")], startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(item.clips.indices, id: \.self) { i in
                    let c = item.clips[i]
                    if let ps = c.plate, let st = MPlateStyle(rawValue: ps) {
                        let pw = c.plateW ?? 0.8, ph = c.plateH ?? 0.2
                        if let img = MPlateCache.image(st, w: max(32, Int(g.size.width * pw * 2)), h: max(32, Int(g.size.height * ph * 2)), look: c.plateLook) {
                            Image(nsImage: img).resizable()
                                .frame(width: g.size.width * pw, height: g.size.height * ph)
                                .position(x: g.size.width * (c.tx ?? 0.5), y: g.size.height * (c.ty ?? 0.5))
                                .opacity(c.plateOpacity ?? 1)
                        }
                    } else {
                        MTitleLayerView(layer: mtLayer(from: c), text: c.text, keys: nil, ease: true, u: item.dur / 2, delay: 0,
                                        dur: item.dur, fi: 0.01, fo: 0.01, size: g.size)
                    }
                }
            }
        }
    }
}
