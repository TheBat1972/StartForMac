// Панель свойств «Монтажа» (вынесена из MontageUI.swift: файл был около 5900 строк)
import SwiftUI
import AppKit
import AVKit
import UniformTypeIdentifiers

struct MontageInspector: View {
    @ObservedObject var m: MontageModel
    @State private var pathAmp = 0.2
    @State private var keyPropsOpen = false
    @State private var pathTurns = 1.0

    private func bind<V>(_ c: MClip, _ kp: WritableKeyPath<MClip, V>) -> Binding<V> {
        Binding(get: { m.clip(c.id)?[keyPath: kp] ?? c[keyPath: kp] },
                set: { v in m.editSelected { $0[keyPath: kp] = v } })
    }

    @ViewBuilder
    private func keyframeSection(_ c: MClip) -> some View {
        if m.selectedIDs.count == 1 {
            Divider()
            sectionHeader("anim", T("Анимация"))
            if isOpen("anim") {
            Button { m.addKey(c.id) } label: { Label(T("Ключ на маркере"), systemImage: "diamond") }
                .buttonStyle(MButtonStyle())
                .help(T("Запомнить положение клипа на месте красного маркера"))
            if c.hasMotion {
                let kindNames = [T("Анимация: ручные ключи"), T("Анимация: путь по фигуре"), T("Анимация: наезд или панорама"), T("Анимация: камера (вписывание)"), T("Анимация: движение титра")]
                HStack(spacing: 8) {
                    Text(kindNames[min(4, max(0, c.motionKind))]).font(.caption).foregroundColor(.secondary)
                    if c.motionKind != 0 {
                        Button(T("Сделать ручной")) { m.makeAnimManual(c.id) }
                            .buttonStyle(MButtonStyle())
                            .help(T("Рамка в кадре начнёт править ключ на маркере, а не весь путь"))
                    }
                }
                .help(c.motionKind == 0 ? T("Рамка в кадре правит ключ на маркере (или ставит новый); с ⌥ — сдвигает весь путь") : T("Рамка в кадре сдвигает и растягивает весь путь; с ⌥ — правит ключ на маркере, и анимация становится ручной"))
            }
            if c.kind == .video || c.kind == .image || c.kind == .title {
                MFrozenMenu(key: mfKey("L3466")) {
                    Button(T("Круг")) { m.applyPath(0, turns: pathTurns, amount: pathAmp) }
                    Button(T("Овал")) { m.applyPath(1, turns: pathTurns, amount: pathAmp) }
                    Button(T("Восьмёрка")) { m.applyPath(2, turns: pathTurns, amount: pathAmp) }
                    Button(T("Волна")) { m.applyPath(3, turns: pathTurns, amount: pathAmp) }
                    Button(T("Зигзаг")) { m.applyPath(4, turns: pathTurns, amount: pathAmp) }
                    Button(T("Спираль")) { m.applyPath(5, turns: pathTurns, amount: pathAmp) }
                    Button(T("Отскок")) { m.applyPath(6, turns: pathTurns, amount: pathAmp) }
                    Button(T("Облёт")) { m.applyPath(7, turns: pathTurns, amount: pathAmp) }
                } label: { Label(T("Путь по фигуре"), systemImage: "scribble.variable") }
                    .help(T("Расставить ключи по готовой траектории вокруг текущего положения"))
                HStack {
                    Text(T("Размах")).font(.caption).foregroundColor(.secondary)
                    // на уже стоящем пути ползунок сразу растягивает или сжимает его; для новой фигуры — её размах
                    Slider(value: Binding(get: { pathAmp }, set: { v in
                        let old = pathAmp
                        pathAmp = v
                        if let cc = m.clip(c.id), cc.hasMotion, old > 0 { m.scalePath(c.id, by: v / old) }
                    }), in: 0.05...0.5)
                    .help(T("Размах пути: для новой фигуры — её размер, на уже стоящем пути — растягивает или сжимает его, картинка своего размера не меняет"))
                }
                Stepper(Tf("Витков: %@", String(format: "%g", pathTurns)), value: $pathTurns, in: 0.5...8, step: 0.5).font(.caption)
            }
            if c.kind == .video || c.kind == .image || c.kind == .title {
                Button { MAnimWindow.shared.show(m) } label: { Label(T("Расширенные…"), systemImage: "slider.horizontal.3") }
                    .buttonStyle(MButtonStyle())
                    .help(T("Отдельное окно: готовые пути, плавная кривая через ключи, скорость каждого отрезка"))
            }
            if let ks = c.keys, !ks.isEmpty {
                ForEach(ks.sorted { $0.t < $1.t }) { k in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "diamond.fill").foregroundColor(.orange).font(.caption)
                            Button(mtTime(k.t)) { m.playhead = c.start + k.t }.buttonStyle(.link)
                                .help(T("Перейти к этому ключу"))
                            Button { m.setKeyTime(c.id, k.id, k.t - 0.04) } label: { Image(systemName: "chevron.left") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Ключ на кадр раньше"))
                            Button { m.setKeyTime(c.id, k.id, k.t + 0.04) } label: { Image(systemName: "chevron.right") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Ключ на кадр позже"))
                            Button { m.setKeyTime(c.id, k.id, m.playhead - c.start) } label: { Image(systemName: "scope") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Перенести ключ на маркер"))
                            if c.kind == .video || c.kind == .image {
                                Text(String(format: "x %d%%  y %d%%  %d×%d%%", Int(k.x * 100), Int(k.y * 100), Int(k.w * 100), Int(k.h * 100)))
                                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button { m.deleteKey(c.id, k.id) } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить ключ"))
                        }
                        if c.kind != .title { keyProps(c, k) }
                    }
                    .mKeyMark(abs(k.t - m.keyLocal(c)) < 0.04)
                }
                Button(T("Убрать анимацию")) { m.clearKeys(c.id) }
                Text(c.kind == .title
                     ? T("Передвиньте маркер, добавьте ключ и потяните титр или его уголки в окне просмотра — текст поедет и изменит размер от ключа к ключу.")
                     : (c.kind == .audio
                        ? T("Добавьте ключи в разных местах клипа и задайте громкость в «Свойствах ключа» — между ключами она меняется плавно.")
                        : T("Передвиньте маркер, добавьте ключ и поменяйте положение или размер рамки в окне просмотра — клип поедет от ключа к ключу.")))
                    .font(.caption).foregroundColor(.secondary)
            } else {
                Text(T("Ключевые кадры двигают и меняют размер клипа по ходу ролика."))
                    .font(.caption).foregroundColor(.secondary)
            }
            }
        }
    }

    /// Что запоминает ключ, кроме положения и размера — по группам: положение титра, картинка, цвет, резкость, звук
    @ViewBuilder
    private func keyProps(_ c: MClip, _ k: MKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.easeInOut(duration: 0.15)) { keyPropsOpen.toggle() } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                        .rotationEffect(.degrees(keyPropsOpen ? 90 : 0)).frame(width: 12)
                    Text(T("Свойства ключа"))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if keyPropsOpen {
            VStack(alignment: .leading, spacing: 4) {
                if c.kind == .title {
                    keyGroup(T("Положение"), "arrow.up.and.down.and.arrow.left.and.right", first: true)
                    keyRow("X") {
                        Slider(value: Binding(get: { k.x }, set: { v in m.editKey(c.id, k.id) { $0.x = v } }), in: 0...1)
                        Text("\(Int((k.x * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                    keyRow("Y") {
                        Slider(value: Binding(get: { k.y }, set: { v in m.editKey(c.id, k.id) { $0.y = v } }), in: 0...1)
                        Text("\(Int((k.y * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                    keyRow(T("Размер")) {
                        Slider(value: Binding(get: { k.tsize ?? c.textSize }, set: { v in m.editKey(c.id, k.id) { $0.tsize = v } }), in: 0.03...0.25)
                        Text("\(Int(((k.tsize ?? c.textSize) * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                    keyNum(c, k, T("Поворот"), \.ang, c.angle ?? 0, -180...180, pct: false, unit: "°")
                    keyGroup(T("Текст"), "textformat")
                    keyNum(c, k, T("Непрозрачность"), \.opa, c.opacity ?? 1, 0...1, pct: true)
                }
                if c.kind == .video || c.kind == .image {
                    let b = c.color ?? MColorAdj()
                    keyGroup(T("Картинка"), "photo", first: true)
                    keyNum(c, k, T("Непрозрачность"), \.opa, c.opacity ?? 1, 0...1, pct: true)
                    keyNum(c, k, T("Поворот"), \.ang, c.angle ?? 0, -180...180, pct: false, unit: "°")
                    keyGroup(T("Цвет"), "paintpalette")
                    keyNum(c, k, T("Экспозиция"), \.exp, b.exposure, -3...3, pct: false)
                    keyNum(c, k, T("Яркость"), \.bri, b.brightness, -1...1, pct: true)
                    keyNum(c, k, T("Контраст"), \.con, b.contrast, 0.2...2, pct: true)
                    keyNum(c, k, T("Чёрная точка"), \.blk, b.blackPoint, 0...0.5, pct: true)
                    keyNum(c, k, T("Белая точка"), \.wht, b.whitePoint, 0.5...1, pct: true)
                    keyNum(c, k, T("Цветность"), \.sat, b.saturation, 0...3, pct: true)
                    keyNum(c, k, T("Гамма"), \.gam, b.gamma, 0.5...2, pct: false)
                    keyNum(c, k, T("Оттенок"), \.hue, b.hue, -180...180, pct: false, unit: "°")
                    keyNum(c, k, T("Теплота"), \.warm, b.warmth, -1...1, pct: true)
                    keyNum(c, k, T("Тон"), \.tnt, b.tint, -1...1, pct: true)
                    keyGroup(T("Резкость и размытие"), "camera.filters")
                    keyNum(c, k, T("Резкость"), \.sharp, b.sharpness, 0...2, pct: false)
                    keyNum(c, k, T("Размытие"), \.blur, b.blur, 0...20, pct: false)
                }
                if c.hasOwnSound {
                    keyGroup(T("Звук"), "speaker.wave.2", first: c.kind == .audio)
                    keyRow(T("Громкость")) {
                        Slider(value: Binding(get: { min(1, k.vol ?? c.volume) }, set: { v in m.editKey(c.id, k.id) { $0.vol = v < 0.03 ? 0 : v } }), in: 0...1)     // до 100 %: больше движок просмотра не умеет
                        Text("\(Int((k.vol ?? c.volume) * 100))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                    keyRow(T("Панорама")) {
                        let pv = k.pan ?? (c.pan ?? 0)
                        Slider(value: Binding(get: { k.pan ?? (c.pan ?? 0) }, set: { v in m.editKey(c.id, k.id) { $0.pan = abs(v) < 0.04 ? 0 : v } }), in: -1...1)
                        Text(abs(pv) < 0.04 ? T("центр") : (pv < 0 ? "Л" : "П") + " \(Int(abs(pv) * 100))%")
                            .mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                        Color.clear.frame(width: 16, height: 1)
                    }
                    keyNum(c, k, T("Низкие"), \.eqL, c.eqLow ?? 0, -15...15, pct: false, unit: " dB")
                    keyNum(c, k, T("Средние"), \.eqM, c.eqMid ?? 0, -15...15, pct: false, unit: " dB")
                    keyNum(c, k, T("Высокие"), \.eqH, c.eqHigh ?? 0, -15...15, pct: false, unit: " dB")
                }
            }
            .padding(.top, 4)
            }
        }
        .font(.caption)
    }

    /// Заголовок группы в свойствах ключа: значок и название, сверху — отступ и тонкая линия (кроме первой группы)
    @ViewBuilder
    private func keyGroup(_ title: String, _ symbol: String, first: Bool = false) -> some View {
        if !first { Divider().padding(.top, 6) }
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundColor(.accentColor).frame(width: 14)
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(.primary)
        }
        .padding(.top, first ? 0 : 2).padding(.bottom, 1)
    }

    /// Строка свойства ключа: подпись в одну строку (длинная — чуть мельче), чтобы «Непрозрачность» не разрывалась
    private func keyRow<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title).lineLimit(1).minimumScaleFactor(0.7).frame(width: 82, alignment: .trailing).foregroundColor(.secondary).font(.system(size: 11.5, weight: .medium))
            content()
            Spacer(minLength: 0)
        }
    }

    /// Строка свойства ключа: показывает значение ключа (или обычное, пока ключ его не задал) и записывает только в этот ключ
    private func keyNum(_ c: MClip, _ k: MKey, _ title: String, _ kp: WritableKeyPath<MKey, Double?>, _ base: Double,
                        _ range: ClosedRange<Double>, pct: Bool, unit: String = "") -> some View {
        let val = k[keyPath: kp] ?? base
        return keyRow(title) {
            Slider(value: Binding(get: { k[keyPath: kp] ?? base }, set: { v in m.editKey(c.id, k.id) { $0[keyPath: kp] = v } }), in: range)
            Text(pct ? "\(Int((val * 100).rounded()))%" : (unit == "°" || unit == " dB" ? "\(Int(val.rounded()))\(unit)" : String(format: "%.1f", val)))
                .mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16, height: 1)
        }
    }

    // MARK: подложка титра (графическая вставка)

    /// Строка панели подложки: узкая панель, поэтому подпись переносится по словам, а содержимое сжимается по ширине
    private func plateRow<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(title).font(.callout).foregroundColor(.secondary).multilineTextAlignment(.trailing)
                .lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                .frame(width: 82, alignment: .trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func plateSlider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ set: @escaping (inout MClip, Double) -> Void) -> some View {
        plateRow(title) {
            Slider(value: Binding(get: { value }, set: { v in m.editSelected { set(&$0, v) } }), in: range)
            Text("\(Int((value * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
    }

    @ViewBuilder private func plateSection(_ c: MClip) -> some View {
        let cur = m.clip(c.id) ?? c
        let st = MPlateStyle(rawValue: cur.plate ?? "") ?? .paper
        let defHex = String(format: "0x%06X", st.defaultColor)
        Divider()
        sectionHeader("plate", T("Подложка"))
        if isOpen("plate") {
            plateRow(T("Вид")) {
                Picker("", selection: Binding<String>(get: { cur.plate ?? "" }, set: { v in m.editSelected { $0.plate = v } })) {
                    ForEach(MPlateStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden()
            }
            if st == .custom {
                plateRow(T("Картинка")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cur.plateImage.map { ($0 as NSString).lastPathComponent } ?? T("не выбрана")).font(.caption).lineLimit(1).truncationMode(.middle)
                        if let pth = cur.plateImage, !FileManager.default.fileExists(atPath: pth) {
                            Label(T("Файл не найден"), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.red)
                        }
                        Button(cur.plateImage == nil ? T("Выбрать файл…") : T("Заменить файл…")) {
                            let pn = NSOpenPanel()
                            pn.allowedContentTypes = [.image]
                            pn.allowsMultipleSelection = false
                            pn.message = T("Выберите картинку для подложки (лучше PNG с прозрачным фоном)")
                            if pn.runModal() == .OK, let u = pn.url { m.editSelected { $0.plate = "custom"; $0.plateImage = u.path } }
                        }
                    }
                }
                plateRow(T("Размер картинки")) {
                    Toggle(T("Вписать с сохранением пропорций"), isOn: Binding(get: { cur.plateFit ?? true }, set: { v in m.editSelected { $0.plateFit = v ? nil : false } }))
                }
            }
            plateRow(st == .custom ? T("Окрасить") : T("Цвет")) {
                ColorPicker("", selection: Binding(get: { Self.color(from: cur.plateColor ?? defHex) },
                                                   set: { v in m.editSelected { $0.plateColor = Self.hex(v) } }), supportsOpacity: false)
                    .labelsHidden()
                Button(T("Родной")) { m.editSelected { $0.plateColor = nil } }.disabled(cur.plateColor == nil)
            }
            if st == .custom, cur.plateColor != nil {
                plateRow(T("Способ окраски")) {
                    Picker("", selection: Binding<Bool>(get: { cur.plateSolid == true }, set: { v in m.editSelected { $0.plateSolid = v ? true : nil } })) {
                        Text(T("Тонировка")).tag(false)
                        Text(T("Заливка")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .help(T("Тонировка: цвет умножается на картинку, светлое становится цветным, тени и рисунок остаются. Заливка: вся форма картинки закрашивается одним цветом, как силуэт."))
                }
            }
            plateSlider(T("Прозрачность"), cur.plateOpacity ?? 1, 0.05...1) { $0.plateOpacity = $1 >= 0.995 ? nil : $1 }
            plateSlider(T("Неровность краёв"), (cur.plateRough ?? 1) / 2, 0...1) { $0.plateRough = $1 * 2 }
            plateSlider(T("Мягкость краёв"), cur.plateFeather ?? 0, 0...1) { $0.plateFeather = $1 < 0.01 ? nil : $1 }
            plateSlider(T("Тень"), (cur.plateShadow ?? 1) / 2, 0...1) { $0.plateShadow = $1 * 2 }
            plateSlider(T("Контур"), (cur.plateBorder ?? 0) / 0.08, 0...1) { $0.plateBorder = $1 < 0.01 ? nil : $1 * 0.08 }
            plateRow(T("Цвет контура")) {
                ColorPicker("", selection: Binding(get: { Self.color(from: cur.plateBorderColor ?? "0x000000") },
                                                   set: { v in m.editSelected { $0.plateBorderColor = Self.hex(v) } }), supportsOpacity: false)
                    .labelsHidden()
            }
        }
        Divider()
        sectionHeader("plateFrame", T("Размер и место подложки"))
        if isOpen("plateFrame") {
            plateSlider(T("Ширина"), cur.plateW ?? 0.8, 0.1...1) { $0.plateW = $1 }
            plateSlider(T("Высота"), cur.plateH ?? 0.2, 0.04...0.8) { $0.plateH = $1 }
            plateSlider(T("По горизонтали"), cur.tx ?? 0.5, 0...1) { $0.tx = $1 }
            plateSlider(T("По вертикали"), cur.ty ?? 0.5, 0...1) { $0.ty = $1 }
            Button(T("Сохранить в «Мои титры»…")) {
                if let n = mtAskName(T("Название титра"), T("Мой титр")) { m.saveUserPlate(c.id, name: n) }
            }
            .help(T("Подложка (и связанный с ней текст) попадёт в набор «Мои титры» в библиотеке титров; своя картинка копируется в папку программы"))
            Button(T("Вернуть оформление")) {
                m.editSelected {
                    $0.plateColor = nil; $0.plateOpacity = nil; $0.plateRough = nil; $0.plateBorder = nil
                    $0.plateBorderColor = nil; $0.plateShadow = nil; $0.plateFeather = nil
                }
            }
        }
    }

    /// Длительность, скорость, появление и затухание — над первым раскрывающимся разделом (у титров тоже)
    /// У корректирующего слоя и скрытия области — только длительность (появление, затухание и заезд на них не действуют)
    private func adjDuration(_ c: MClip) -> some View {
        row(T("Длительность")) {
            Stepper(value: Binding(get: { c.outPoint }, set: { v in m.editSelected { $0.outPoint = max(0.5, v) } }),
                    in: 0.5...600, step: 0.5) { Text(String(format: "%.1f", c.outPoint) + " " + T("с")) }
        }
    }

    /// Базовая часть клипа (длительность, скорость, стоп-кадр, стабилизация, разворот, появление и затухание) — свёрнутым разделом
    private func timingRows(_ c: MClip, _ sel: [MClip]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            looseRows(c, sel)
            collapsible("timing", T("Время и скорость")) { timingRowsInner(c, sel) }
        }
    }

    /// Стабилизация, появление и затухание — всегда на виду, без раздела
    @ViewBuilder
    private func looseRows(_ c: MClip, _ sel: [MClip]) -> some View {
        if sel.allSatisfy({ $0.kind == .video && $0.freeze != true }) {
            row(T("Стабилизация")) {
                Picker("", selection: Binding(get: { (m.clip(c.id) ?? c).stab ?? 0 },
                                              set: { v in m.editSelected { $0.stab = v == 0 ? nil : v } })) {
                    Text(T("Нет")).tag(0); Text(T("Слабая")).tag(1); Text(T("Средняя")).tag(2); Text(T("Сильная")).tag(3)
                }
                .labelsHidden().fixedSize()
                .help(T("Убирает дрожание камеры; изображение чуть увеличивается по краям. Сильная стабилизация дольше собирается."))
            }
        }
        row(T("Появление")) {
            Slider(value: bind(c, \.fadeIn), in: 0...10)
            Text(String(format: "%.1f", c.fadeIn)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
        row(T("Затухание")) {
            Slider(value: bind(c, \.fadeOut), in: 0...10)
            Text(String(format: "%.1f", c.fadeOut)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
    }

    @ViewBuilder
    private func timingRowsInner(_ c: MClip, _ sel: [MClip]) -> some View {
        if sel.allSatisfy({ $0.kind == .image || $0.kind == .title }) {
            row(T("Длительность")) {
                Stepper(value: Binding(get: { c.outPoint }, set: { v in m.editSelected { $0.outPoint = max(0.5, v) } }),
                        in: 0.5...600, step: 0.5) { Text(String(format: "%.1f", c.outPoint) + " " + T("с")) }
            }
        }

        if sel.allSatisfy({ $0.kind == .video || $0.kind == .audio }) {
            row(T("Скорость")) {
                // готовые значения и своя скорость (от ×0,1 до ×10); своя, если выбрана, тоже стоит в списке
                let presets = [0.25, 0.5, 1.0, 1.5, 2.0, 4.0]
                let cur = (m.clip(c.id) ?? c).speed
                MFrozenMenu(key: mfKey("sp\(cur)")) {
                    ForEach(presets, id: \.self) { v in
                        Toggle("×" + String(format: "%g", v), isOn: Binding(get: { abs(cur - v) < 0.0005 }, set: { _ in m.setSpeed(v) }))
                    }
                    if !presets.contains(where: { abs($0 - cur) < 0.0005 }) {
                        Divider()
                        Toggle("×" + String(format: "%g", cur), isOn: .constant(true))
                    }
                    Divider()
                    Button(T("Своя скорость…")) {
                        let txt = askMontageName(T("Скорость клипа: от 0,1 до 10 (например, 0,8 или 1,25)"), initial: String(format: "%g", cur).replacingOccurrences(of: ".", with: ","))
                        if let t = txt, let v = Double(t.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "×", with: "").trimmingCharacters(in: .whitespaces)) {
                            m.setSpeed(min(10, max(0.1, (v * 1000).rounded() / 1000)))
                        }
                    }
                } label: { Text("×" + String(format: "%g", cur)) }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            if sel.count == 1, c.freeze != true, !c.isRev {
                row(T("Скорость плавно")) {
                    MFrozenMenu(key: mfKey("L3740")) {
                        ForEach([2.0, 3.0, 4.0], id: \.self) { v in Button(T("Разгон до") + " ×" + String(format: "%g", v)) { m.rampSpeed(to: v) } }
                        ForEach([0.5, 0.25], id: \.self) { v in Button(T("Замедление до") + " ×" + String(format: "%g", v)) { m.rampSpeed(to: v) } }
                    } label: { Text(T("Выбрать…")) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help(T("Скорость плавно меняется от текущей до выбранной по всему клипу (клип режется на ступеньки, связанные части тоже)"))
                }
            }
            if sel.count == 1, c.freeze == true {
                row(T("Стоп-кадр")) {
                    Button(T("Убрать и склеить")) { m.removeFreeze(c.id) }
                        .help(T("Стоп-кадр убирается, остальное сдвигается назад, а разрезанный клип склеивается обратно. Длительность стоп-кадра меняется обрезкой его края на столе."))
                }
            }
            if sel.count == 1, c.kind == .video, c.freeze != true {
                row(T("Стоп-кадр")) {
                    MFrozenMenu(key: mfKey("L3756")) {
                        ForEach([1.0, 2.0, 3.0, 5.0, 10.0], id: \.self) { v in Button("\(Int(v)) " + T("с")) { m.insertFreeze(v) } }
                    } label: { Text(T("На маркере…")) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help(T("Кадр под маркером замирает на выбранное время, остальное сдвигается вправо"))
                }
            }
            if c.freeze != true { row(T("Разворот")) {
                Toggle(isOn: Binding(get: { m.clip(c.id)?.reversed == true },
                                     set: { v in m.setReversed(v) })) {
                    HStack(spacing: 4) {
                        Image(systemName: "backward.fill").font(.system(size: 10, weight: .medium)).foregroundColor(.secondary)
                        Text(T("Задом наперёд")).lineLimit(1)
                    }
                    .fixedSize()
                }
                .toggleStyle(.checkbox)
                .help(T("Клип играется задом наперёд в своих границах: место на столе, длина и обрезка те же, звук тоже идёт назад. Края обрезки меняются местами сами."))
                Spacer(minLength: 0)
            } }
        }
        if c.kind == .title, c.crawl != true { animRows(c) }
        if sel.count == 1, c.compound != nil {
            row(T("Составной клип")) {
                Button(T("Развернуть")) { m.expandCompound() }
                    .help(T("Вернуть отдельные клипы на их дорожки. Работает, если длина и скорость составного клипа не менялись."))
            }
        }
    }

    /// Анимация появления и ухода титра и подложки (заезд сбоку, масштаб текста, «стирание» подложки)
    @ViewBuilder
    private func animRows(_ c: MClip) -> some View {
        let isPlate = c.plate != nil
        let opts: [(String, String)] = [("", T("Нет")), ("left", T("Слева")), ("right", T("Справа")), ("top", T("Сверху")), ("bottom", T("Снизу")),
                                        isPlate ? ("wipe", T("Стирание")) : ("zoom", T("Масштаб"))]
        row(T("Вход")) {
            Picker("", selection: Binding(get: { c.animIn ?? "" }, set: { v in m.editSelected { $0.animIn = v.isEmpty ? nil : v } })) {
                ForEach(opts, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden().fixedSize()
                .help(T("Как титр появляется: выезжает сбоку, нарастает или, у подложки, «стирается» слева направо. Работает вместе с «Появлением» (плавным проявлением). Не действует у титров с ключевыми кадрами и у наклонной строки."))
        }
        row(T("Уход")) {
            Picker("", selection: Binding(get: { c.animOut ?? "" }, set: { v in m.editSelected { $0.animOut = v.isEmpty ? nil : v } })) {
                ForEach(opts, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden().fixedSize()
        }
        if c.animIn != nil || c.animOut != nil {
            row(T("Длительность хода")) {
                Slider(value: Binding(get: { c.animDur ?? 0.6 }, set: { v in m.editSelected { $0.animDur = abs(v - 0.6) < 0.02 ? nil : v } }), in: 0.2...2)
                Text(String(format: "%.1f", c.animDur ?? 0.6)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16, height: 1)
            }
        }
    }

    /// Ползунок сдвига центра от середины кадра: 0 — по центру (так стоит клип по умолчанию и после «Вернуть размер и место»)
    private func offsetRow(_ c: MClip, _ title: String, horizontal: Bool) -> some View {
        let value = Binding<Double>(
            get: {
                guard let cc = m.clip(c.id), let o = m.centerOffset(cc) else { return 0 }
                let v = (horizontal ? o.x : o.y) * 2
                return abs(v) < 0.005 ? 0 : min(max(v, -1), 1)
            },
            set: { v in
                let off = (abs(v) < 0.015 ? 0 : v) / 2
                if horizontal { m.setCenterOffset(c.id, x: off) } else { m.setCenterOffset(c.id, y: off) }
            })
        return row(title) {
            Slider(value: value, in: -1...1)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { value.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("По центру"))
        }
    }

    private func eqRow(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MClip, Double?>) -> some View {
        let b = Binding<Double>(
            get: { (m.clip(c.id) ?? c)[keyPath: kp] ?? 0 },
            set: { v in m.editSelected { $0[keyPath: kp] = abs(v) < 0.05 ? nil : v } })
        return row(title) {
            Slider(value: b, in: -15...15)
            Text(String(format: "%+.0f дБ", b.wrappedValue)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { b.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }

    // MARK: Звук: очистка, тембр, динамика, эффекты

    private func voiceSet(_ f: @escaping (inout MVoice) -> Void) {
        m.editSelected { var v = $0.voice ?? MVoice(); f(&v); $0.voice = v.isActive ? v : nil }
    }

    private func fxSet(_ f: @escaping (inout MAudioFx) -> Void) {
        m.editSelected { var x = $0.fx ?? MAudioFx(); f(&x); $0.fx = x.isActive ? x : nil }
    }

    private func fxSliderT(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ text: String, reset: Double? = nil, _ set: @escaping (Double) -> Void) -> some View {
        let t = text.replacingOccurrences(of: "кГц", with: T("кГц")).replacingOccurrences(of: "Гц", with: T("Гц"))
            .replacingOccurrences(of: "дБ", with: T("дБ")).replacingOccurrences(of: "мс", with: T("мс"))
        return row(title) {
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range)
            Text(t).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            if let d = reset {
                Button { set(d) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
                    .opacity(abs(value - d) > 0.0005 ? 1 : 0.35)
            } else { Color.clear.frame(width: 16, height: 1) }
        }
    }

    private func fxSlider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ fmt: String, _ set: @escaping (Double) -> Void) -> some View {
        fxSliderT(title, value, range, String(format: fmt, value), set)
    }

    @State private var noisePick: Int?

    private func subhead(_ t: String) -> some View {
        Text(t).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }

    /// Одно изменение голоса и эффектов сразу: одна запись в истории отмены
    private func soundSet(_ f: @escaping (inout MVoice, inout MAudioFx) -> Void) {
        m.editSelected {
            var v = $0.voice ?? MVoice(), x = $0.fx ?? MAudioFx()
            f(&v, &x)
            $0.voice = v.isActive ? v : nil
            $0.fx = x.isActive ? x : nil
        }
    }

    @ViewBuilder
    private func soundRows(_ c: MClip) -> some View {
        let cl = m.clip(c.id) ?? c
        let vc = cl.voice ?? MVoice(), cur = cl.fx ?? MAudioFx()
        // способы убрать шум собраны в один список: быстрые уровни, точная настройка и вычитание по образцу
        let mode = cur.profile != nil ? 5 : (cur.nr != nil ? 4 : (noisePick == 5 ? 5 : vc.noise))

        row(T("Готовые")) {
            MFrozenMenu(key: mfKey("nz\(vc.isActive)\(cur.isActive)\(mode)")) {
                Button(T("Выключить всё")) { soundSet { v, x in v = MVoice(); x = MAudioFx() } }
                Divider()
                Button(T("Чистый голос (шумодав, срез низких, мягкий компрессор)")) { soundSet { v, _ in v = MVoice(noise: 2, comp: 1, lowCut: true) } }
                Button(T("Изоляция голоса (только речь, без фона)")) { soundSet { v, _ in v = MVoice(noise: 0, comp: 1, lowCut: true, iso: true) } }
                Button(T("Радио (сильнее сжатие)")) { soundSet { v, _ in v = MVoice(noise: 2, comp: 3, lowCut: true) } }
                Divider()
                Button(T("Голос: тепло и чёткость")) {
                    soundSet { _, x in x.bands = [MEQBand(f: 120, g: 2.5, q: 0.9), MEQBand(f: 3200, g: 3, q: 1.0), MEQBand(f: 9000, g: 1.5, q: 0.8)] }
                }
                Button(T("Телефон")) {
                    soundSet { _, x in x.bands = [MEQBand(f: 300, g: -9, q: 0.5), MEQBand(f: 1800, g: 5, q: 0.8), MEQBand(f: 5000, g: -10, q: 0.5)] }
                }
                Button(T("Убрать гул и бубнение")) {
                    soundSet { _, x in x.bands = [MEQBand(f: 100, g: -6, q: 1.2), MEQBand(f: 350, g: -3, q: 1.0)] }
                }
            } label: { Text(vc.isActive || cur.isActive ? T("Включены") : T("Выбрать…")) }
                .menuStyle(.borderlessButton).fixedSize()
                .help(T("Готовые настройки звука: обработка голоса и эквалайзер. Работают в просмотре и в готовом файле."))
        }

        subhead(T("Очистка"))
        row(T("Шум")) {
            Picker("", selection: Binding(get: { mode }, set: { v in
                noisePick = v == 5 ? 5 : nil
                soundSet { vo, x in
                    vo.noise = (1...3).contains(v) ? v : 0
                    x.nr = v == 4 ? (x.nr ?? 15) : nil
                    if v != 5 { x.profile = nil }
                }
            })) {
                Text(T("Нет")).tag(0); Text(T("Слабый")).tag(1); Text(T("Средний")).tag(2); Text(T("Сильный")).tag(3)
                Text(T("Точная настройка")).tag(4); Text(T("По образцу")).tag(5)
            }.labelsHidden().fixedSize()
        }
        if mode == 4, let nr = cur.nr {
            fxSlider(T("Сила"), nr, 1...40, "%.0f дБ") { v in fxSet { $0.nr = v } }
            fxSlider(T("Уровень шума"), cur.nf, -80...(-20), "%.0f дБ") { v in fxSet { $0.nf = v } }
        }
        if mode == 5 {
            row(T("Образец")) {
                MFrozenMenu(key: mfKey("pr\(cur.profile != nil)")) {
                    Button(T("Между метками «вход» и «выход»")) { m.captureNoise(c.id, kind: 0) }
                    Button(T("Первая секунда клипа")) { m.captureNoise(c.id, kind: 1) }
                    Button(T("Секунда от маркера")) { m.captureNoise(c.id, kind: 2) }
                } label: { Text(cur.profile != nil ? T("Образец взят") : T("Взять образец…")) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(T("Выделите участок, где слышен только шум (комната, гул, шипение), и программа вычтет именно этот шум из всего клипа"))
            }
            if cur.profile != nil {
                fxSlider(T("Сила"), cur.profileAmount, 0...1, "%.2f") { v in fxSet { $0.profileAmount = v } }
            }
        }
        row("") { Toggle(T("Срез низких (гул, вздохи)"), isOn: Binding(get: { vc.lowCut }, set: { v in voiceSet { $0.lowCut = v } })).toggleStyle(.checkbox) }
        row("") {
            Toggle(T("Изоляция голоса"), isOn: Binding(get: { vc.iso == true }, set: { v in voiceSet { $0.iso = v ? true : nil } })).toggleStyle(.checkbox)
                .help(T("Оставляет речь и убирает фон: срез всего, что вне полосы голоса, шумоподавление и «ворота», закрывающие шум между словами. Сильнее обычного шумоподавления; если обрезает тихие слова — выключите."))
        }

        subhead(T("Тембр"))
        Group {
            eqRow(c, T("Низкие"), \.eqLow).disabled(c.animEqL)
            eqRow(c, T("Средние"), \.eqMid).disabled(c.animEqM)
            eqRow(c, T("Высокие"), \.eqHigh).disabled(c.animEqH)
        }
        ForEach(Array(cur.bands.enumerated()), id: \.element.id) { i, b in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(T("Полоса") + " \(i + 1)").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button { fxSet { if i < $0.bands.count { $0.bands.remove(at: i) } } } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).foregroundColor(.secondary).help(T("Убрать полосу"))
                }
                fxSliderT(T("Частота"), log10(b.f), log10(20)...log10(20000), b.f >= 1000 ? String(format: "%.1f кГц", b.f / 1000) : String(format: "%.0f Гц", b.f)) { v in fxSet { if i < $0.bands.count { $0.bands[i].f = pow(10, v) } } }
                fxSlider(T("Усиление"), b.g, -18...18, "%+.1f дБ") { v in fxSet { if i < $0.bands.count { $0.bands[i].g = v } } }
                fxSlider(T("Добротность"), b.q, 0.2...8, "%.1f") { v in fxSet { if i < $0.bands.count { $0.bands[i].q = v } } }
            }
        }
        if cur.bands.count < 6 {
            row("") { Button(T("Добавить полосу эквалайзера")) { fxSet { if $0.bands.count < 6 { $0.bands.append(MEQBand()) } } }.controlSize(.small) }
        }

        subhead(T("Динамика"))
        row(T("Компрессор")) {
            Picker("", selection: Binding(get: { vc.comp }, set: { v in voiceSet { $0.comp = v } })) {
                Text(T("Нет")).tag(0); Text(T("Мягкий")).tag(1); Text(T("Средний")).tag(2); Text(T("Сильный")).tag(3)
            }.labelsHidden().fixedSize()
        }
        row(T("Ограничитель")) {
            Toggle("", isOn: Binding(get: { cur.limit != nil }, set: { v in fxSet { $0.limit = v ? -3 : nil } })).toggleStyle(.checkbox).labelsHidden()
        }
        if let l = cur.limit {
            fxSlider(T("Потолок"), l, -24...0, "%.1f дБ") { v in fxSet { $0.limit = v } }
        }

        subhead(T("Эффекты"))
        row(T("Эхо")) {
            Toggle("", isOn: Binding(get: { cur.echoMs != nil }, set: { v in fxSet { $0.echoMs = v ? 300 : nil } })).toggleStyle(.checkbox).labelsHidden()
        }
        if let e = cur.echoMs {
            fxSlider(T("Задержка"), e, 20...1000, "%.0f мс") { v in fxSet { $0.echoMs = v } }
            fxSlider(T("Повторы"), cur.echoDecay, 0.05...0.9, "%.2f") { v in fxSet { $0.echoDecay = v } }
        }
        row(T("Реверберация")) {
            Picker("", selection: Binding(get: { cur.reverb }, set: { v in fxSet { $0.reverb = v } })) {
                Text(T("Нет")).tag(0); Text(T("Комната")).tag(1); Text(T("Зал")).tag(2); Text(T("Собор")).tag(3)
            }.labelsHidden().fixedSize()
        }
        if cur.reverb > 0 {
            fxSlider(T("Сила"), cur.reverbMix, 0.05...1, "%.2f") { v in fxSet { $0.reverbMix = v } }
        }
    }

    // MARK: Кеинг

    private static var colorSampler: NSColorSampler?

    /// Строка кеинга: подпись над элементами, на всю ширину панели (в узкой панели строка с подписью слева расползается)
    @ViewBuilder
    private func keyBlock<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !title.isEmpty { Text(title).font(.caption).foregroundColor(.secondary) }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func keyingOf(_ c: MClip) -> MKeying? { m.clip(c.id)?.keying }
    private func setKeying(_ f: @escaping (inout MKeying) -> Void) {
        m.editSelected { var k = $0.keying ?? MKeying(); f(&k); $0.keying = k }
    }
    private func keyColor(_ hex: String) -> Color {
        let v = Int(hex, radix: 16) ?? 0
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }

    private func keySlider(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MKeying, Double>, _ range: ClosedRange<Double>, _ def: Double,
                           pct: Bool = true, help: String) -> some View {
        let b = Binding<Double>(get: { (keyingOf(c) ?? MKeying())[keyPath: kp] }, set: { v in setKeying { $0[keyPath: kp] = v } })
        let v = b.wrappedValue
        return keyBlock(title) {
            Slider(value: b, in: range)
            Text(pct ? "\(Int((v * 100).rounded()))%" : String(format: "%.1f", v)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { b.wrappedValue = def } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
        .help(help)
    }

    private func maskSet(_ f: @escaping (inout MAutoMask) -> Void) {
        m.editSelected { if var a = $0.amask { f(&a); $0.amask = a } }
    }

    /// Настройки, общие для автоматической и ручной маски
    @ViewBuilder
    private func maskSettings(_ am: MAutoMask) -> some View {
        row(T("Фон")) {
            Picker("", selection: Binding<Int>(get: { am.mode }, set: { v in maskSet { $0.mode = v } })) {
                ForEach(0..<MAutoMask.names.count, id: \.self) { Text(T(MAutoMask.names[$0])).tag($0) }
            }.labelsHidden().fixedSize()
        }
        if am.mode == 4 {
            fxSliderT(T("Экспозиция"), am.cExp, -2...2, String(format: "%+.1f", am.cExp), reset: 0) { v in maskSet { $0.cExp = v } }
            fxSliderT(T("Цветность"), am.cSat, 0...2, "\(Int((am.cSat * 100).rounded()))%", reset: 1) { v in maskSet { $0.cSat = v } }
            fxSliderT(T("Теплота"), am.cWarm, -1...1, "\(Int((am.cWarm * 100).rounded()))%", reset: 0) { v in maskSet { $0.cWarm = v } }
        } else if am.mode != 0 && am.mode != 5 {
            fxSliderT(T("Сила"), am.amount, 0...1, "\(Int((am.amount * 100).rounded()))%", reset: 0.7) { v in maskSet { $0.amount = v } }
        }
        fxSliderT(T("Край"), Double(am.grow), -6...6, am.grow == 0 ? T("как есть") : (am.grow > 0 ? "+\(am.grow)" : "\(am.grow)"), reset: 0) { v in maskSet { $0.grow = Int(v.rounded()) } }
            .help(T("Сжать (минус) или расширить (плюс) границу маски: убирает ореол по контуру или возвращает срезанные волосы."))
        fxSliderT(T("Мягкость края"), am.feather, 0...1, "\(Int((am.feather * 100).rounded()))%", reset: 0.3) { v in maskSet { $0.feather = v } }
        row("") {
            Toggle(T("Инвертировать (эффект на самом объекте)"), isOn: Binding(get: { am.invert }, set: { v in maskSet { $0.invert = v } })).toggleStyle(.checkbox)
                .help(T("Эффект действует на человека или предмет, а фон остаётся как есть: например, размыть лицо или номер."))
        }
    }

    @ViewBuilder
    private func handMaskSection(_ c: MClip) -> some View {
        if c.kind == .video && c.freeze != true {
            collapsible("handmask", T("Ручная маска")) { MHandMaskPanel(m: m, id: c.id, settings: { am in AnyView(VStack(alignment: .leading, spacing: 10) { maskSettings(am) }) }) }
        }
    }

    @ViewBuilder
    private func autoMaskSection(_ c: MClip) -> some View {
        if c.kind == .video && c.freeze != true {
            Divider()
            collapsible("automask", T("Автоматическая маска")) {
                let cur = m.clip(c.id) ?? c
                if let am = cur.amask, !am.dir.isEmpty {
                    if cur.activeMask?.dir.isEmpty != false {
                        Text(T("Клип длиннее обработанного куска, развёрнут, или кадры маски удалены: маска не действует.")).font(.caption).foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    maskSettings(am)
                    Text(String(format: T("Найдено: %@%@%@"), am.people ? T("только люди") : T("люди и предметы"), am.picked ? ", " + T("один объект") : "", am.area ? ", " + T("в рамке") : ""))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                let hasAuto = cur.amask?.dir.isEmpty == false
                HStack(spacing: 8) {
                    Button { m.openAutoMaskPanel() } label: { Label(hasAuto ? T("Объект и фигура…") : T("Сделать маску…"), systemImage: "person.crop.rectangle") }
                        .buttonStyle(MButtonStyle()).disabled(!m.canAutoMask || m.busyText != nil)
                        .help(T("Покажет кадр клипа: зелёной кистью отметьте нужных людей и предметы, красной — ненужных. Программа найдёт их в кадрах клипа (до 3 минут). Фон потом можно убрать, размыть, сделать чёрно-белым или затемнить. Кеинг и цвет остаются как были."))
                    if hasAuto {
                        Button(T("Убрать маску")) { m.removeAutoMask() }
                    }
                }
                Text(T("Зачем это нужно: маска отделяет человека или предмет от фона и сама следует за ним. Клип с убранным фоном можно положить на дорожку выше: под ним будет виден другой фон или копия этого же клипа с размытием или другим цветом. Так получаются движущиеся маски."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func keyingSection(_ c: MClip) -> some View {
        Divider()
        collapsible("keying", T("Кеинг (вырезание фона)")) {
            let kg = keyingOf(c)
            keyBlock("") {
                Toggle(T("Вырезать фон"), isOn: Binding(get: { keyingOf(c)?.on ?? false }, set: { on in setKeying { $0.on = on } }))
                    .toggleStyle(.checkbox)
                    .help(T("Включает или выключает только само вырезание: настройки ниже остаются и доступны всегда. Фон выбранного цвета становится прозрачным (хромакей), под клипом видно то, что лежит на дорожках ниже. Не связан с ключевыми кадрами: настройки одни на весь клип."))
            }
            do {
                let k = kg ?? MKeying()
                keyBlock(T("Цвет фона")) {
                    HStack(spacing: 5) {
                        ForEach(0..<MKeying.presets.count, id: \.self) { i in
                            let pr = MKeying.presets[i]
                            Circle().fill(keyColor(pr.hex)).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Color.primary.opacity(0.35), lineWidth: 1))
                                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2.5).padding(-3).opacity(k.color.uppercased() == pr.hex ? 1 : 0))
                                .contentShape(Circle())
                                .onTapGesture { setKeying { $0.color = pr.hex } }
                                .help(T(pr.name))
                        }
                        Spacer(minLength: 0)
                    }
                }
                keyBlock("") {
                    HStack(spacing: 8) {
                        Button {
                            // пипетка: цвет любой точки экрана, в том числе из окна просмотра
                            NSApp.activate(ignoringOtherApps: true)
                            let sampler = NSColorSampler()
                            Self.colorSampler = sampler
                            sampler.show { picked in
                                Self.colorSampler = nil
                                guard let col = picked?.usingColorSpace(.sRGB) else { return }
                                let hex = String(format: "%02X%02X%02X", Int((col.redComponent * 255).rounded()), Int((col.greenComponent * 255).rounded()), Int((col.blueComponent * 255).rounded()))
                                setKeying { $0.color = hex }
                            }
                        } label: { Label(T("Пипетка"), systemImage: "eyedropper") }
                            .buttonStyle(MButtonStyle()).controlSize(.small)
                            .help(T("Взять цвет фона с экрана: щёлкните по фону в окне просмотра. Esc — отмена."))
                        ColorPicker("", selection: Binding(get: { keyColor(keyingOf(c)?.color ?? "00B140") },
                                                           set: { col in
                                                               guard let n = NSColor(col).usingColorSpace(.sRGB) else { return }
                                                               let hex = String(format: "%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
                                                               setKeying { $0.color = hex }
                                                           }), supportsOpacity: false)
                            .labelsHidden().frame(width: 44).help(T("Выбрать цвет вручную"))
                        Text("#" + k.color.uppercased()).font(.caption.monospaced()).foregroundColor(.secondary)
                        Spacer(minLength: 0)
                    }
                }
                keyBlock(T("Метод")) {
                    Picker("", selection: Binding(get: { keyingOf(c)?.rgbMode ?? false }, set: { v in setKeying { $0.rgbMode = v } })) {
                        Text(T("По цветности")).tag(false)
                        Text("RGB").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .help(T("По цветности (YUV) лучше для видео с зелёным или синим экраном. RGB — для ровных цветных фонов и картинок."))
                }
                keySlider(c, T("Допуск"), \.similarity, 0.01...0.5, 0.05, help: T("Насколько цвет может отличаться от выбранного и всё равно вырезаться. Больше — вырезается больше, но можно задеть предмет."))
                keySlider(c, T("Мягкость края"), \.blend, 0...0.5, 0.08, help: T("Плавный переход между вырезанным и оставшимся: убирает рваный край."))
                keySlider(c, T("Подавление отсвета"), \.despill, 0...1, 0.10, help: T("Убирает зелёный или синий отсвет фона на краях и волосах предмета."))
                keyBlock(T("Сжатие края")) {
                    Stepper(value: Binding(get: { keyingOf(c)?.shrink ?? 0 }, set: { v in setKeying { $0.shrink = v } }), in: 0...6) {
                        Text("\(k.shrink) px").mNum(10.5)
                    }
                    .help(T("Подтачивает край предмета на несколько пикселей: убирает светлую кайму."))
                }
                keySlider(c, T("Растушёвка края"), \.feather, 0...8, 0, pct: false, help: T("Размывает край предмета, чтобы он естественно вписался в новый фон."))
                keyBlock("") {
                    Toggle(T("Показать маску"), isOn: Binding(get: { keyingOf(c)?.showMask ?? false }, set: { v in setKeying { $0.showMask = v } }))
                        .toggleStyle(.checkbox)
                        .help(T("Показывает маску: белое остаётся, чёрное вырезано. Так проще подбирать допуск и край. Перед выводом в файл выключите."))
                }
                Text(T("Совет: подберите допуск, включив «Показать маску», затем выключите её."))
                    .font(.caption).foregroundColor(.secondary)
                Button(T("Сбросить кеинг")) { m.editSelected { var n = MKeying(); n.on = $0.keying?.on ?? false; $0.keying = n } }
            }
        }
    }

    private func colorRow(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MColorAdj, Double>,
                          _ range: ClosedRange<Double>, _ def: Double, pct: Bool, unit: String = "") -> some View {
        let b = Binding<Double>(
            get: { (m.clip(c.id)?.color ?? MColorAdj())[keyPath: kp] },
            set: { v in m.editSelected { var k = $0.color ?? MColorAdj(); k[keyPath: kp] = v; $0.color = k.isActive ? k : nil } })
        let v = b.wrappedValue
        let text = pct ? "\(Int((v * 100).rounded()))%" : String(format: "%.1f", v) + unit
        return row(title) {
            Slider(value: b, in: range)
            Text(text).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Button { b.wrappedValue = def } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }

    private func cropRow(_ c: MClip, _ title: String, _ kp: WritableKeyPath<MCrop, Double>) -> some View {
        let b = Binding<Double>(
            get: { (m.clip(c.id).flatMap { m.cropAt($0) } ?? MCrop())[keyPath: kp] },
            set: { v in m.editSelected { m.editCrop(&$0) { $0[keyPath: kp] = v } } })
        return row(title) {
            Slider(value: b, in: 0...0.8)
            Text("\(Int(b.wrappedValue * 100))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            Color.clear.frame(width: 16, height: 1)
        }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true).frame(width: 82, alignment: .trailing).foregroundColor(.secondary).font(.system(size: 11.5, weight: .medium))
            content()
            Spacer(minLength: 0)
        }
    }

    /// Основные цвета титров: имя для ffmpeg, цвет в интерфейсе, подсказка
    private let colors: [(String, Color, String)] = [
        ("white", .white, T("Белый")), ("black", .black, T("Чёрный")), ("gray", .gray, T("Серый")),
        ("red", .red, T("Красный")), ("orange", .orange, T("Оранжевый")), ("yellow", .yellow, T("Жёлтый")),
        ("lime", Color(red: 0.2, green: 0.9, blue: 0.2), T("Салатовый")), ("green", Color(red: 0, green: 0.5, blue: 0), T("Зелёный")),
        ("cyan", .cyan, T("Голубой")), ("blue", .blue, T("Синий")), ("navy", Color(red: 0, green: 0, blue: 0.5), T("Тёмно-синий")),
        ("purple", .purple, T("Фиолетовый")), ("magenta", Color(red: 1, green: 0, blue: 1), T("Пурпурный")),
        ("pink", .pink, T("Розовый")), ("brown", .brown, T("Коричневый")), ("gold", Color(red: 1, green: 0.84, blue: 0), T("Золотой"))]

    private static func color(from name: String) -> Color {
        if name.hasPrefix("0x"), let v = UInt32(name.dropFirst(2), radix: 16) {
            return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
        }
        return .white
    }

    private static func hex(_ c: Color) -> String {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
        return String(format: "0x%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
    }

    /// Раскрытые разделы панели свойств запоминаются между запусками; по умолчанию все свёрнуты
    @AppStorage("montageInspectorOpen") private var openRaw = ""
    @State private var justOpened: String?          // только что раскрытый раздел — к нему прокручивается панель
    private func isOpen(_ key: String) -> Bool { openRaw.split(separator: ",").contains(Substring(key)) }
    private func toggleSection(_ key: String) {
        var parts = openRaw.split(separator: ",").map(String.init)
        if let i = parts.firstIndex(of: key) { parts.remove(at: i) } else { parts.append(key) }
        withAnimation(.easeInOut(duration: 0.22)) { openRaw = parts.joined(separator: ",") }
        justOpened = parts.contains(key) ? key : nil
    }
    private static let sectionSymbols: [String: String] = [
        "timing": "timer", "text": "textformat", "color": "paintpalette", "crop": "crop", "anim": "diamond",
        "sound": "speaker.wave.2", "transition": "square.on.square", "frame": "aspectratio", "keying": "wand.and.stars", "automask": "person.crop.rectangle", "handmask": "hand.draw"]
    /// Цвета значков разделов — в стиле значков категорий главного меню; один раздел везде одного цвета
    private static let sectionColors: [String: Color] = [
        "timing": Color(red: 0.50, green: 0.55, blue: 0.62),
        "text": Color(red: 0.45, green: 0.35, blue: 0.85), "color": Color(red: 0.92, green: 0.35, blue: 0.55),
        "crop": Color(red: 0.96, green: 0.55, blue: 0.10), "anim": Color(red: 0.90, green: 0.25, blue: 0.25),
        "sound": Color(red: 0.25, green: 0.70, blue: 0.40), "transition": Color(red: 0.20, green: 0.65, blue: 0.85),
        "frame": Color(red: 0.04, green: 0.40, blue: 0.95), "keying": Color(red: 0.20, green: 0.72, blue: 0.55),
        "automask": Color(red: 0.55, green: 0.40, blue: 0.85), "handmask": Color(red: 0.16, green: 0.65, blue: 0.72)]
    private func sectionHeader(_ key: String, _ title: String) -> some View {
        let open = isOpen(key)
        let tint = Self.sectionColors[key] ?? Color.gray
        return Button { toggleSection(key) } label: {
            HStack(spacing: 7) {
                Image(systemName: Self.sectionSymbols[key] ?? "square.grid.2x2")
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(LinearGradient(colors: [tint, tint.opacity(0.78)], startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.32), Color.black.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
                    .frame(width: 22)
                Text(title).font(.system(size: 12, weight: .semibold)).tracking(0.1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .foregroundColor(open ? tint : .secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .animation(.spring(response: 0.28, dampingFraction: 0.78), value: open)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(MSectionHeaderStyle(open: open, tint: tint))
        .help(isOpen(key) ? T("Свернуть раздел") : T("Развернуть раздел"))
        .id("section-" + key)          // по этой метке панель прокручивается к раскрытому разделу
    }
    @ViewBuilder
    private func collapsible<Content: View>(_ key: String, _ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(key, title)
            if isOpen(key) {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .padding(.leading, 7)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill((Self.sectionColors[key] ?? Color.gray).opacity(0.38)).frame(width: 2).padding(.vertical, 2)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }

    /// Сброс свойств выбранных клипов к исходным (после подтверждения): место на столе, обрезка по файлу, скорость и текст титров не трогаются
    private func confirmResetProps() {
        let cnt = m.selectedClips.count
        let al = NSAlert()
        al.messageText = T("Сбросить свойства?")
        al.informativeText = cnt > 1 ? String(format: T("Все свойства выбранных клипов (%d) вернутся к исходным значениям: цвет, эффекты, размер и положение, анимация, звук, переходы."), cnt)
            : T("Все свойства клипа вернутся к исходным значениям: цвет, эффекты, размер и положение, анимация, звук, переходы.")
        al.alertStyle = .warning
        al.addButton(withTitle: T("Сбросить"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        m.editSelected { c in
            c.volume = 1; c.eqLow = nil; c.eqMid = nil; c.eqHigh = nil; c.normalize = nil; c.gainDB = nil; c.normGain = nil
            c.stab = nil; c.voice = nil; c.fx = nil; c.pan = nil; c.muted = false; c.fadeIn = 0; c.fadeOut = 0
            c.transition = .none; c.transitionDur = nil; c.transitionMask = nil; c.transitionMaskLight = nil
            c.scale = 1; c.pos = 4; c.crop = nil; c.color = nil
            c.keys = nil; c.keyEase = nil; c.animKind = nil; c.pathSpline = nil; c.linearKeys = nil; c.box = nil
            c.blendMode = nil; c.opacity = nil; c.posX = nil; c.posY = nil; c.angle = nil; c.rot = nil; c.flipH = nil; c.flipV = nil
            c.hide = nil; c.keying = nil; c.amask = nil; c.quad = nil; c.animIn = nil; c.animOut = nil; c.animDur = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // заголовок и кнопки закреплены, прокручивается только содержимое ниже
            VStack(alignment: .leading, spacing: 10) {
            HStack {
                MZoneTitle(title: T("Свойства"), symbol: "slider.horizontal.3")
                Spacer()
                if m.selected != nil {
                    // значками, а не словами: заголовок панели не переносится в узком окне
                    Button { confirmResetProps() } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(MButtonStyle()).controlSize(.small)
                        .foregroundColor(.accentColor)
                        .help(T("Сбросить") + ": " + T("Вернуть все свойства выбранных клипов к исходным значениям"))
                    Button { openRaw = "" } label: { Image(systemName: "rectangle.compress.vertical") }
                        .buttonStyle(MButtonStyle()).controlSize(.small)
                        .foregroundColor(.accentColor)
                        .help(T("Свернуть все") + ": " + T("Свернуть все разделы панели свойств"))
                }
            }
                Divider()
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let c = m.selected {
                            clipControls(c)
                        } else {
                            Text(T("Выберите клип на дорожке, чтобы изменить его свойства.")).foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
                // раскрытый раздел поднимается вверх панели, чтобы его содержимое было видно; прокрутка идёт вместе с раскрытием
                .onChange(of: justOpened) { key in
                    guard let key = key else { return }
                    DispatchQueue.main.async {                       // следующий проход: содержимое раздела уже в разметке
                        withAnimation(.easeInOut(duration: 0.22)) { proxy.scrollTo("section-" + key, anchor: .top) }
                        justOpened = nil
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func clipControls(_ c: MClip) -> some View {
        let sel = m.selectedClips
        let single = sel.count <= 1
        if single {
            Text(c.hide != nil ? T("Скрытие области") : c.adj == true ? T("Корректирующий слой") : c.kind == .title ? T("Титр") : c.name).font(.headline).lineLimit(2)
            HStack {
                Text(T("Начало") + " " + mtTime(c.start) + "  ·  " + T("длина") + " " + mtTime(c.duration))
                    .font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 4)
                Toggle(T("Выкл."), isOn: Binding(get: { m.clip(c.id)?.off == true },
                                                set: { v in m.editSelected { $0.off = v ? true : nil } }))
                    .toggleStyle(.checkbox).font(.caption)
                    .help(T("Выключить клип: картинка исчезает (на столе клип темнеет), звук не играет. Клип остаётся на месте, его можно включить обратно."))
            }
        } else {
            Text(T("Выбрано клипов") + ": \(sel.count)").font(.headline)
            Text(T("Показаны только общие свойства, правка применяется ко всем выбранным."))
                .font(.caption).foregroundColor(.secondary)
        }
        if single && m.missingPaths.contains(c.path) {
            Label(T("Файл не найден"), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.red)
            Button(T("Найти файл…")) { m.relinkAsk(c.path) }
        }
        if single && c.linkID != nil {
            VStack(alignment: .leading, spacing: 3) {
                Label(T("Связан с") + ":", systemImage: "link").font(.caption).foregroundColor(.red)
                ForEach(m.linkedNames(c.id), id: \.self) { Text($0).font(.caption).foregroundColor(.secondary).lineLimit(1) }
                Button(T("Отвязать")) { m.unlinkSelected() }
            }
        }

        if single, c.adj == true, let hd = c.hide {
            adjDuration(c)
            hideSection(c, hd)
        } else if single, c.adj == true {
            adjDuration(c)
            adjustmentSection(c)
        } else if single, c.plate != nil {
            timingRows(c, sel)
            plateSection(c)
        } else if sel.allSatisfy({ $0.kind == .title }) && !sel.allSatisfy({ $0.adj != true && $0.plate == nil && $0.hide == nil }) {
            // смесь обычных титров, корректирующих слоёв, скрытия области и значков: общее у них только длительность
            timingRows(c, sel)
        } else if sel.allSatisfy({ $0.kind == .title }) {
            if single {
                TextEditor(text: bind(c, \.text)).frame(height: 62)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.2)))
            }
            timingRows(c, sel)
            collapsible("text", T("Текст")) {
            row(T("Шрифт")) {
                Picker("", selection: Binding<String>(
                    get: { m.clip(c.id)?.fontName ?? "" },
                    set: { v in m.editSelected { $0.fontName = v.isEmpty ? nil : v } })) {
                    Text(T("Стандартный")).tag("")
                    ForEach(MFonts.families, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
            row(T("Начертание")) {
                Toggle(isOn: Binding(get: { m.clip(c.id)?.bold ?? false },
                                     set: { v in m.editSelected { $0.bold = v ? true : nil } })) {
                    Text("B").bold().frame(width: 16)
                }
                .toggleStyle(.button).help(T("Жирный"))
                Toggle(isOn: Binding(get: { m.clip(c.id)?.italic ?? false },
                                     set: { v in m.editSelected { $0.italic = v ? true : nil } })) {
                    Text("I").italic().frame(width: 16)
                }
                .toggleStyle(.button).help(T("Курсив"))
                Toggle(isOn: Binding(get: { m.clip(c.id)?.shadow ?? true },
                                     set: { v in m.editSelected { $0.shadow = v ? nil : false } })) {
                    Text(T("Тень")).frame(minWidth: 30)
                }
                .toggleStyle(.button).help(T("Тень под текстом"))
            }
            row(T("Выравнивание")) {
                Picker("", selection: Binding<Int>(
                    get: { m.clip(c.id)?.textAlign ?? 0 },
                    set: { v in m.editSelected { $0.textAlign = v == 0 ? nil : v } })) {
                    Image(systemName: "text.alignleft").tag(0).help(T("По левому краю"))
                    Image(systemName: "text.aligncenter").tag(1).help(T("По центру"))
                    Image(systemName: "text.alignright").tag(2).help(T("По правому краю"))
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help(T("Выравнивание строк, если текст в несколько строк"))
            }
            row(T("Цвет")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<2, id: \.self) { rowIndex in
                        HStack(spacing: 5) {
                            ForEach(Array(colors.enumerated()).filter { $0.offset / 8 == rowIndex }, id: \.element.0) { e in
                                let item = e.element
                                Button { m.editSelected { $0.textColor = item.0 } } label: {
                                    Circle().fill(item.1).frame(width: 17, height: 17)
                                        .overlay(Circle().stroke(c.textColor == item.0 ? Color.accentColor : Color.gray.opacity(0.5),
                                                                 lineWidth: c.textColor == item.0 ? 3 : 1))
                                }
                                .buttonStyle(.plain).help(item.2)
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        ColorPicker(T("Другой цвет"), selection: Binding(
                            get: { Self.color(from: m.clip(c.id)?.textColor ?? c.textColor) },
                            set: { v in m.editSelected { $0.textColor = Self.hex(v) } }), supportsOpacity: false)
                            .labelsHidden()
                        Text(T("Другой цвет")).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            }
            Divider()
            sectionHeader("frame", T("Размер и место"))
            if isOpen("frame") {
                let st = m.titleState(c, local: m.keyLocal(c))
                Button(T("Вернуть настройки")) { if let id = m.selection { m.resetGeometry(id) } }
                    .disabled(!(c.tx != nil || c.ty != nil || c.textPos != 7 || abs(c.textSize - 0.08) > 0.0005 || c.angle != nil || c.keys?.isEmpty == false))
                row(T("Размер")) {
                    Slider(value: Binding(get: { st.size }, set: { v in m.editSelected { m.applyTitleState(&$0, size: v) } }), in: 0.03...0.25)
                    Text("\(Int((st.size * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("По горизонтали")) {
                    Slider(value: Binding(get: { (st.fx - 0.5) * 2 },
                                          set: { v in m.editSelected { m.applyTitleState(&$0, fx: 0.5 + (abs(v) < 0.03 ? 0 : v) / 2) } }), in: -1...1)
                    Text("\(Int(((st.fx - 0.5) * 200).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("По вертикали")) {
                    Slider(value: Binding(get: { (st.fy - 0.5) * 2 },
                                          set: { v in m.editSelected { m.applyTitleState(&$0, fy: 0.5 + (abs(v) < 0.03 ? 0 : v) / 2) } }), in: -1...1)
                    Text("\(Int(((st.fy - 0.5) * 200).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("Поворот")) {
                    Slider(value: Binding(get: { m.angleAt(c) }, set: { v in m.setAngle(c.id, abs(v) < 1.5 ? 0 : v.rounded()) }), in: -180...180)
                    Text("\(Int(m.angleAt(c).rounded()))°").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("Место")) {
                    PosGrid(value: Binding(get: { min(2, Int((st.fx * 2).rounded())) + 3 * min(2, Int((st.fy * 2).rounded())) },
                                           set: { v in m.editSelected { m.applyTitleState(&$0, fx: Double(v % 3) / 2, fy: Double(v / 3) / 2) } }))
                }
            }
            keyframeSection(c)
        }

        // у видео и картинок порядок: переход, время и скорость, цвет, звук, анимация, дальше остальное
        if sel.allSatisfy({ $0.kind == .video || $0.kind == .image }) {
            looseRows(c, sel)                               // стабилизация, появление и затухание — над блоками
            transitionSection(c, sel)
            collapsible("timing", T("Время и скорость")) { timingRowsInner(c, sel) }
            colorSection(c, sel)
            if sel.allSatisfy({ $0.kind == .video && $0.hasAudio }) { Divider() }
            soundSection(c, sel)
            keyframeSection(c)
            frameSection(c, sel)
            imageFxSection(c)
            keyingSection(c)
            autoMaskSection(c)
            handMaskSection(c)
        } else {
            if !sel.allSatisfy({ $0.kind == .title }) { timingRows(c, sel) }
            soundSection(c, sel)
            if sel.allSatisfy({ $0.kind == .audio }) { keyframeSection(c) }
        }
    }

    @ViewBuilder
    private func soundSection(_ c: MClip, _ sel: [MClip]) -> some View {
        if sel.allSatisfy({ ($0.kind == .video && $0.hasAudio) || $0.kind == .audio }) {
            sectionHeader("sound", T("Звук"))
        }
        if isOpen("sound"), sel.allSatisfy({ $0.kind == .video && $0.hasAudio }) {
            row("") { Toggle(T("Без звука"), isOn: bind(c, \.muted)).toggleStyle(.checkbox) }
        }
        if isOpen("sound"), sel.allSatisfy({ ($0.kind == .video && $0.hasAudio) || $0.kind == .audio }) {
            row(T("Громкость")) {
                Slider(value: Binding(get: { min(1, c.volume) }, set: { v in bind(c, \.volume).wrappedValue = v < 0.03 ? 0 : v }), in: 0...1)     // до 100 %: больше движок просмотра не умеет
                Text("\(Int(c.volume * 100))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16, height: 1)
            }
            .disabled(c.animVol)
            row(T("Панорама")) {
                let pb = Binding<Double>(
                    get: { (m.clip(c.id) ?? c).pan ?? 0 },
                    set: { v in m.editSelected { $0.pan = abs(v) < 0.04 ? nil : v } })
                Slider(value: pb, in: -1...1)
                Text(abs(pb.wrappedValue) < 0.04 ? T("центр") : (pb.wrappedValue < 0 ? "Л" : "П") + " \(Int(abs(pb.wrappedValue) * 100))%")
                    .mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { pb.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }
            .disabled(c.animPan)
        }
        if isOpen("sound"), sel.allSatisfy({ ($0.kind == .video && $0.hasAudio) || $0.kind == .audio }) {
            // постобработка звука клипа: нормализация по пику и усиление
            row("") {
                Toggle(T("Нормализация"), isOn: Binding(get: { m.clip(c.id)?.normalize == true },
                                                         set: { v in m.editSelected { $0.normalize = v ? true : nil } }))
                    .toggleStyle(.checkbox)
                    .help(T("Если запись перегружена, пик звука клипа опускается до −1 дБ, чтобы громкое не хрипело. Тихий звук не поднимается"))
            }
            row(T("Усиление")) {
                let gb = Binding<Double>(get: { (m.clip(c.id) ?? c).gainDB ?? 0 },
                                         set: { v in m.editSelected { $0.gainDB = abs(v) < 0.25 ? nil : (v * 2).rounded() / 2 } })
                Slider(value: gb, in: -24...12)    // вверх — с ограничителем на −1 дБ, громкое не хрипит
                Text((abs(gb.wrappedValue) < 0.25 ? "0" : String(format: "%+.1f", gb.wrappedValue)) + " " + T("дБ"))
                    .mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { gb.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }
            .help(T("Усиление записи: вниз — тише, вверх до +12 дБ — громче тихой записи. Выше нуля работает ограничитель: громкие места не хрипят. Громкость — отдельно, её можно менять по ключам."))
            soundRows(c).disabled(sel.contains { $0.kind == .video && $0.muted })
            Button(T("Сбросить звук")) {
                let al = NSAlert()
                al.messageText = T("Сбросить звук?")
                al.informativeText = T("Громкость, панорама, эквалайзер, нормализация, усиление, голос, эффекты и затухания вернутся к исходным значениям.")
                al.alertStyle = .warning
                al.addButton(withTitle: T("Сбросить звук"))
                al.addButton(withTitle: T("Отмена"))
                guard al.runModal() == .alertFirstButtonReturn else { return }
                m.editSelected { c in
                    c.volume = 1; c.eqLow = nil; c.eqMid = nil; c.eqHigh = nil; c.normalize = nil; c.gainDB = nil; c.normGain = nil
                    c.voice = nil; c.fx = nil; c.pan = nil; c.muted = false; c.fadeIn = 0; c.fadeOut = 0
                }
            }
            .disabled(!(sel.contains(where: { $0.muted || abs($0.volume - 1) > 0.001 || $0.pan != nil || $0.eqLow != nil || $0.eqMid != nil || $0.eqHigh != nil || $0.normalize != nil || $0.gainDB != nil || $0.voice != nil || $0.fx != nil || $0.fadeIn > 0 || $0.fadeOut > 0 })))
        }
    }

    @ViewBuilder
    private func frameSection(_ c: MClip, _ sel: [MClip]) -> some View {
            Divider()
            sectionHeader("frame", T("Размер и место"))
            if isOpen("frame") {
            if c.hasQuad { Button(T("Сбросить геометрию")) { m.resetQuad(c.id) } }
            Button(T("Вернуть настройки")) { if let id = m.selection { m.resetGeometry(id) } }
                .disabled(!(c.quad != nil || c.box != nil || c.crop != nil || c.keys?.isEmpty == false || c.rot != nil || c.flipH != nil || c.flipV != nil || c.angle != nil || c.scale < 0.999 || c.posX != nil ))
            row(T("Наезд / отъезд")) {
                MFrozenMenu(key: mfKey("L4563")) {
                    Button(T("Без эффекта")) { m.kenBurns(-1, amount: 0) }
                    Divider()
                    ForEach([(0, T("Наезд")), (1, T("Отъезд")), (2, T("Панорама вправо")), (3, T("Панорама влево")), (4, T("Панорама вверх")), (5, T("Панорама вниз"))], id: \.0) { item in
                        Menu(item.1) {
                            // наезд и отъезд — до 60 %, панорама — до 50 %
                            let steps: [Int] = item.0 <= 1 ? [15, 30, 45, 60] : [10, 20, 35, 50]
                            let names = [T("Слабо"), T("Средне"), T("Сильно"), T("Очень сильно")]
                            ForEach(0..<4, id: \.self) { i in
                                Button("\(names[i]) (\(steps[i])%)") { m.kenBurns(item.0, amount: Double(steps[i]) / 100) }
                            }
                        }
                    }
                } label: { Text(T("Выбрать…")) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(T("Медленное приближение, отдаление или проезд по кадру на всё время клипа (эффект Кена Бёрнса): особенно хорошо для фото. Ключи можно править дальше; «Вернуть настройки» убирает эффект."))
            }
            row(T("Размер кадра")) {
                // шкала логарифмическая: 100 % (вписан в кадр) посередине, влево до 25 %, вправо до 400 %
                let pos = Binding<Double>(
                    get: { guard let cc = m.clip(c.id) else { return 0.5 }
                           return 0.5 + log(min(4, max(0.25, m.sizeFactor(cc)))) / (2 * log(4)) },
                    set: { v in
                        var f = pow(4, 2 * v - 1)
                        if abs(f - 1) < 0.04 { f = 1 }
                        m.setSizeFactor(c.id, f)
                    })
                let pct = Int(((m.clip(c.id).map { m.sizeFactor($0) } ?? 1) * 100).rounded())
                Slider(value: pos, in: 0...1)
                Text("\(pct)%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { m.setSizeFactor(c.id, 1) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Вписать в кадр (100%)"))
            }
            Group {
                offsetRow(c, T("По горизонтали"), horizontal: true)
                offsetRow(c, T("По вертикали"), horizontal: false)
            }
            .disabled(m.centerOffset(c) == nil)
            if c.kind == .video || c.kind == .image {
                row(T("Поворот")) {
                    Slider(value: Binding(get: { m.clip(c.id).map { m.angleAt($0) } ?? 0 },
                                          set: { v in m.setAngle(c.id, abs(v) < 1.5 ? 0 : v.rounded()) }), in: -180...180)
                    Text("\(Int(m.angleAt(c).rounded()))°").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                row(T("Отражение")) {
                    let cc = m.clip(c.id) ?? c
                    Button { m.flipClip(c.id, horizontal: true) } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                        .buttonStyle(.bordered).foregroundColor(cc.flipH == true ? .accentColor : .primary).help(T("Отразить слева направо"))
                    Button { m.flipClip(c.id, horizontal: false) } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }
                        .buttonStyle(.bordered).foregroundColor(cc.flipV == true ? .accentColor : .primary).help(T("Отразить сверху вниз"))
                    Spacer()
                }
            }
            Group {
                row(T("Место")) {
                    PosGrid(value: Binding(get: { m.clip(c.id)?.pos ?? c.pos },
                                           set: { v in m.editSelected { $0.pos = v; $0.posX = nil; $0.posY = nil; $0.box = nil } }))
                }
                Text(T("Клип можно перетащить мышкой прямо в окне просмотра; кнопки выше — готовые места."))
                    .font(.caption).foregroundColor(.secondary)
                Text(T("Уменьшенный клип на верхней дорожке ложится поверх нижних («картинка в картинке»)."))
                    .font(.caption).foregroundColor(.secondary)
            }
            .disabled(!(c.scale < 0.999))
            }
            Divider()
            collapsible("crop", T("Обрезка кадра")) {
            cropRow(c, T("Слева"), \.l)
            cropRow(c, T("Справа"), \.r)
            cropRow(c, T("Сверху"), \.t)
            cropRow(c, T("Снизу"), \.b)
            Button(T("Сбросить")) { m.editSelected { m.resetCrop(&$0) } }
            .disabled(!(c.crop?.isActive == true || m.cropAt(c)?.isActive == true))
            }
    }

    @ViewBuilder
    private func transitionSection(_ c: MClip, _ sel: [MClip]) -> some View {
            Divider()
            sectionHeader("transition", T("Переход"))
            if isOpen("transition") {
            row(T("Тип")) {
                let cur = m.clip(c.id)?.transition ?? c.transition
                MFrozenMenu(key: mfKey("tr\(cur.rawValue)")) {
                    Button(MTransition.none.title) { m.setTransition(.none) }
                    Divider()
                    ForEach(MTransition.groups, id: \.title) { g in
                        Menu(g.title) {
                            ForEach(g.items) { t in
                                Button((t == cur ? "✓ " : "") + t.title) { m.setTransition(t) }
                            }
                        }
                    }
                } label: { Text(cur.title) }
                    .menuStyle(.borderlessButton).fixedSize()
                MTransitionTryButton(m: m, cur: cur)
            }
            if c.transition == .mask {
                let cc = m.clip(c.id) ?? c
                row(T("Маска")) {
                    Button(T("Выбрать…")) {
                        let p = NSOpenPanel()
                        p.allowedContentTypes = [.image]
                        p.allowsMultipleSelection = false
                        if p.runModal() == .OK, let u = p.url { m.editSelected { $0.transitionMask = u.path } }
                    }
                    Text(cc.transitionMask.map { URL(fileURLWithPath: $0).lastPathComponent } ?? T("Не выбрана"))
                        .font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                }
                row(T("Открывается первым")) {
                    Picker("", selection: Binding(get: { cc.transitionMaskLight == true }, set: { v in m.editSelected { $0.transitionMaskLight = v ? true : nil } })) {
                        Text(T("Тёмное")).tag(false)
                        Text(T("Светлое")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                Text(T("Чёрно-белая картинка: новый клип открывается по её яркости, как по узору — сначала там, где маска темнее (или светлее). Картинка растягивается на весь кадр."))
                    .font(.caption).foregroundColor(.secondary)
            }
            if c.transition != .none {
                row(T("Длительность")) {
                    Slider(value: Binding(get: { m.clip(c.id)?.transitionDur ?? 0.6 },
                                          set: { v in m.setTransitionDur(v) }), in: 0.2...3,
                           onEditingChanged: { editing in editing ? m.beginGesture() : m.endGesture() })
                    Text(String(format: "%.1f", c.transitionDur ?? 0.6)).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                    Color.clear.frame(width: 16, height: 1)
                }
                Text(T("Переход идёт по нахлёсту с предыдущим клипом — на этой или на другой дорожке (клип начинается поверх другого и тот кончается внутри него). Без нахлёста переход идёт поверх того, что лежит ниже, или поверх чёрного."))
                    .font(.caption).foregroundColor(.secondary)
                if sel.count == 1, let _ = m.abutPrevious(of: c) {
                    row(T("Стык")) {
                        MFrozenMenu(key: mfKey("L4693")) {
                            Button(T("Сдвинуть назад (проект короче)")) { m.makeJunction(c.id, pullBack: true) }
                            Button(T("За счёт запаса предыдущего клипа")) { m.makeJunction(c.id, pullBack: false) }
                        } label: { Text(T("Сделать нахлёст…")) }
                            .menuStyle(.borderlessButton).fixedSize()
                            .help(T("Клип стоит встык с предыдущим: сделать нахлёст на длину перехода. «Сдвинуть назад» — клип и всё правее сдвигаются влево; «За счёт запаса» — предыдущий клип удлиняется, длина проекта не меняется (нужен запас в файле после его конца)."))
                    }
                } else if sel.count == 1, m.overlapWithPrevious(of: c) > 0.05 {
                    Text(T("Нахлёст с предыдущим клипом:") + " " + String(format: "%.1f", m.overlapWithPrevious(of: c)) + " " + T("с") + " — " + T("так задаётся длина перехода"))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            }
    }

    /// Свойства корректирующего слоя: цвет, размытие и виньетка для всего, что лежит под ним
    private func hideSection(_ c: MClip, _ h: MHide) -> some View {
        func set(_ f: @escaping (inout MHide) -> Void) { m.editSelected { var k = $0.hide ?? MHide(); f(&k); $0.hide = k } }
        return VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(T("Рамка в окне просмотра закрывает то, что нужно скрыть: лицо, номер, экран. Двигайте указатель и рамку — между ключами она едет плавно, либо нажмите «Следить» — рамка пойдёт за предметом сама.")).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            row(T("Способ")) {
                Picker("", selection: Binding<Int>(get: { h.mode }, set: { v in set { $0.mode = v } })) {
                    Text(T("Размытие")).tag(0)
                    Text(T("Мозаика")).tag(1)
                }.pickerStyle(.menu).labelsHidden().fixedSize()
            }
            row(T("Форма")) {
                Picker("", selection: Binding<Bool>(get: { h.ellipse }, set: { v in set { $0.ellipse = v } })) {
                    Text(T("Прямоугольник")).tag(false)
                    Text(T("Овал")).tag(true)
                }.pickerStyle(.menu).labelsHidden().fixedSize()
            }
            row(T("Сила")) {
                Slider(value: Binding<Double>(get: { h.mode == 1 ? min(h.power, 2) : min(h.power, 1) }, set: { v in set { $0.power = v } }), in: 0...(h.mode == 1 ? 2 : 1))
                Text("\(Int((h.power * 100).rounded()))%").mNum(10.5).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16)
            }
            row(T("Мягкость")) {
                Slider(value: Binding<Double>(get: { h.feather }, set: { v in set { $0.feather = v } }), in: 0...1)
                Text("\(Int((h.feather * 100).rounded()))%").mNum(10.5).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 16)
            }
            HStack {
                Button { m.trackHide(c.id) } label: { Label(T("Следить"), systemImage: "scope") }
                    .help(T("Рамка пойдёт за предметом по всему слою, вперёд и назад от указателя. Работает, если ролик под слоем занимает весь кадр."))
                Button(T("Убрать ключи")) { m.clearHideKeys(c.id) }.disabled((c.keys?.count ?? 0) < 2)
            }.fixedSize()
        }
    }

    private func adjustmentSection(_ c: MClip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(T("Действует на всё, что лежит под слоем на нижних дорожках, пока слой стоит на столе."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            colorRow(c, T("Яркость"), \.brightness, -1...1, 0, pct: true)
            colorRow(c, T("Контраст"), \.contrast, 0.2...2, 1, pct: true)
            colorRow(c, T("Цветность"), \.saturation, 0...3, 1, pct: true)
            colorRow(c, T("Гамма"), \.gamma, 0.5...2, 1, pct: false)
            colorRow(c, T("Оттенок"), \.hue, -180...180, 0, pct: false, unit: "°")
            colorRow(c, T("Теплота"), \.warmth, -1...1, 0, pct: true)
            colorRow(c, T("Резкость"), \.sharpness, 0...2, 0, pct: false)
            colorRow(c, T("Размытие"), \.blur, 0...20, 0, pct: false)
            colorRow(c, T("Мозаика"), \.mosaic, 0...1, 0, pct: true)
            row(T("Виньетка")) {
                let b = Binding<Double>(get: { m.clip(c.id)?.vignette ?? 0 },
                                        set: { v in m.editSelected { $0.vignette = v < 0.01 ? nil : v } })
                Slider(value: b, in: 0...1)
                Text("\(Int((b.wrappedValue * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { b.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }
            Button { MGradeWindow.shared.show(m) } label: { Label(T("Цветокоррекция…"), systemImage: "circle.lefthalf.filled") }
                .buttonStyle(MButtonStyle())
            if MFxStack.supports(c) {
            Button { MFxPanelWindow.shared.show(m) } label: { Label(T("Панель эффектов…") + ((c.fxStack?.count ?? 0) > 0 ? " (\(c.fxStack!.count))" : ""), systemImage: "square.stack.3d.up") }
                .buttonStyle(MButtonStyle())
                .help(T("Отдельное окно: несколько эффектов подряд, у каждого — на весь кадр или только в областях (прямоугольники и овалы, можно несколько)"))
            }
            Button(T("Сбросить цвет")) { m.editSelected { $0.color = nil; $0.vignette = nil } }
            .disabled(!(c.color?.isActive == true || c.vignette != nil))
        }
    }

    @ViewBuilder
    private func colorSection(_ c: MClip, _ sel: [MClip]) -> some View {
            Divider()
            collapsible("color", T("Цвет и изображение")) {
            if c.kind == .video || c.kind == .image {
                row(T("Наложение")) {
                    Picker("", selection: Binding<String>(get: { m.clip(c.id)?.blendMode ?? "" },
                                                          set: { v in m.editSelected { $0.blendMode = v.isEmpty ? nil : v } })) {
                        Text(T("Обычное")).tag("")
                        Divider()
                        ForEach(MBlend.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .help((MBlend(rawValue: c.blendMode ?? "")?.help) ?? T("Как слой ложится на всё, что под ним: обычно (по прозрачности) или смешиванием цветов — умножение, экран, перекрытие и другие. Видно, когда под клипом на нижней дорожке что-то лежит."))
                }
            }
            row(T("Прозрачность")) {
                let b = Binding<Double>(get: { 1 - (m.clip(c.id)?.opacity ?? 1) },
                                        set: { v in m.editSelected { $0.opacity = v < 0.01 ? nil : 1 - v } })
                Slider(value: b, in: 0...1)
                Text("\(Int((b.wrappedValue * 100).rounded()))%").mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
                Button { b.wrappedValue = 0 } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
            }.disabled(c.animOpa)
            colorRow(c, T("Яркость"), \.brightness, -1...1, 0, pct: true).disabled(c.animBri)
            colorRow(c, T("Контраст"), \.contrast, 0.2...2, 1, pct: true).disabled(c.animCon)
            colorRow(c, T("Цветность"), \.saturation, 0...3, 1, pct: true).disabled(c.animSat)
            colorRow(c, T("Гамма"), \.gamma, 0.5...2, 1, pct: false).disabled(c.animGam)
            colorRow(c, T("Оттенок"), \.hue, -180...180, 0, pct: false, unit: "°").disabled(c.animHue)
            colorRow(c, T("Теплота"), \.warmth, -1...1, 0, pct: true).disabled(c.animWarm)
            colorRow(c, T("Резкость"), \.sharpness, 0...2, 0, pct: false).disabled(c.animSharp)
            colorRow(c, T("Размытие"), \.blur, 0...20, 0, pct: false).disabled(c.animBlur)
            colorRow(c, T("Мозаика"), \.mosaic, 0...1, 0, pct: true)
            Button { MGradeWindow.shared.show(m) } label: { Label(T("Цветокоррекция…"), systemImage: "circle.lefthalf.filled") }
                .buttonStyle(MButtonStyle())
                .help(T("Отдельное окно: цветовые колёса, кривые, таблица цвета (LUT), осциллограф и вектороскоп"))
            if MFxStack.supports(c) {
            Button { MFxPanelWindow.shared.show(m) } label: { Label(T("Панель эффектов…") + ((c.fxStack?.count ?? 0) > 0 ? " (\(c.fxStack!.count))" : ""), systemImage: "square.stack.3d.up") }
                .buttonStyle(MButtonStyle())
                .help(T("Отдельное окно: несколько эффектов подряд, у каждого — на весь кадр или только в областях (прямоугольники и овалы, можно несколько)"))
            }
            Button { m.startMatchColorPick() } label: { Label(T("Подобрать по образцу…"), systemImage: "eyedropper") }
                .buttonStyle(MButtonStyle()).disabled(!m.canMatchColor)
                .help(T("Нажмите и щёлкните по клипу на столе — он станет образцом. Выбранные клипы подгоняются под его цвет по яркости, контрасту, цветности и теплоте (кадр образца — в точке щелчка). Прежние яркость, контраст, цветность, теплота и тон выбранных клипов заменяются."))
            HStack(spacing: 8) {
                Button { m.autoColor(whiteBalanceOnly: false) } label: { Label(T("Автоцвет"), systemImage: "wand.and.stars") }
                    .buttonStyle(MButtonStyle()).disabled(!m.canMatchColor || m.busyText != nil)
                    .help(T("По кадру на маркере (или из середины клипа) сами подбираются яркость, контраст, цветность, теплота и тон. Результат можно поправить ползунками."))
                Button { m.autoColor(whiteBalanceOnly: true) } label: { Label(T("Баланс белого"), systemImage: "circle.lefthalf.striped.horizontal") }
                    .buttonStyle(MButtonStyle()).disabled(!m.canMatchColor || m.busyText != nil)
                    .help(T("Убирает цветной оттенок кадра: подбирает только теплоту и тон, чтобы нейтральные места стали серыми. Остальной цвет не меняется."))
            }
            Button(T("Сбросить цвет")) { m.editSelected { $0.color = nil } }
            .disabled(!(c.color?.isActive == true))
            }
    }

    @ViewBuilder
    private func imageFxSection(_ c: MClip) -> some View {
        Divider()
        collapsible("imgfx", T("Шум и объектив")) {
            if c.kind == .video {
                colorRow(c, T("Шум по кадру"), \.denoiseS, 0...1, 0, pct: true)
                    .help(T("Сглаживает зернистый шум внутри кадра (тёмные сцены, высокий ISO). Сильное значение размывает мелкие детали."))
                colorRow(c, T("Шум по времени"), \.denoiseT, 0...1, 0, pct: true)
                    .help(T("Убирает шум, сравнивая соседние кадры: на неподвижных местах чище всего, у быстро движущегося может оставлять лёгкий шлейф."))
                colorRow(c, T("Мерцание"), \.deflicker, 0...1, 0, pct: true)
                    .help(T("Выравнивает скачки яркости от кадра к кадру: мерцание ламп, таймлапс. Чем больше, тем сильнее усреднение."))
            }
            colorRow(c, T("Искажение"), \.lensK1, -1...1, 0, pct: true)
                .help(T("Исправляет искажение объектива: минус — выпрямляет «бочку» широкоугольника, плюс — «подушку». Кадр при этом немного увеличивается или обрезается по краям."))
            colorRow(c, T("Края объектива"), \.lensK2, -1...1, 0, pct: true)
                .help(T("То же искажение, но сильнее у краёв кадра: для экшн-камер и очень широких объективов."))
            Button(T("Сбросить шум и объектив")) {
                m.editSelected { var k = $0.color ?? MColorAdj()
                    k.denoiseS = 0; k.denoiseT = 0; k.deflicker = 0; k.lensK1 = 0; k.lensK2 = 0
                    $0.color = k.isActive ? k : nil }
            }
            .disabled(!(c.color?.hasFx == true))
        }
    }
}

/// Свойства ручной маски: фигуры, их положение, ключи и кривые движения
struct MHandMaskPanel: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var st = MHandState.shared
    let id: UUID
    let settings: (MAutoMask) -> AnyView

    var body: some View {
        if let c = m.clip(id) {
            let hasAuto = c.amask?.dir.isEmpty == false
            Group {
                let shapes = c.amask?.hand ?? []
                HStack(spacing: 8) {
                    if st.drawing == id {
                        Button { m.handFinishDrawing() } label: { Label(T("Готово"), systemImage: "checkmark") }.disabled(st.draft.count < 3)
                        Button(T("Отмена")) { st.drawing = nil; st.draft = [] }
                    } else {
                        Menu {
                            ForEach(0..<MShapes.names.count, id: \.self) { k in Button(T(MShapes.names[k])) { m.handAdd(id, kind: k) } }
                            Divider()
                            Button(T("Своя — нарисовать")) { st.draft = []; st.drawing = id }
                        } label: { Label(T("Добавить фигуру"), systemImage: "plus") }.fixedSize()
                    }
                    Spacer()
                }
                if shapes.isEmpty {
                    note(T("Поставьте фигуру или нарисуйте свою. Двигайте её в окне просмотра, а для движения переставьте указатель, поставьте «Ключ на маркере» и передвиньте фигуру."))
                } else {
                    Toggle(T("Править в окне просмотра"), isOn: $st.edit).toggleStyle(.checkbox)
                    ForEach(Array(shapes.enumerated()), id: \.element.id) { j, s in card(c, s, j) }
                    if hasAuto {
                        note(T("Фигуры складываются с автоматической маской; настройки маски — в разделе «Автоматическая маска»."))
                    } else if let am = c.amask { settings(am) }
                    Button(T("Убрать маску")) { m.handRemoveMask(id) }
                }
            }
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ c: MClip, _ s: MHandShape, _ j: Int) -> some View {
        let col = MFxStack.regionColor(j)
        let sel = st.selected == s.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("\(j + 1)").font(.system(size: 11, weight: .bold)).foregroundColor(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(col))
                Text(MHand.name(s.kind)).font(.callout.weight(.semibold))
                if s.keys.count > 1 { Image(systemName: "diamond.fill").font(.system(size: 8)).foregroundColor(.orange) }
                Spacer()
                Button { st.selected = s.id; m.handTrack(id, s.id) } label: { Image(systemName: "scope") }
                    .buttonStyle(.plain).help(T("Следить за предметом по всему клипу, взяв за образец кадр под указателем"))
                Button { m.handRemove(id, s.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить"))
            }
            .contentShape(Rectangle())
            .onTapGesture { st.selected = sel ? nil : s.id }
            if j > 0 || c.amask?.dir.isEmpty == false {
                Picker("", selection: Binding(get: { s.op }, set: { v in m.checkpoint(); m.handShapeEdit(id, s.id) { $0.op = v } })) {
                    ForEach(0..<MHand.opNames.count, id: \.self) { Text(T(MHand.opNames[$0])).tag($0) }
                }.labelsHidden().fixedSize()
            }
            if sel {
                let k = MHand.value(s, m.handTime(c))
                slider(s, T("По горизонтали"), k.x, -0.5...1.5, "\(Int((k.x * 100).rounded()))%") { $0.x = $1 }
                slider(s, T("По вертикали"), k.y, -0.5...1.5, "\(Int((k.y * 100).rounded()))%") { $0.y = $1 }
                slider(s, T("Ширина"), k.w, 0.01...2, "\(Int((k.w * 100).rounded()))%") { $0.w = $1 }
                slider(s, T("Высота"), k.h, 0.01...2, "\(Int((k.h * 100).rounded()))%") { $0.h = $1 }
                slider(s, T("Поворот"), k.ang, -360...360, "\(Int(k.ang.rounded()))°") { $0.ang = $1 }
                keys(c, s)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(col.opacity(sel ? 0.14 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(col.opacity(sel ? 0.9 : 0.3), lineWidth: 1))
    }

    private func slider(_ s: MHandShape, _ title: String, _ v: Double, _ range: ClosedRange<Double>, _ text: String, _ set: @escaping (inout MHandKey, Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption).frame(width: 92, alignment: .leading)
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, v)) }, set: { n in m.handSet(id, s.id) { set(&$0, n) } }), in: range)
            Text(text).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
        .controlSize(.small)
    }

    @ViewBuilder
    private func keys(_ c: MClip, _ s: MHandShape) -> some View {
        HStack(spacing: 8) {
            Button { m.handAddKey(id, s.id) } label: { Label(T("Ключ на маркере"), systemImage: "diamond") }
            if s.keys.count > 1 {
                Menu(T("Все отрезки")) {
                    ForEach(MEase.names, id: \.0) { e in
                        Button(T(e.1)) {
                            m.checkpoint()
                            m.handShapeEdit(id, s.id) { sh in
                                for i in sh.keys.indices { sh.keys[i].ease = e.0; if e.0 == 5 && sh.keys[i].bz == nil { sh.keys[i].bz = MEase.defaultBezier } }
                            }
                        }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
                Button(T("Убрать движение")) { m.handClearKeys(id, s.id) }
            }
        }
        .controlSize(.small)
        if s.keys.count > 1 {
            ForEach(Array(s.keys.enumerated()), id: \.offset) { i, k in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "diamond.fill").foregroundColor(.orange).font(.caption)
                        Button(mtTime(max(0, (k.t - c.inPoint) / c.speed))) { m.playhead = c.start + min(c.duration, max(0, (k.t - c.inPoint) / c.speed)) }
                            .buttonStyle(.link).help(T("Перейти к этому ключу"))
                        Spacer()
                        if i < s.keys.count - 1 {
                            Picker("", selection: Binding(get: { k.ease ?? 1 }, set: { v in
                                m.checkpoint()
                                m.handShapeEdit(id, s.id) { sh in
                                    guard i < sh.keys.count else { return }
                                    sh.keys[i].ease = v; if v == 5 && sh.keys[i].bz == nil { sh.keys[i].bz = MEase.defaultBezier }
                                }
                            })) {
                                ForEach(MEase.names, id: \.0) { e in Text(T(e.1)).tag(e.0) }
                            }.labelsHidden().fixedSize()
                        } else {
                            Text(T("конец")).font(.caption).foregroundColor(.secondary)
                        }
                        Button {
                            m.checkpoint()
                            m.handShapeEdit(id, s.id) { sh in if i < sh.keys.count, sh.keys.count > 1 { sh.keys.remove(at: i) } }
                        } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).foregroundColor(.secondary).help(T("Убрать ключ"))
                    }
                    if i < s.keys.count - 1, k.ease == 5 {
                        MBezierEditor(points: Binding(get: { k.bz ?? MEase.defaultBezier },
                                                      set: { v in m.handShapeEdit(id, s.id) { sh in if i < sh.keys.count { sh.keys[i].bz = v } } }),
                                      begin: { m.checkpoint() })
                    }
                }
                .mKeyMark(abs(k.t - m.handTime(c)) < 0.04 * c.speed)
            }
        }
    }
}

extension View {
    /// Строка ключа, на котором стоит указатель: цветная плашка и полоска слева
    func mKeyMark(_ on: Bool) -> some View {
        padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Color.orange.opacity(0.22) : Color.clear))
            .overlay(alignment: .leading) { if on { RoundedRectangle(cornerRadius: 1.5).fill(Color.orange).frame(width: 3).padding(.vertical, 3) } }
    }
}
