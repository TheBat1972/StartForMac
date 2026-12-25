// «Формат объекта»: порядок, выравнивание, поворот, размер и место. Одна панель для любого объекта,
// открывается кнопкой слева от «Показать» и не закрывается, пока ею пользуются.
import SwiftUI

struct FormatButton: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        let k = e.kind, off = k == .none || e.sorting
        let tint = off ? Color.secondary : k.color
        Button { e.formatOpen.toggle() } label: {
            HStack(spacing: 5) {
                Sym(off ? "slider.horizontal.below.rectangle" : k.icon).font(.system(size: 11))
                Text(T("Формат объекта")).font(.system(size: 11.5, weight: .medium))
            }.foregroundColor(tint).padding(.horizontal, 10).frame(height: 23)
                .background(Capsule().fill(tint.opacity(e.formatOpen ? 0.24 : 0.11)))
                .overlay(Capsule().stroke(tint.opacity(off ? 0.2 : 0.45), lineWidth: 1))
                .contentShape(Capsule())
        }.buttonStyle(.plain).fixedSize().disabled(off).opacity(off ? 0.6 : 1)
            .help(Keys.help(T("Формат объекта")))
            .popover(isPresented: $e.formatOpen, arrowEdge: .bottom) { FormatPanel(e: e) }
    }
}

struct FormatPanel: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }

    private func tile(_ icon: String, _ name: String, _ tint: Color, _ f: @escaping () -> Void) -> some View {
        DropTile(icon: icon, help: T(name), tint: tint, stay: true) { e.commit(); f() }
    }
    private func row(_ icon: String, _ name: String, _ f: @escaping () -> Void) -> some View {
        Small(icon: icon, help: T(name), text: T(name), tint: Tint.gray) { e.commit(); f() }
    }
    private var line: some View { Divider().padding(.vertical, 5) }

    var body: some View {
        let k = e.kind, many = e.selection.count
        let still = [ObjectKind.table, .chart, .smartArt].contains(k)          // такие объекты не поворачиваются
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
                Sym(k.icon).font(.system(size: 14)).foregroundColor(k.color)
                Text(k == .none ? T("Выберите один объект") : k.title).font(.system(size: 13, weight: .semibold))
            }.padding(.horizontal, 6).padding(.bottom, 4)
            Group {
                DropTitle(T("Размер и положение, см"))
                SizeFields(e: e, still: still).padding(.horizontal, 6).padding(.vertical, 3)
                line
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    DropTitle(T("Порядок"))
                    HStack(spacing: 2) {
                        tile("square.3.layers.3d.top.filled", "На передний план", Tint.violet) { e.order("front") }
                        tile("square.2.stack.3d.top.filled", "Переместить вперёд", Tint.violet) { e.order("up") }
                        tile("square.2.stack.3d.bottom.filled", "Переместить назад", Tint.violet) { e.order("down") }
                        tile("square.3.layers.3d.bottom.filled", "На задний план", Tint.violet) { e.order("back") }
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    DropTitle(T("Повернуть и отразить"))
                    HStack(spacing: 2) {
                        tile("rotate.left", "Повернуть влево на 90°", Tint.violet) { e.turn("l") }
                        tile("rotate.right", "Повернуть вправо на 90°", Tint.violet) { e.turn("r") }
                        tile("arrow.left.and.right.righttriangle.left.righttriangle.right", "Отразить слева направо", Tint.teal) { e.turn("h") }
                        tile("arrow.up.and.down.righttriangle.up.righttriangle.down", "Отразить сверху вниз", Tint.teal) { e.turn("v") }
                    }.disabled(still)
                }
            }
            line
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    DropTitle(T("Выровнять"))
                    HStack(spacing: 2) {
                        tile("align.horizontal.left.fill", "Выровнять по левому краю", Tint.blue) { e.align("l") }
                        tile("align.horizontal.center.fill", "Выровнять по центру", Tint.blue) { e.align("c") }
                        tile("align.horizontal.right.fill", "Выровнять по правому краю", Tint.blue) { e.align("r") }
                        tile("align.vertical.top.fill", "Выровнять по верхнему краю", Tint.blue) { e.align("t") }
                        tile("align.vertical.center.fill", "Выровнять посередине", Tint.blue) { e.align("m") }
                        tile("align.vertical.bottom.fill", "Выровнять по нижнему краю", Tint.blue) { e.align("b") }
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    DropTitle(T("Распределить"))
                    HStack(spacing: 2) {
                        tile("distribute.horizontal.fill", "Распределить по горизонтали", Tint.teal) { e.distribute(horizontal: true) }
                        tile("distribute.vertical.fill", "Распределить по вертикали", Tint.teal) { e.distribute(horizontal: false) }
                    }.disabled(many < 3)
                }
            }
            if many > 1 || k == .group {
                line
                HStack(spacing: 8) {
                    row("square.on.square.squareshape.controlhandles", "Группировать") { e.group() }.disabled(many < 2)
                    row("square.on.square.dashed", "Разгруппировать") { e.ungroup() }.disabled(k != .group && k != .several)
                }
            }
            if k == .smartArt || k == .other || (k == .chart && e.chart == nil) {
                line
                Text(T("Содержимое этого объекта пока правится\nтолько в PowerPoint, здесь — место и размер.")).font(.system(size: 11)).foregroundColor(.secondary).padding(.horizontal, 6)
            }
        }.padding(10).fixedSize().disabled(k == .none)
    }
}
