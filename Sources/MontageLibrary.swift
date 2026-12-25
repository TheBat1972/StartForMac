import SwiftUI
import AppKit

/// Где на экране файл библиотеки: вся строка или плитка и место, за которое он тянется на стол
struct MLibFrame: Equatable { var full = CGRect.null; var grab = CGRect.null }

struct MLibFrameKey: PreferenceKey {
    static var defaultValue: [UUID: MLibFrame] = [:]
    static func reduce(value: inout [UUID: MLibFrame], nextValue: () -> [UUID: MLibFrame]) {
        value.merge(nextValue()) { a, b in MLibFrame(full: a.full.union(b.full), grab: a.grab.union(b.grab)) }
    }
}

/// Прокрутка списка при выделении рамкой: пока кнопка мыши нажата и указатель за краем, список едет, а рамка тянется за ним
final class MBandScroller {
    weak var view: NSView?             // лежит под содержимым списка: его координаты — те же, что у рамки
    private var timer: Timer?
    private var drag: NSEvent?

    /// tick получает положение указателя после прокрутки; nil — кнопку уже отпустили
    func start(_ tick: @escaping (CGPoint?) -> Void) {
        stop()
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if NSEvent.pressedMouseButtons & 1 == 0 { tick(nil); return }
            if let e = NSApp.currentEvent, e.type == .leftMouseDragged { self.drag = e }
            guard let v = self.view, let w = v.window, let e = self.drag, v.autoscroll(with: e) else { return }
            tick(v.convert(w.mouseLocationOutsideOfEventStream, from: nil))
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil; drag = nil }
}

struct MBandAnchor: NSViewRepresentable {
    let scroller: MBandScroller
    private final class Flipped: NSView { override var isFlipped: Bool { true } }
    func makeNSView(context: Context) -> NSView { let v = Flipped(); scroller.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { scroller.view = v }
}

extension View {
    func mLibFrame(_ id: UUID, grabOnly: Bool = false, fullOnly: Bool = false) -> some View {
        background(GeometryReader { g in
            let r = g.frame(in: .named("mlib"))
            Color.clear.preference(key: MLibFrameKey.self, value: [id: MLibFrame(full: grabOnly ? .null : r, grab: fullOnly ? .null : r)])
        })
    }
}

/// Действия с файлом библиотеки — одни и те же в списке и в значках: двойной щелчок кладёт на дорожку, щелчок выбирает
/// (⇧ и ⌘ добавляют к выбору), перетаскивание на стол, меню правой кнопки
struct MediaActions: ViewModifier {
    @ObservedObject var m: MontageModel
    let x: MMedia
    var draggable = true        // в списке файл тянут за значок и название: остальная строка — под рамку выделения

    /// Перетаскивание на стол за всю плитку
    private struct Drag: ViewModifier {
        let on: Bool
        let id: UUID
        func body(content: Content) -> some View {
            if on { content.onDrag { NSItemProvider(object: id.uuidString as NSString) } } else { content }
        }
    }

    func body(content: Content) -> some View {
        content
                            .id(x.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { m.addAtEnd(x) }
                            .onTapGesture {
                                let f = NSEvent.modifierFlags
                                m.mediaClick(x, additive: f.contains(.shift) || f.contains(.command))
                            }
                            .modifier(Drag(on: draggable, id: x.id))
                            .contextMenu {
                              if m.mediaMulti.count > 1 && m.mediaMulti.contains(x.id) {
                                Button(String(format: T("Убрать выбранные из библиотеки (%d)"), m.mediaMulti.count) + "\t⌫") { m.removeMedia(m.mediaMulti) }
                              } else {
                                Button(T("Добавить на дорожку по месту указателя")) { m.addAtMarker(x) }
                                Divider()
                                ForEach(MTracks.order, id: \.self) { t in
                                    Button(T("Добавить на") + " " + MTracks.name(t)) { m.addAtEnd(x, track: t) }
                                }
                                Divider()
                                Menu(T("Переместить в папку")) {
                                    Button(T("Вне папок")) { m.moveMedia(x.id, to: nil) }.disabled(x.folder == nil)
                                    if !m.folders.isEmpty { Divider() }
                                    ForEach(m.folders) { f in
                                        Button(f.name) { m.moveMedia(x.id, to: f.id) }.disabled(x.folder == f.id)
                                    }
                                    Divider()
                                    Button(T("Новая папка…")) {
                                        if let n = askMontageName(T("Новая папка"), initial: "") { m.moveMedia(x.id, to: m.addFolder(named: n)) }
                                    }
                                }
                                Button(T("Свойства файла…")) { m.propsMedia = x.id }
                                Button(T("Заметки и закладки…")) { m.notesMedia = x.id }
                                Button(T("Найти файл…")) { m.relinkAsk(x.path) }
                                Button(T("Убрать из библиотеки") + "\t⌫") { m.removeMedia(x.id) }
                              }
                            }
    }
}

/// Файл библиотеки значком: превью-кадр, длительность, закладки, название; выбранный обведён акцентом, под указателем подсвечен
struct MediaTile: View {
    @ObservedObject var m: MontageModel
    let x: MMedia
    @ObservedObject private var th = MontageThumbs.shared
    @State private var hover = false

    private var selected: Bool { m.mediaSel == x.id || m.mediaMulti.contains(x.id) }
    private var missing: Bool { m.missingPaths.contains(x.path) }
    private var tint: MTint { x.isImage ? .orange : (x.hasVideo ? .blue : .green) }
    private var symbol: String { x.isImage ? "photo" : (x.hasVideo ? "film" : "waveform") }

    @ViewBuilder
    private var posterContent: some View {
        if missing {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20, weight: .medium)).foregroundColor(.red)
        } else if let im = th.poster(x.path), x.hasVideo || x.isImage {
            Image(nsImage: im).resizable().scaledToFit()
        } else {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundColor(.white.opacity(0.92))
        }
    }

    private var posterBackground: some View {
        Group {
            if !x.isImage && !x.hasVideo {
                LinearGradient(colors: [tint.color, tint.color.opacity(0.65)], startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [Color.black.opacity(0.80), Color.black.opacity(0.92)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        VStack(alignment: .leading, spacing: 5) {
            posterBackground.aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay(posterContent)
                .overlay(alignment: .bottomTrailing) {
                    if !x.isImage && x.probed && !missing {
                        Text(mtTime(x.duration)).mNum(10, weight: .semibold).foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.black.opacity(0.62)))
                            .padding(4)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if x.hasNotes {
                        Button { m.notesMedia = x.id } label: {
                            HStack(spacing: 2) {
                                Image(systemName: "bookmark.fill")
                                if let n = x.marks?.count, n > 0 { Text("\(n)").mNum(9.5, weight: .semibold) }
                            }
                            .font(.system(size: 9.5, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.92)))
                        }
                        .buttonStyle(.plain).padding(4).help(MediaBin.notesHelp(x))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if hover && !missing && (!x.isImage || x.probed) {
                        Button { m.propsMedia = x.id } label: {
                            Image(systemName: "info").font(.system(size: 9, weight: .semibold)).foregroundColor(.white)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain).padding(4)
                        .help(T("Свойства файла: кодек, размер кадра, частота кадров, звук"))
                        .transition(.opacity)
                    }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(selected ? Color.accentColor : MTheme.hairlineStrong, lineWidth: selected ? 2 : 0.75))
                .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75).padding(0.75).allowsHitTesting(false))
                .shadow(color: MTheme.shadow, radius: 2, x: 0, y: 1)
            Text(x.name).font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundColor(MReportStyle.color(x.isImage ? 1 : (x.hasVideo ? 0 : 2)))
                .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if missing {
                HStack(spacing: 4) {
                    Text(T("файл не найден")).font(.system(size: 10)).foregroundColor(.red)
                    Button(T("Указать…")) { m.relinkAsk(x.path) }.buttonStyle(MButtonStyle()).controlSize(.small)
                }
            }
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? Color.accentColor.opacity(0.16) : (hover ? Color.primary.opacity(0.06) : Color.clear)))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .onAppear { if x.hasVideo || x.isImage { th.ensureQuickPoster(x.path) }; th.ensureMedia(x) }
        .onChange(of: x.probed) { _ in th.ensureMedia(x) }
        .onChange(of: x.path) { _ in if x.hasVideo || x.isImage { th.ensureQuickPoster(x.path) }; th.ensureMedia(x) }      // файл нашёлся на новом месте
        .modifier(MediaActions(m: m, x: x))
    }
}
