import SwiftUI
import AppKit

// Отчёт «Разобрать библиотеку»: окно с плавной прокруткой, у каждого файла превью, как в каталоге материала;
// название файла окрашено по типу: видео, фото и звук разными цветами

struct MReportFile: Identifiable {
    let id = UUID()
    var kind: Int                 // 0 — видео, 1 — фото, 2 — звук
    var name: String
    var info: String              // длительность, размер кадра
    var thumb: NSImage?
    var lines: [String]           // данные каталога
    var marks: [(time: String, text: String)]
}

struct MReportData {
    var title: String
    var notes: [String]
    var counts: String
    var files: [MReportFile]
    var plain: String
}

enum MReportStyle {
    static func color(_ kind: Int) -> Color {
        kind == 0 ? Color.blue : (kind == 1 ? Color.orange : Color.green)      // как плитки в библиотеке
    }
    static func icon(_ kind: Int) -> String { kind == 0 ? "film" : (kind == 1 ? "photo" : "waveform") }
    static func kindName(_ kind: Int) -> String { kind == 0 ? T("Видео") : (kind == 1 ? T("Фото") : T("Звук")) }
}

struct MReportView: View {
    let data: MReportData
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(data.notes.enumerated()), id: \.offset) { _, n in
                        Text(n).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 14) {
                        Text(data.counts).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        ForEach(0..<3, id: \.self) { k in
                            HStack(spacing: 4) {
                                Circle().fill(MReportStyle.color(k)).frame(width: 8, height: 8)
                                Text(MReportStyle.kindName(k)).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    Divider()
                    ForEach(data.files) { f in
                        fileRow(f)
                        Divider()
                    }
                }
                .padding(12)
            }
            Divider()
            HStack {
                Spacer()
                Button(T("Копировать")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(data.plain, forType: .string)
                }
                Button(T("Закрыть")) { onClose() }.keyboardShortcut(.defaultAction)
            }
            .padding(10)
        }
    }

    private func fileRow(_ f: MReportFile) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let img = f.thumb {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Rectangle().fill(MReportStyle.color(f.kind).opacity(0.15))
                        Image(systemName: MReportStyle.icon(f.kind)).font(.system(size: 22)).foregroundColor(MReportStyle.color(f.kind))
                    }
                }
            }
            .frame(width: 112, height: 63).clipped().cornerRadius(5)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(f.name).font(.system(size: 13, weight: .semibold)).foregroundColor(MReportStyle.color(f.kind)).lineLimit(1)
                    if !f.info.isEmpty { Text(f.info).font(.caption).foregroundColor(.secondary) }
                }
                ForEach(Array(f.lines.enumerated()), id: \.offset) { _, l in
                    Text(l).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                if !f.marks.isEmpty {
                    Text(T("Закладки «кто и где»") + String(format: " — %d", f.marks.count)).font(.caption).foregroundColor(.secondary).padding(.top, 2)
                    ForEach(Array(f.marks.enumerated()), id: \.offset) { _, mk in
                        HStack(alignment: .top, spacing: 6) {
                            Text(mk.time).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                            Text(mk.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if f.lines.isEmpty && f.marks.isEmpty { Text(T("нет данных")).font(.caption).foregroundColor(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .textSelection(.enabled)
    }
}

final class MReportController: NSObject, NSWindowDelegate {
    static let shared = MReportController()
    private var windows: [NSWindow] = []

    func show(_ data: MReportData) {
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: min(740, vf.height - 60)),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 480, height: 360)
        w.title = data.title
        w.delegate = self
        w.contentView = NSHostingView(rootView: MReportView(data: data, onClose: { [weak w] in w?.close() }).mToolStyle())
        w.center()
        windows.append(w)
        w.makeKeyAndOrderFront(nil)
        // отчёт фоновой работы приходит, когда вы, может быть, уже в другой программе или окне: окно выходит вперёд в любом случае,
        // а значок в Dock подпрыгивает, если программа не на переднем плане
        w.orderFrontRegardless()
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        windows.removeAll { $0 === w }
    }
}
