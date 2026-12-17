import CoreGraphics

// ════════════════════════════════════════════════════════════════════════════════
//  УРОВНИ «МЕЛКА» — как устроен этот файл и как его править руками
// ════════════════════════════════════════════════════════════════════════════════
//
//  Номер уровня = его место в массиве `Levels.all` внизу файла (первый элемент — уровень 1).
//  Комментарии «// 7. Полка и стенка» — только подписи для человека: чтобы поменять уровни
//  местами, переставьте целые блоки `Level(...)`, а номера в комментариях поправьте вручную.
//  Новый уровень — добавьте `Level(...)` в конец массива; на титульном экране он появится сам
//  (до 72 уровней — две страницы по 36).
//
//  Чтобы сразу попасть на нужный уровень при проверке, в Debug.swift поставьте
//  `unlockAllLevels = true` — откроются все плитки на титульном экране.
//
//  ── ЕДИНИЦЫ ──────────────────────────────────────────────────────────────────────
//  «Точки» (pt) — экранные точки iOS. Для ориентира, iPhone 16: экран 393 × 852 pt,
//  игровое поле (от пола до нижней кромки верхних кнопок) ≈ 700 pt в высоту.
//  Мячик — диаметр 30 pt. Корзина — 96 pt шириной по верху, 68 по дну, 70 в высоту.
//  Мячик стартует справа сверху (≈ fx 0.92, чуть выше fy 1) и падает вертикально вниз.
//
//  ── КООРДИНАТЫ: точка LP ─────────────────────────────────────────────────────────
//  Каждая точка задаётся отдельно по горизонтали и по вертикали, двумя способами:
//
//   По горизонтали:
//     fx: доля ширины экрана. 0 — левый край, 0.5 — середина, 1 — правый край.
//     rx: смещение в точках от ЦЕНТРА корзины (минус — левее, плюс — правее).
//         rx: -48 и rx: 48 — левый и правый край ободка корзины.
//   По вертикали:
//     fy: доля высоты игрового поля. 0 — пол, 1 — верхняя граница, где ещё можно рисовать.
//     ry: смещение в точках от ОБОДКА (верхнего края) корзины. ry: 0 — уровень ободка,
//         ry: 60 — на 60 pt выше ободка, ry: -70 — уровень дна корзины.
//   Дополнительно (необязательно):
//     dx, dy: сдвиг в точках поверх выбранного (dx > 0 — вправо, dy > 0 — вверх).
//
//   Комбинируются как угодно: LP(fx: 0.5, fy: 0.3), LP(rx: 48, ry: 65), LP(fx: 0, ry: 65, dx: 3).
//   Частые случаи:
//     LP(fx: 0, ..., dx: 3)   — вплотную к левой стенке  (стенки стоят в 3 pt от края экрана)
//     LP(fx: 1, ..., dx: -3)  — вплотную к правой стенке
//
//   Когда что выбирать:
//     • fx/fy — «привязка к экрану»: элемент растягивается вместе с экраном.
//       Хорошо для всего, что далеко от корзины.
//     • rx/ry — «привязка к корзине»: расстояние до корзины одинаково на любом iPhone
//       (на маленьком экране fy-элемент может наехать на корзину, а ry-элемент — нет).
//       Используйте для всего, что висит прямо над/рядом с корзиной.
//     • Высоты стоек, длины брусков, верёвки маятников — всегда в точках и НЕ растягиваются,
//       поэтому на низких экранах (iPhone SE, раскрытый iPhone Duo) всё сближается по высоте.
//
//  ── ОБЩИЙ СОВЕТ ──────────────────────────────────────────────────────────────────
//  Движущиеся части (вертушки, полки, маятники) очень тяжёлые: удары мяча и фигур их не
//  сбивают, и они проходят СКВОЗЬ неподвижные бруски и стенки, если поставить их внахлёст.
//  Следите, чтобы их путь не пересекал палки, стойку, корзину и стенки.
//
// ════════════════════════════════════════════════════════════════════════════════

/// Точка уровня. Подробно — в шапке файла, раздел «КООРДИНАТЫ».
struct LP: Codable {
    var fx: CGFloat? = nil      // доля ширины экрана (0…1); если nil — используется rx
    var rx: CGFloat = 0         // точки от центра корзины по горизонтали
    var fy: CGFloat? = nil      // доля высоты поля (0 — пол, 1 — верх области рисования); если nil — ry
    var ry: CGFloat = 0         // точки от ободка корзины по вертикали (плюс — выше)
    var dx: CGFloat = 0         // дополнительный сдвиг вправо, pt
    var dy: CGFloat = 0         // дополнительный сдвиг вверх, pt
    
    init(fx: CGFloat, fy: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) { self.fx = fx; self.fy = fy; self.dx = dx; self.dy = dy }
    init(fx: CGFloat, ry: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) { self.fx = fx; self.ry = ry; self.dx = dx; self.dy = dy }
    init(rx: CGFloat, fy: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) { self.rx = rx; self.fy = fy; self.dx = dx; self.dy = dy }
    init(rx: CGFloat, ry: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) { self.rx = rx; self.ry = ry; self.dx = dx; self.dy = dy }
}

/// БРУСОК (палка) — неподвижный, нарисован мелом.
///
///     Bar(a: LP(...), b: LP(...), t: 10)
///
/// Прямоугольник, натянутый между точками a и b (концы ровно в a и b, без скруглений).
/// Может быть под любым углом: горизонтальная полка, вертикальная стенка, наклонная горка.
struct Bar: Codable {
    let a: LP           // один конец
    let b: LP           // другой конец
    let t: CGFloat      // толщина, pt (обычно 10; стенки «потолще» — 12)
}

/// ИЗОГНУТАЯ ПАЛКА — неподвижная, плавная линия через несколько точек.
///
///     Curve(points: [LP(...), LP(...), LP(...), ...], t: 10)
///
/// Линия сглаживается: проходит рядом с промежуточными точками, углы скругляются;
/// первая и последняя точка — точно на месте. Нужен острый излом — сделайте две
/// отдельные Curve, где конец первой совпадает с началом второй.
/// Чем больше точек, тем точнее форма (обычно хватает 5–10).
struct Curve: Codable {
    let points: [LP]            // точки, через которые идёт линия, по порядку
    var t: CGFloat = 10         // толщина, pt (можно не писать — будет 10)
}

/// БАТУТ — неподвижный пружинящий мат. Всё, что на него падает (мячик, нарисованные фигуры,
/// корзина), подлетает вверх; положенная на него фигура так и будет прыгать.
///
///     Trampoline(a: LP(...), b: LP(...), power: 1)
///
/// Мат натянут от a до b. ВАЖНО: a — левый конец, b — правый. Подбрасывает перпендикулярно
/// мату: если правый конец выше левого — отбрасывает чуть влево, если ниже — чуть вправо.
/// Под матом рисуются пружины и ножки высотой ≈ 40 pt — ставьте мат не ниже ~40 pt над полом
/// (на iPhone 16 это fy ≈ 0.06), иначе ножки уйдут в пол.
struct Trampoline: Codable {
    let a: LP                   // левый конец мата
    let b: LP                   // правый конец мата
    var power: CGFloat = 1      // сила подброса: 1 ≈ на 250 pt вверх, 1.5 — сильнее, 0.7 — слабее
}

/// ВЕРТУШКА — брусок, который непрерывно крутится вокруг своей середины.
///
///     Spinner(center: LP(...), length: 100, speed: 1.5, angle: 0)
///
/// Концы бруска описывают круг диаметром length — в этом круге не должно быть палок,
/// корзины, стенок и других движущихся частей. Толщина бруска — 10 pt, в центре — точка-ось.
struct Spinner: Codable {
    let center: LP              // ось вращения (середина бруска)
    let length: CGFloat         // полная длина бруска, pt (обычно 70–130)
    let speed: CGFloat          // скорость, радиан в секунду: > 0 — против часовой, < 0 — по часовой.
    //   1 ≈ один оборот за 6 с, 2 ≈ за 3 с, 3 — уже очень быстро
    var angle: CGFloat = 0      // начальный угол бруска, градусы (0 — горизонтально); можно не писать
}

/// ЕЗДЯЩАЯ ПОЛКА («лифт») — брусок, который плавно ездит туда-обратно между двумя точками.
///
///     Mover(a: LP(...), b: LP(...), length: 90, period: 5, phase: 0, carriesBasket: false)
///
/// a и b — крайние положения СЕРЕДИНЫ полки (полка горизонтальная, толщина 10 pt).
/// По горизонтали a→b — полка ездит влево-вправо, по вертикали — это лифт; можно и по диагонали.
/// У краёв полка плавно замедляется. Учтите, что концы полки выступают на length/2 за точки a и b.
struct Mover: Codable {
    let a: LP                   // одно крайнее положение середины полки
    let b: LP                   // другое крайнее положение
    let length: CGFloat         // длина полки, pt
    let period: CGFloat         // время полного цикла туда-и-обратно, секунды (больше — медленнее)
    var phase: CGFloat = 0      // откуда начинает: 0 — из a, 0.5 — из b, 0.25 — с середины пути к b
    var carriesBasket = false   // true — корзина стоит на этой полке и ездит вместе с ней.
    //   Тогда basketX и stand уровня не используются (stand ставьте 0),
    //   а для этой полки и всего, что рядом, используйте fx/fy, не rx/ry.
}

/// МАЯТНИК — брусок на «верёвке», качается из стороны в сторону.
///
///     Pendulum(pivot: LP(...), rope: 200, length: 90, amplitude: 25, period: 3, phase: 0)
///
/// Верёвка рисуется мелом, но мячик и фигуры её не задевают — сталкиваются только с бруском.
/// Брусок висит на rope pt ниже точки подвеса и отклоняется вбок примерно на
/// rope × sin(amplitude) + length/2 — проверьте, что на крайних точках он не уходит за стенку.
struct Pendulum: Codable {
    let pivot: LP               // точка подвеса (колечко сверху)
    let rope: CGFloat           // длина верёвки — от подвеса до середины бруска, pt
    let length: CGFloat         // длина бруска на конце, pt (толщина 10 pt)
    let amplitude: CGFloat      // размах: наибольшее отклонение в каждую сторону, градусы (15–40)
    let period: CGFloat         // время полного качания туда-и-обратно, секунды
    var phase: CGFloat = 0      // сдвиг по времени 0…1: разные значения у соседних маятников,
    //   чтобы они качались не в такт; можно не писать
}

/// ТРАНСПОРТЁР — неподвижная лента; всё, что на ней лежит или катится, тащит вдоль ленты.
///
///     Conveyor(a: LP(...), b: LP(...), speed: 120)
///
/// Лента натянута от a до b, толщина 12 pt, по ней бегут стрелки в сторону движения.
/// Может быть наклонной.
struct Conveyor: Codable {
    let a: LP                   // один конец ленты
    let b: LP                   // другой конец
    let speed: CGFloat          // скорость, pt в секунду: > 0 — тащит от a к b, < 0 — от b к a (100–150 — нормально)
}

/// КНОПКА И ДВЕРЬ — попал по кнопке мячиком или нарисованной фигурой, и дверь осыпается мелом,
/// открывая проход. Дверь — брусок с «решёткой»; пока закрыта, ведёт себя как обычная палка.
///
///     Gate(button: LP(...), angle: 0, door: Bar(a: LP(...), b: LP(...), t: 10))
///
/// button — точка крепления кнопки (середина её основания). Кнопка 36 pt шириной, выступает на 10 pt.
/// angle — куда смотрит кнопка, градусы: 0 — вверх (лежит на полу или полке), -90 — вправо
/// (висит на левой стенке), 90 — влево (на правой стенке), 180 — вниз (под полкой).
/// Не вешайте кнопку на правую стенку над стартом мячика — он заденет её при падении.
/// Дверь возвращается на место только кнопкой «уровень заново» (возврат мячика её не закрывает).
struct Gate: Codable {
    let button: LP              // где кнопка
    var angle: CGFloat = 0      // куда смотрит кнопка, градусы; можно не писать
    let door: Bar               // дверь — как обычный брусок
}

/// КРОШАЩИЙСЯ БРУСОК — от первого же удара мячика или фигуры осыпается мелом и исчезает.
/// Нарисован рваным контуром с трещинами. Восстанавливается кнопкой «уровень заново».
///
///     Crumble(a: LP(...), b: LP(...), t: 10)
struct Crumble: Codable {
    let a: LP                   // один конец
    let b: LP                   // другой конец
    var t: CGFloat = 10         // толщина, pt; можно не писать
}

/// ТЕЛЕПОРТ — пара порталов: мячик, попавший в портал-вход, появляется в портале-выходе
/// с той же скоростью и летит дальше в том же направлении. Фигуры порталы не переносят.
///
///     Teleport(a: LP(...), b: LP(...), twoWay: false)
///
/// Порталы — кружки радиусом 24 pt; вход нарисован спиралью, выход — лучами. Рисовать поверх них нельзя.
/// Вокруг выхода оставьте свободное место — мячик появится ровно в его центре.
struct Teleport: Codable {
    let a: LP                   // вход
    let b: LP                   // выход
    var twoWay = false          // true — работает в обе стороны (оба портала — входы)
}

/// ВЕНТИЛЯТОР — зона, которая сдувает мячик. Корпус стоит в точке a, воздух дует к точке b.
///
///     Fan(a: LP(...), b: LP(...), width: 70, power: 1)
///
/// Зона — полоса шириной width от a до b; у корпуса дует сильнее, к концу слабее.
/// Сквозь вентилятор можно пролететь — он не твёрдый. Фигуры он не сдувает, только мячик.
struct Fan: Codable {
    let a: LP                   // корпус
    let b: LP                   // конец зоны (направление и длина)
    var width: CGFloat = 70     // ширина струи, pt
    var power: CGFloat = 1      // сила: 1 — примерно как сила тяжести, 0.5 — слабо, 1.5 — сильно
}

/// ЛЁД — неподвижный брусок без трения: мячик и фигуры по нему соскальзывают.
/// Обычно ставится чуть под углом.
///
///     Ice(a: LP(...), b: LP(...), t: 10)
struct Ice: Codable {
    let a: LP
    let b: LP
    var t: CGFloat = 10
}

/// ПЛАСТИЛИН — неподвижный брусок: мячик не отскакивает от него, а прилипает и катится вдоль.
///
///     Plasticine(a: LP(...), b: LP(...), t: 12)
struct Plasticine: Codable {
    let a: LP
    let b: LP
    var t: CGFloat = 12
}

/// ЧЁРНАЯ ДЫРА — поедает мячик: коснулся — его затягивает внутрь, и он возвращается на старт.
/// Фигуры она не трогает; рисовать поверх неё нельзя.
///
///     BlackHole(center: LP(...), radius: 26)
struct BlackHole: Codable {
    let center: LP
    var radius: CGFloat = 26    // радиус, pt
}

/// ЛАЗЕР — излучатель в точке a стреляет лучом в сторону точки b. Мячик, задевший луч, сгорает
/// (чернеет, искры, дымок) и появляется на старте.
/// Луч упирается в первое твёрдое препятствие: палку, корзину, вертушку — и в нарисованную фигуру.
/// Значит, лазер можно «закрыть» фигурой. Сам излучатель — твёрдый брусочек 24×16 pt позади точки a.
///
///     Laser(a: LP(...), b: LP(...), period: 0, phase: 0)
///
/// period — 0: луч горит постоянно; больше 0 — лазер мигает: полцикла горит, полцикла выключен
/// (за 0.4 с до включения луч еле видно мерцает — предупреждение).
struct Laser: Codable {
    let a: LP                   // излучатель (откуда бьёт луч)
    let b: LP                   // куда направлен луч и докуда он достаёт, если ничего не мешает
    var period: CGFloat = 0     // 0 — горит всегда; например 3 — 1.5 с горит, 1.5 с выключен
    var phase: CGFloat = 0      // сдвиг цикла 0…1 (для нескольких мигающих лазеров не в такт)
}

/// УРОВЕНЬ.
///
///     Level(basketX: 0.3,
///           stand: 45.5,
///           bars: [ ... ],
///           curves: [ ... ],
///           trampolines: [ ... ],
///           spinners: [ ... ],
///           movers: [ ... ],
///           pendulums: [ ... ],
///           conveyors: [ ... ],
///           gates: [ ... ],
///           crumbles: [ ... ],
///           teleports: [ ... ],
///           fans: [ ... ],
///           ices: [ ... ],
///           plasticines: [ ... ],
///           blackHoles: [ ... ],
///           lasers: [ ... ])
///
/// ВАЖНО: параметры пишутся строго в этом порядке. basketX, stand и bars — обязательны
/// (bars может быть пустым: bars: []); остальные — по желанию, ненужные просто не пишите.
struct Level: Codable {
    /// Где стоит корзина: центр корзины, доля ширины экрана (0.25 — четверть от левого края).
    let basketX: CGFloat
    /// Высота Т-образной стойки под корзиной, pt. 0 — корзина стоит прямо на полу.
    /// 45.5 — обычная невысокая стойка, 120–160 — высокая. Не растягивается с экраном.
    let stand: CGFloat
    /// Неподвижные бруски (палки, стенки, полки).
    let bars: [Bar]
    /// Изогнутые неподвижные палки.
    var curves: [Curve] = []
    /// Батуты.
    var trampolines: [Trampoline] = []
    /// Вертушки.
    var spinners: [Spinner] = []
    /// Ездящие полки и лифты (одна из них может возить корзину).
    var movers: [Mover] = []
    /// Маятники.
    var pendulums: [Pendulum] = []
    /// Транспортёры.
    var conveyors: [Conveyor] = []
    /// Кнопки с дверями.
    var gates: [Gate] = []
    /// Крошащиеся бруски.
    var crumbles: [Crumble] = []
    /// Телепорты.
    var teleports: [Teleport] = []
    /// Вентиляторы.
    var fans: [Fan] = []
    /// Ледяные бруски.
    var ices: [Ice] = []
    /// Пластилиновые бруски.
    var plasticines: [Plasticine] = []
    /// Чёрные дыры.
    var blackHoles: [BlackHole] = []
    /// Лазеры.
    var lasers: [Laser] = []
}

/// Чтение уровня из сохранения: отсутствующие (новые) виды препятствий — пустые.
/// Так уровни, сохранённые в редакторе раньше, продолжают открываться.
extension Level {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        basketX = try c.decode(CGFloat.self, forKey: .basketX)
        stand = try c.decode(CGFloat.self, forKey: .stand)
        bars = try c.decodeIfPresent([Bar].self, forKey: .bars) ?? []
        curves = try c.decodeIfPresent([Curve].self, forKey: .curves) ?? []
        trampolines = try c.decodeIfPresent([Trampoline].self, forKey: .trampolines) ?? []
        spinners = try c.decodeIfPresent([Spinner].self, forKey: .spinners) ?? []
        movers = try c.decodeIfPresent([Mover].self, forKey: .movers) ?? []
        pendulums = try c.decodeIfPresent([Pendulum].self, forKey: .pendulums) ?? []
        conveyors = try c.decodeIfPresent([Conveyor].self, forKey: .conveyors) ?? []
        gates = try c.decodeIfPresent([Gate].self, forKey: .gates) ?? []
        crumbles = try c.decodeIfPresent([Crumble].self, forKey: .crumbles) ?? []
        teleports = try c.decodeIfPresent([Teleport].self, forKey: .teleports) ?? []
        fans = try c.decodeIfPresent([Fan].self, forKey: .fans) ?? []
        ices = try c.decodeIfPresent([Ice].self, forKey: .ices) ?? []
        plasticines = try c.decodeIfPresent([Plasticine].self, forKey: .plasticines) ?? []
        blackHoles = try c.decodeIfPresent([BlackHole].self, forKey: .blackHoles) ?? []
        lasers = try c.decodeIfPresent([Laser].self, forKey: .lasers) ?? []
    }
}

/// Пример уровня со всеми видами препятствий (не используется в игре — просто шпаргалка):
///
///     Level(basketX: 0.3,                     // корзина на 30% ширины от левого края
///           stand: 45.5,                      // на невысокой стойке
///           bars: [
///               // горизонтальная палка над корзиной: от левой стенки до правого края ободка, на 65 pt выше ободка
///               Bar(a: LP(fx: 0, ry: 65, dx: 3), b: LP(rx: 48, ry: 65), t: 10),
///               // вертикальная стенка посередине экрана высотой в треть поля
///               Bar(a: LP(fx: 0.5, fy: 0), b: LP(fx: 0.5, fy: 0.33), t: 12)
///           ],
///           curves: [
///               // дуга-горка справа
///               Curve(points: [LP(fx: 0.6, fy: 0.5), LP(fx: 0.75, fy: 0.42), LP(fx: 0.9, fy: 0.45)])
///           ],
///           trampolines: [
///               // батут у правой стенки, низко над полом
///               Trampoline(a: LP(fx: 1, fy: 0.07, dx: -80), b: LP(fx: 1, fy: 0.07, dx: -8))
///           ],
///           spinners: [
///               // вертушка длиной 100 pt, оборот примерно за 4 с против часовой
///               Spinner(center: LP(fx: 0.75, fy: 0.7), length: 100, speed: 1.5)
///           ],
///           movers: [
///               // полка ездит влево-вправо между 40% и 80% ширины, цикл 4 с
///               Mover(a: LP(fx: 0.4, fy: 0.55), b: LP(fx: 0.8, fy: 0.55), length: 100, period: 4)
///           ],
///           pendulums: [
///               // маятник с подвесом почти под верхом поля, качается на ±25°
///               Pendulum(pivot: LP(fx: 0.5, fy: 0.95), rope: 150, length: 80, amplitude: 25, period: 3)
///           ],
///           conveyors: [
///               // лента на полу справа, везёт влево — к корзине
///               Conveyor(a: LP(fx: 0.55, fy: 0.02), b: LP(fx: 1, fy: 0.02, dx: -3), speed: -120)
///           ])

/// Все уровни игры по порядку.
enum Levels {
    /// Уровень n (с 1) — с учётом изменений, сохранённых в редакторе на этом устройстве.
    static func level(_ n: Int) -> Level {
        let i = min(max(n, 1), all.count)
        return LevelOverrides.get(i) ?? all[i - 1]
    }
    
    static let all: [Level] = [
        // 1. Только корзина
        Level(basketX: 0.2545, stand: 45.5, bars: []),
        // 2. (из редактора)
        Level(basketX: 0.3,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.4542, fy: 0), b: LP(fx: 0.4542, fy: 0.35), t: 10), Bar(a: LP(fx: 0.2239, fy: 0.344), b: LP(fx: 0.4403, fy: 0.344), t: 10)]),
        // 3. Высокая стойка
        Level(basketX: 0.28, stand: 160, bars: []),
        // 4. (из редактора)
        Level(basketX: 0.2545,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0017, fy: 0.357), b: LP(fx: 0.5996, fy: 0.357), t: 10), Bar(a: LP(fx: 0.5888, fy: 0.3477), b: LP(fx: 0.5888, fy: 0.274), t: 10)]),
        // 5. (из редактора)
        Level(basketX: 0.2893,
              stand: 262.8,
              bars: [Bar(a: LP(fx: 0.694, fy: 0.9866), b: LP(fx: 0.694, fy: 0.4439), t: 10)]),
        // 6. (из редактора)
        Level(basketX: 0.3,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.62, fy: 0), b: LP(fx: 0.62, fy: 0.3), t: 12), Bar(a: LP(fx: 0.2117, fy: 0.3), b: LP(fx: 0.6349, fy: 0.3), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.1932, fy: 0.4093), length: 126.5984, speed: 1.6, angle: 120)]),
        // 7. (из редактора)
        Level(basketX: 0.22,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.55, fy: 0.62), b: LP(fx: 0.9925, fy: 0.55), t: 10), Bar(a: LP(fx: 0.52, fy: 0), b: LP(fx: 0.52, fy: 0.25), t: 12), Bar(a: LP(fx: 0.0075, fy: 0.368), b: LP(fx: 0.3673, fy: 0.4903), t: 10)]),
        // 8. (из редактора)
        Level(basketX: 0.3,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.7, fy: 0.62), b: LP(fx: 0.9925, fy: 0.5), t: 10), Bar(a: LP(fx: 0.0308, fy: 0.6545), b: LP(fx: 0.6551, fy: 0.4222), t: 10), Bar(a: LP(fx: 0.623, fy: 0.277), b: LP(fx: 0.9925, fy: 0.15), t: 10)]),
        // 9. (из редактора)
        Level(basketX: 0.45,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.6967, fy: 0.2782), b: LP(fx: 0.6967, fy: 0.806), t: 12)],
              fans: [Fan(a: LP(fx: 0.16, fy: 0.8546), b: LP(fx: 0.9925, fy: 0.8542), width: 70, power: 1), Fan(a: LP(fx: 0.1617, fy: 0.2241), b: LP(fx: 0.9925, fy: 0.225), width: 70, power: 1)]),
        // 10. (из редактора)
        Level(basketX: 0.25,
              stand: 120,
              bars: [Bar(a: LP(fx: 0.0075, fy: 0.3618), b: LP(fx: 0.3332, fy: 0.3618), t: 10), Bar(a: LP(fx: 0.54, fy: 0.797), b: LP(fx: 0.9925, fy: 0.797), t: 10), Bar(a: LP(fx: 0.5533, fy: 0.2282), b: LP(fx: 0.5533, fy: 0.7891), t: 10)]),
        // 11. (из редактора)
        Level(basketX: 0.3373,
              stand: 160,
              bars: [Bar(a: LP(fx: 0.1585, fy: 0.6793), b: LP(fx: 0.6696, fy: 0.6793), t: 10), Bar(a: LP(fx: 0.4353, fy: 0.5459), b: LP(fx: 0.1871, fy: 0.4073), t: 10), Bar(a: LP(fx: 0.6559, fy: 0.6713), b: LP(fx: 0.6559, fy: 0.267), t: 10)],
              curves: [Curve(points: [LP(fx: 0.4221, fy: 0.7792), LP(fx: 0.5174, fy: 0.8444), LP(fx: 0.6227, fy: 0.8681), LP(fx: 0.7471, fy: 0.8412), LP(fx: 0.8284, fy: 0.7792)], t: 10)]),
        // 12. (из редактора)
        Level(basketX: 0.3,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.6899, fy: 0.8005), b: LP(fx: 0.6899, fy: 0.1421), t: 10), Bar(a: LP(fx: 0.0124, fy: 0.4296), b: LP(fx: 0.3109, fy: 0.4296), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.3, fy: 0.2306), length: 100, speed: 1.6, angle: 0)],
              conveyors: [Conveyor(a: LP(fx: 0.3333, fy: 0.0148), b: LP(fx: 0.9595, fy: 0.0148), speed: -120)]),
        // 13. (из редактора)
        Level(basketX: 0.3,
              stand: 0,
              bars: [Bar(a: LP(fx: 0.1468, fy: 0.6283), b: LP(fx: 0.4204, fy: 0.4143), t: 10), Bar(a: LP(fx: 0.2322, fy: 0.5519), b: LP(fx: 0.5307, fy: 0.5519), t: 10), Bar(a: LP(fx: 0.4608, fy: 0.3338), b: LP(fx: 0.5954, fy: 0.3338), t: 10), Bar(a: LP(fx: 0.0133, fy: 0.6231), b: LP(fx: 0.1559, fy: 0.6231), t: 10)],
              curves: [Curve(points: [LP(fx: 0.5995, fy: 0.4528), LP(fx: 0.5722, fy: 0.326), LP(fx: 0.7488, fy: 0.2162), LP(fx: 0.898, fy: 0.1283), LP(fx: 0.8425, fy: 0.0139)], t: 10)],
              movers: [Mover(a: LP(fx: 0.1562, fy: 0.2734), b: LP(fx: 0.6601, fy: 0.031), length: 90, period: 5, phase: 0, carriesBasket: true)]),
        // 14. (из редактора)
        Level(basketX: 0.25,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0265, fy: 0.5444), b: LP(fx: 0.9684, fy: 0.5444), t: 10), Bar(a: LP(fx: 0.4121, fy: 0.8704), b: LP(fx: 0.4121, fy: 0.5509), t: 10), Bar(a: LP(fx: 0.0124, fy: 0.9222), b: LP(fx: 0.2264, fy: 0.9222), t: 10)],
              teleports: [Teleport(a: LP(fx: 0.1086, fy: 0.7787), b: LP(fx: 0.5829, fy: 0.3838), twoWay: false)]),
        // 15. (из редактора)
        Level(basketX: 0.25,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.6045, fy: 0.6662), b: LP(fx: 0.6045, fy: 0.8278), t: 10), Bar(a: LP(fx: 0.0149, fy: 0.2685), b: LP(fx: 0.3134, fy: 0.2685), t: 10), Bar(a: LP(fx: 0.6874, fy: 0.2708), b: LP(fx: 0.9859, fy: 0.2708), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.82, fy: 0.75), length: 100, speed: 1.6, angle: 0), Spinner(center: LP(fx: 0.3351, fy: 0.6773), length: 100, speed: -1.3, angle: 0), Spinner(center: LP(fx: 0.5204, fy: 0.2084), length: 90, speed: 2, angle: 0)],
              movers: [Mover(a: LP(fx: 0.149, fy: 0.4426), b: LP(fx: 0.8434, fy: 0.4426), length: 110, period: 4, phase: 0, carriesBasket: false)],
              fans: [Fan(a: LP(fx: 0.5216, fy: 0.0861), b: LP(fx: 0.5216, fy: 0.9825), width: 70, power: 1)]),
        // 16. (из редактора)
        Level(basketX: 0.3,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.7264, fy: 0.6616), b: LP(fx: 0.7264, fy: 0), t: 10), Bar(a: LP(fx: 0.8507, fy: 0.3028), b: LP(fx: 0.9852, fy: 0.2495), t: 10), Bar(a: LP(fx: 0.7305, fy: 0.106), b: LP(fx: 0.869, fy: 0.1588), t: 10)],
              pendulums: [Pendulum(pivot: LP(fx: 0.3, fy: 0.4806), rope: 165, length: 80, amplitude: 22, period: 2.6, phase: 0), Pendulum(pivot: LP(fx: 0.7393, fy: 0.9324), rope: 139.3334, length: 90, amplitude: 22, period: 3, phase: 0.25), Pendulum(pivot: LP(fx: 0.5307, fy: 0.6375), rope: 120, length: 115.3334, amplitude: 35, period: 2.2, phase: 0.5)],
              gates: [Gate(button: LP(fx: 0.0116, fy: 0.4037), angle: -90, door: Bar(a: LP(fx: 0.1716, fy: 0.175), b: LP(fx: 0.4204, fy: 0.175), t: 10)), Gate(button: LP(fx: 0.8035, fy: 0.0056), angle: 0, door: Bar(a: LP(fx: 0.0323, fy: 0.6838), b: LP(fx: 0.7571, fy: 0.6838), t: 10))]),
        // 17. (из редактора)
        Level(basketX: 0.318,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0116, fy: 0.3014), b: LP(fx: 0.4131, fy: 0.3014), t: 10), Bar(a: LP(fx: 0.6824, fy: 0.3005), b: LP(fx: 0.9809, fy: 0.3005), t: 10), Bar(a: LP(fx: 0.7753, fy: 0.4662), b: LP(fx: 0.6965, fy: 0.3047), t: 10), Bar(a: LP(fx: 0.3226, fy: 0.4671), b: LP(fx: 0.4046, fy: 0.2981), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.8, fy: 0.55), length: 100, speed: 1.4, angle: 0), Spinner(center: LP(fx: 0.55, fy: 0.3), length: 90, speed: -1.8, angle: 0)],
              pendulums: [Pendulum(pivot: LP(fx: 0.35, fy: 0.95), rope: 220, length: 80, amplitude: 20, period: 2.8, phase: 0), Pendulum(pivot: LP(fx: 0.8114, fy: 0.85), rope: 80, length: 70, amplitude: 30, period: 2, phase: 0.5)],
              conveyors: [Conveyor(a: LP(fx: 0.45, fy: 0.02), b: LP(fx: 0.9925, fy: 0.02), speed: -120)],
              gates: [Gate(button: LP(fx: 0.3151, fy: 0.3116), angle: 0, door: Bar(a: LP(fx: 0.3325, fy: 0.463), b: LP(fx: 0.7682, fy: 0.463), t: 10)), Gate(button: LP(fx: 0.7761, fy: 0.3106), angle: 0, door: Bar(a: LP(fx: 0.1899, fy: 0.1718), b: LP(fx: 0.4386, fy: 0.1718), t: 10))],
              crumbles: [Crumble(a: LP(fx: 0.7778, fy: 0.4606), b: LP(fx: 0.9859, fy: 0.4606), t: 10), Crumble(a: LP(fx: 0.0075, fy: 0.4611), b: LP(fx: 0.33, fy: 0.4597), t: 10)],
              teleports: [Teleport(a: LP(fx: 0.4038, fy: 0.0361), b: LP(fx: 0.0804, fy: 0.262), twoWay: false)]),
        // 18. (из редактора)
        Level(basketX: 0.25,
              stand: 0,
              bars: [Bar(a: LP(fx: 0.4113, fy: 0.5394), b: LP(fx: 0.4113, fy: 0.2092), t: 10), Bar(a: LP(fx: 0.0621, fy: 0.3754), b: LP(fx: 0.219, fy: 0.463), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.8488, fy: 0.7791), length: 100, speed: -1.5, angle: 0)],
              movers: [Mover(a: LP(fx: 0.2533, fy: 0.056), b: LP(fx: 0.2533, fy: 0.2449), length: 90, period: 6, phase: 0, carriesBasket: true)],
              pendulums: [Pendulum(pivot: LP(fx: 0.2758, fy: 0.8467), rope: 200, length: 148.1867, amplitude: 15, period: 3.6, phase: 0.3)],
              gates: [Gate(button: LP(fx: 0.427, fy: 0.2551), angle: -90, door: Bar(a: LP(fx: 0.0506, fy: 0.5111), b: LP(fx: 0.3865, fy: 0.5111), t: 10))],
              crumbles: [Crumble(a: LP(fx: 0.4287, fy: 0.2157), b: LP(fx: 0.9925, fy: 0.219), t: 10)],
              ices: [Ice(a: LP(fx: 0.4493, fy: 0.0093), b: LP(fx: 0.9726, fy: 0.063), t: 10), Ice(a: LP(fx: 0.0075, fy: 0.025), b: LP(fx: 0.4503, fy: 0.0073), t: 10)],
              plasticines: [Plasticine(a: LP(fx: 0.408, fy: 0.5417), b: LP(fx: 0.7645, fy: 0.6083), t: 12), Plasticine(a: LP(fx: 0.0348, fy: 0.5787), b: LP(fx: 0.0348, fy: 0.0319), t: 12)]),
        // 19. (из редактора)
        Level(basketX: 0.3611,
              stand: 45.8,
              bars: [],
              spinners: [Spinner(center: LP(fx: 0.4851, fy: 0.6501), length: 96, speed: -1.94, angle: 0), Spinner(center: LP(fx: 0.3441, fy: 0.2326), length: 98, speed: 1.7, angle: 0), Spinner(center: LP(fx: 0.6795, fy: 0.3311), length: 90, speed: 1.72, angle: 0)],
              pendulums: [Pendulum(pivot: LP(fx: 0.6404, fy: 0.9501), rope: 320, length: 100, amplitude: 18, period: 3.2, phase: 0), Pendulum(pivot: LP(fx: 0.2871, fy: 0.7776), rope: 271, length: 82, amplitude: 23, period: 3.19, phase: 0.88)],
              blackHoles: [BlackHole(center: LP(fx: 0.9113, fy: 0.4574), radius: 26), BlackHole(center: LP(fx: 0.563, fy: 0.1143), radius: 26), BlackHole(center: LP(fx: 0.1675, fy: 0.1181), radius: 26)]),
        // 20. (из редактора)
        Level(basketX: 0.3,
              stand: 0,
              bars: [Bar(a: LP(fx: 0.3167, fy: 0.1843), b: LP(fx: 0.6153, fy: 0.1843), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.8159, fy: 0.4), length: 130, speed: 1.3, angle: 0), Spinner(center: LP(fx: 0.19, fy: 0.3), length: 94, speed: 1.66, angle: 0), Spinner(center: LP(fx: 0.37, fy: 0.48), length: 75, speed: -1.45, angle: 0)],
              movers: [Mover(a: LP(fx: 0.14, fy: 0.03), b: LP(fx: 0.5, fy: 0.03), length: 90, period: 5, phase: 0, carriesBasket: true)],
              pendulums: [Pendulum(pivot: LP(fx: 0.7665, fy: 0.8657), rope: 111, length: 90, amplitude: 19, period: 2.9, phase: 0.35)],
              gates: [Gate(button: LP(fx: 0.0257, fy: 0.3755), angle: -90, door: Bar(a: LP(fx: 0.0448, fy: 0.1824), b: LP(fx: 0.2935, fy: 0.1824), t: 10))],
              crumbles: [Crumble(a: LP(fx: 0.3184, fy: 0.2037), b: LP(fx: 0.592, fy: 0.2037), t: 10)],
              ices: [Ice(a: LP(fx: 0.5945, fy: 0.0102), b: LP(fx: 0.9925, fy: 0.0324), t: 10)],
              blackHoles: [BlackHole(center: LP(fx: 0.8997, fy: 0.263), radius: 30.3113)]),
        // 21. (из редактора)
        Level(basketX: 0.25,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.0672, fy: 0.5185), b: LP(fx: 1.0564, fy: 0.5153), t: 10), Bar(a: LP(fx: 0.5, fy: 1.0042), b: LP(fx: 0.5, fy: 0.0082), t: 10)],
              movers: [Mover(a: LP(fx: 0.0804, fy: 0.5574), b: LP(fx: 0.2952, fy: 0.7199), length: 90, period: 4, phase: 0, carriesBasket: false)],
              pendulums: [Pendulum(pivot: LP(fx: 0.7811, fy: 0.5217), rope: 151.9813, length: 133.9649, amplitude: 22, period: 3, phase: 0)],
              teleports: [Teleport(a: LP(fx: 0.5829, fy: 0.7542), b: LP(fx: 0.0813, fy: 0.9449), twoWay: false), Teleport(a: LP(fx: 0.3748, fy: 0.7704), b: LP(fx: 0.9212, fy: 0.4574), twoWay: false), Teleport(a: LP(fx: 0.6153, fy: 0.3551), b: LP(fx: 0.0796, fy: 0.4657), twoWay: false)],
              blackHoles: [BlackHole(center: LP(fx: 0.5, fy: 0.55), radius: 70)]),
        // 22. (из редактора)
        Level(basketX: 0.3,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, fy: 0.2514), b: LP(fx: 0.4194, fy: 0.2514), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.8185, fy: 0.7454), length: 103, speed: 2.11, angle: 0), Spinner(center: LP(fx: 0.5459, fy: 0.1669), length: 78, speed: -1.27, angle: 0), Spinner(center: LP(fx: 0.2922, fy: 0.5115), length: 78, speed: 2.18, angle: 0)],
              pendulums: [Pendulum(pivot: LP(fx: 0.7285, fy: 0.9264), rope: 300, length: 90, amplitude: 15, period: 3, phase: 0), Pendulum(pivot: LP(fx: 0.241, fy: 0.4949), rope: 100, length: 73, amplitude: 16, period: 2.04, phase: 0.18)],
              plasticines: [Plasticine(a: LP(fx: 0.4014, fy: 0.3532), b: LP(fx: 0.9701, fy: 0.4169), t: 12)],
              blackHoles: [BlackHole(center: LP(fx: 0.073, fy: 0.3102), radius: 26.6854)]),
        // 23. (из редактора)
        Level(basketX: 0.22,
              stand: 0,
              bars: [Bar(a: LP(fx: 0.6368, fy: 0.9669), b: LP(fx: 0.6368, fy: 0.1795), t: 10)],
              movers: [Mover(a: LP(fx: 0.2838, fy: 0.03), b: LP(fx: 0.2838, fy: 0.881), length: 90, period: 6, phase: 0, carriesBasket: true)],
              gates: [Gate(button: LP(fx: 0.6617, fy: 0.7806), angle: -90, door: Bar(a: LP(fx: 0.6692, fy: 0.5898), b: LP(fx: 0.9702, fy: 0.5898), t: 10))],
              blackHoles: [BlackHole(center: LP(fx: 0.092, fy: 0.2551), radius: 28.4038)]),
        // 24. (из редактора)
        Level(basketX: 0.3,
              stand: 90,
              bars: [],
              trampolines: [Trampoline(a: LP(fx: 0.8134, fy: 0.08), b: LP(fx: 0.9801, fy: 0.0911), power: 1)],
              spinners: [Spinner(center: LP(fx: 0.3, fy: 0.3549), length: 90, speed: 2, angle: 0), Spinner(center: LP(fx: 0.7, fy: 0.45), length: 130, speed: -1.2, angle: 0)],
              gates: [Gate(button: LP(fx: 0.0141, fy: 0.1162), angle: -90, door: Bar(a: LP(fx: 0.1766, fy: 0.2356), b: LP(fx: 0.4254, fy: 0.2356), t: 10))]),
        // 25. (из редактора)
        Level(basketX: 0.27,
              stand: 0,
              bars: [Bar(a: LP(fx: 0.2579, fy: 0.45), b: LP(fx: 0.2579, fy: 0.2505), t: 10)],
              trampolines: [Trampoline(a: LP(fx: 0.0199, fy: 0.06), b: LP(fx: 0.1891, fy: 0.06), power: 1)],
              movers: [Mover(a: LP(fx: 0.5585, fy: 0.0203), b: LP(fx: 0.8723, fy: 0.0203), length: 90, period: 6, phase: 0, carriesBasket: true)],
              conveyors: [Conveyor(a: LP(fx: 0.95, fy: 0.45), b: LP(fx: 0.58, fy: 0.37), speed: 140), Conveyor(a: LP(fx: 0.2653, fy: 0.3699), b: LP(fx: 0.5771, fy: 0.3699), speed: -120)]),
        // 26. (из редактора)
        Level(basketX: 0.25,
              stand: 120,
              bars: [Bar(a: LP(fx: 0.0075, fy: 0.3618), b: LP(fx: 0.3694, fy: 0.3618), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.8, fy: 0.4), length: 100, speed: 1.8, angle: 0)],
              conveyors: [Conveyor(a: LP(fx: 0.5, fy: 0.02), b: LP(fx: 0.9925, fy: 0.02), speed: -100)],
              fans: [Fan(a: LP(fx: 0.1128, fy: 0.4213), b: LP(fx: 0.8209, fy: 0.556), width: 70, power: 1)],
              blackHoles: [BlackHole(center: LP(fx: 0.4362, fy: 0.3648), radius: 26), BlackHole(center: LP(fx: 0.7206, fy: 0.5394), radius: 26)]),
        // 27. Лазер: закрой луч фигурой
        Level(basketX: 0.2617,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0, ry: 100, dx: 3), b: LP(fx: 0, ry: 100, dx: 77), t: 10)],
              lasers: [Laser(a: LP(fx: 0, ry: 130, dx: 30), b: LP(fx: 1, ry: 130, dx: -3), period: 0, phase: 0)]),
        // 28. Мигающий лазер
        Level(basketX: 0.3292,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.5214, fy: 0.2512), b: LP(fx: 0.5214, fy: 0.4874), t: 12)],
              lasers: [Laser(a: LP(fx: 0, ry: 170.3, dx: 30), b: LP(fx: 1, ry: 170.3, dx: -3), period: 3.2, phase: 0.32)]),
        // 29. Лазер снизу вверх
        Level(basketX: 0.272,
              stand: 45.5,
              bars: [],
              spinners: [Spinner(center: LP(fx: 0.8013, fy: 0.6105), length: 94, speed: -1.69, angle: 0)],
              lasers: [Laser(a: LP(fx: 0.4798, fy: 0, dy: 18), b: LP(fx: 0.4798, fy: 1), period: 0, phase: 0)]),
        // 30. Лазер под козырьком
        Level(basketX: 0.3279,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, ry: 87.5), b: LP(rx: 62.5, ry: 87.5), t: 10), Bar(a: LP(fx: 0.649, fy: 0.6894), b: LP(fx: 0.9925, fy: 0.7483), t: 10)],
              lasers: [Laser(a: LP(fx: 0, ry: 191.7, dx: 30), b: LP(fx: 1, ry: 191.7, dx: -3), period: 2.9, phase: 0.48)]),
        // 31. Лазер и ездящая корзина
        Level(basketX: 0.2932,
              stand: 0,
              bars: [],
              movers: [Mover(a: LP(fx: 0.1473, fy: 0.03), b: LP(fx: 0.5659, fy: 0.03), length: 90, period: 5.7, phase: 0, carriesBasket: true)],
              lasers: [Laser(a: LP(fx: 0, ry: 150, dx: 30), b: LP(fx: 1, ry: 150, dx: -3), period: 2.8, phase: 0.22)]),
        // 32. Два мигающих лазера
        Level(basketX: 0.3158,
              stand: 120,
              bars: [Bar(a: LP(fx: 0.6739, fy: 0.5857), b: LP(fx: 0.9925, fy: 0.6731), t: 10)],
              lasers: [Laser(a: LP(fx: 0, ry: 110, dx: 30), b: LP(fx: 1, ry: 110, dx: -3), period: 3, phase: 0.56), Laser(a: LP(fx: 0, ry: 220, dx: 30), b: LP(fx: 1, ry: 220, dx: -3), period: 3.4, phase: 0.09)]),
        // 33. Вертушка над корзиной и лазер
        Level(basketX: 0.3245,
              stand: 90,
              bars: [],
              spinners: [Spinner(center: LP(rx: 0, ry: 99.9), length: 102, speed: -1.6, angle: 0)],
              lasers: [Laser(a: LP(fx: 0.5606, fy: 0, dy: 18), b: LP(fx: 0.5606, fy: 1), period: 0, phase: 0)]),
        // 34. Телепорт за лазер
        Level(basketX: 0.2453,
              stand: 120,
              bars: [Bar(a: LP(fx: 0.3597, fy: 0.4202), b: LP(fx: 0.6005, fy: 0.4202), t: 10)],
              teleports: [Teleport(a: LP(fx: 0.635, fy: 0.1723), b: LP(rx: 0, ry: 181.5), twoWay: false)],
              lasers: [Laser(a: LP(fx: 0.5532, fy: 0, dy: 18), b: LP(fx: 0.5532, fy: 1), period: 0, phase: 0)]),
        // 35. Лазер и кнопка
        Level(basketX: 0.2947,
              stand: 45.5,
              bars: [],
              gates: [Gate(button: LP(fx: 0.8402, fy: 0), angle: 0, door: Bar(a: LP(rx: -60, ry: 36.9), b: LP(rx: 60, ry: 36.9), t: 10))],
              lasers: [Laser(a: LP(fx: 0.5758, fy: 0, dy: 18), b: LP(fx: 0.5758, fy: 1), period: 3.9, phase: 0.03)]),
        // 36. Лазер, лёд и маятник
        Level(basketX: 0.2693,
              stand: 45.5,
              bars: [],
              pendulums: [Pendulum(pivot: LP(fx: 0.4776, fy: 0.9492), rope: 125, length: 108, amplitude: 24, period: 2.5, phase: 0.45)],
              ices: [Ice(a: LP(fx: 0.514, fy: 0.0523), b: LP(fx: 0.9726, fy: 0.0093), t: 10)],
              lasers: [Laser(a: LP(fx: 0, ry: 192, dx: 30), b: LP(fx: 1, ry: 192, dx: -3), period: 3.8, phase: 0.19)]),
        // 37. Колодец
        Level(basketX: 0.2217,
              stand: 90,
              bars: [Bar(a: LP(rx: 68.1, fy: 0), b: LP(rx: 68.1, ry: 61.4), t: 10), Bar(a: LP(rx: -23.7, ry: 61.4), b: LP(rx: 73.1, ry: 61.4), t: 10), Bar(a: LP(fx: 0.6213, fy: 0.65), b: LP(fx: 0.9925, fy: 0.7516), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.767, fy: 0.5736), length: 96, speed: -1.52, angle: 0)]),
        // 38. Ледяная горка
        Level(basketX: 0.2813,
              stand: 120,
              bars: [Bar(a: LP(fx: 0.699, fy: 0.2123), b: LP(fx: 0.699, fy: 0.3727), t: 12), Bar(a: LP(fx: 0.0075, ry: 127.6), b: LP(rx: 57.2, ry: 127.6), t: 10)],
              ices: [Ice(a: LP(fx: 0.5602, fy: 0.5982), b: LP(fx: 0.9925, fy: 0.6545), t: 10)]),
        // 39. Пластилин и вертушка
        Level(basketX: 0.3283,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, fy: 0.4731), b: LP(fx: 0.3768, fy: 0.5634), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.4523, fy: 0.3458), length: 108, speed: -1.24, angle: 0)],
              plasticines: [Plasticine(a: LP(fx: 0.4351, fy: 0.6183), b: LP(fx: 0.97, fy: 0.6797), t: 12)]),
        // 40. Ветер слева
        Level(basketX: 0.2326,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.0075, ry: 74.7), b: LP(rx: 63.8, ry: 74.7), t: 10), Bar(a: LP(fx: 0.662, fy: 0), b: LP(fx: 0.662, fy: 0.4981), t: 12)],
              fans: [Fan(a: LP(fx: 0.1586, fy: 0.3126), b: LP(fx: 0.9925, fy: 0.2882), width: 70, power: 1)]),
        // 41. Ветер снизу
        Level(basketX: 0.2327,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.6682, fy: 0.2362), b: LP(fx: 0.6682, fy: 0.5042), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.8144, fy: 0.7039), length: 98, speed: 1.3, angle: 0)],
              fans: [Fan(a: LP(fx: 0.5296, fy: 0.06), b: LP(fx: 0.5296, fy: 0.8363), width: 70, power: 1)]),
        // 42. Крошки
        Level(basketX: 0.2825,
              stand: 90,
              bars: [],
              conveyors: [Conveyor(a: LP(fx: 0.5677, fy: 0.0148), b: LP(fx: 0.9595, fy: 0.0148), speed: 132)],
              crumbles: [Crumble(a: LP(fx: 0.6843, fy: 0.594), b: LP(fx: 0.9925, fy: 0.6004), t: 10), Crumble(a: LP(rx: -56, ry: 25.2), b: LP(rx: 56, ry: 31.3), t: 10)]),
        // 43. Телепорт-ловушка
        Level(basketX: 0.2896,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.5831, fy: 0.7032), b: LP(fx: 0.9925, fy: 0.7617), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.4301, fy: 0.5458), length: 100, speed: 1.91, angle: 0)],
              teleports: [Teleport(a: LP(fx: 0.8606, fy: 0.3521), b: LP(fx: 0.1007, fy: 0.7711), twoWay: false)]),
        // 44. Чёрные дыры
        Level(basketX: 0.2836,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, fy: 0.5478), b: LP(fx: 0.356, fy: 0.5478), t: 10), Bar(a: LP(fx: 0.5782, fy: 0.7181), b: LP(fx: 0.9925, fy: 0.8175), t: 10)],
              blackHoles: [BlackHole(center: LP(fx: 0.6161, fy: 0.1913), radius: 24), BlackHole(center: LP(fx: 0.4489, fy: 0.57), radius: 28)]),
        // 45. Лифт
        Level(basketX: 0.2444,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, ry: 128.2), b: LP(rx: 62.4, ry: 128.2), t: 10)],
              movers: [Mover(a: LP(fx: 0.5759, fy: 0.1482), b: LP(fx: 0.5759, fy: 0.7228), length: 96, period: 4.9, phase: 0, carriesBasket: false)],
              lasers: [Laser(a: LP(fx: 0, ry: 162.5, dx: 30), b: LP(fx: 1, ry: 162.5, dx: -3), period: 3.2, phase: 0.42)]),
        // 46. Две двери
        Level(basketX: 0.2555,
              stand: 45.5,
              bars: [],
              spinners: [Spinner(center: LP(fx: 0.806, fy: 0.5865), length: 104, speed: 1.34, angle: 0)],
              gates: [Gate(button: LP(fx: 0.6825, fy: 0), angle: 0, door: Bar(a: LP(rx: -60, ry: 34.8), b: LP(rx: 60, ry: 34.8), t: 10)), Gate(button: LP(fx: 0.0116, fy: 0.5716), angle: -90, door: Bar(a: LP(fx: 0.5727, fy: 0), b: LP(fx: 0.5727, fy: 0.5658), t: 12))]),
        // 47. Маятники
        Level(basketX: 0.3211,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, ry: 90.7), b: LP(rx: 64.2, ry: 90.7), t: 10)],
              pendulums: [Pendulum(pivot: LP(fx: 0.3, fy: 0.9579), rope: 165, length: 79, amplitude: 23, period: 2.7, phase: 0.16), Pendulum(pivot: LP(fx: 0.68, fy: 0.8993), rope: 197, length: 91, amplitude: 20, period: 2.7, phase: 0.76)]),
        // 48. Батут
        Level(basketX: 0.3247,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.6178, fy: 0), b: LP(fx: 0.6178, fy: 0.8101), t: 12), Bar(a: LP(fx: 0.0075, ry: 90.8), b: LP(rx: 52.5, ry: 90.8), t: 10)],
              trampolines: [Trampoline(a: LP(fx: 0.7597, fy: 0.08), b: LP(fx: 0.97, fy: 0.0939), power: 1.3)]),
        // 49. Лента и лёд
        Level(basketX: 0.2727,
              stand: 45.5,
              bars: [],
              pendulums: [Pendulum(pivot: LP(fx: 0.4543, fy: 0.8994), rope: 237, length: 102, amplitude: 18, period: 2.9, phase: 0.76)],
              conveyors: [Conveyor(a: LP(fx: 0.5701, fy: 0.0148), b: LP(fx: 0.9595, fy: 0.0148), speed: -139)],
              ices: [Ice(a: LP(fx: 0.5529, fy: 0.4495), b: LP(fx: 0.9925, fy: 0.548), t: 10)],
              blackHoles: [BlackHole(center: LP(fx: 0.7359, fy: 0.4147), radius: 27)]),
        // 50. Корзина-лифт
        Level(basketX: 0.291,
              stand: 0,
              bars: [],
              spinners: [Spinner(center: LP(fx: 0.5853, fy: 0.4743), length: 110, speed: 2.02, angle: 0)],
              movers: [Mover(a: LP(fx: 0.291, fy: 0.03), b: LP(fx: 0.291, fy: 0.3567), length: 90, period: 6.2, phase: 0, carriesBasket: true)],
              lasers: [Laser(a: LP(fx: 0, ry: 260, dx: 30), b: LP(fx: 1, ry: 260, dx: -3), period: 2.7, phase: 0.1)]),
        // 51. Арка
        Level(basketX: 0.2708,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, ry: 87.3), b: LP(rx: 50, ry: 87.3), t: 10)],
              curves: [Curve(points: [LP(fx: 0.3846, fy: 0.5587), LP(fx: 0.4752, fy: 0.6013), LP(fx: 0.5659, fy: 0.619), LP(fx: 0.6565, fy: 0.6013), LP(fx: 0.7471, fy: 0.5587)], t: 10)],
              pendulums: [Pendulum(pivot: LP(fx: 0.4004, fy: 0.9171), rope: 142, length: 77, amplitude: 23, period: 3.2, phase: 0.26)],
              fans: [Fan(a: LP(fx: 0.1644, fy: 0.4259), b: LP(fx: 0.9925, fy: 0.4369), width: 70, power: 1)]),
        // 52. Зигзаг
        Level(basketX: 0.242,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.67, fy: 0.638), b: LP(fx: 0.9925, fy: 0.5557), t: 10), Bar(a: LP(fx: 0.1479, fy: 0.6453), b: LP(fx: 0.5964, fy: 0.5194), t: 10), Bar(a: LP(fx: 0.6224, fy: 0.3395), b: LP(fx: 0.9925, fy: 0.2705), t: 10)],
              crumbles: [Crumble(a: LP(rx: -56, ry: 24.6), b: LP(rx: 56, ry: 26), t: 10)],
              blackHoles: [BlackHole(center: LP(fx: 0.5913, fy: 0.3949), radius: 25)]),
        // 53. Пластилин и лазер
        Level(basketX: 0.2453,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.0075, ry: 108.5), b: LP(rx: 48.9, ry: 108.5), t: 10), Bar(a: LP(rx: 43.9, ry: 108.5), b: LP(rx: 43.9, ry: 69.5), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.7965, fy: 0.73), length: 104, speed: 1.26, angle: 0)],
              plasticines: [Plasticine(a: LP(fx: 0.4692, fy: 0.503), b: LP(fx: 0.97, fy: 0.5673), t: 12)],
              lasers: [Laser(a: LP(fx: 0.4977, fy: 0, dy: 18), b: LP(fx: 0.4977, fy: 1), period: 0, phase: 0)]),
        // 54. Телепорт над корзиной
        Level(basketX: 0.3248,
              stand: 120,
              bars: [Bar(a: LP(fx: 0.6209, fy: 0.1794), b: LP(fx: 0.6209, fy: 0.4118), t: 12)],
              pendulums: [Pendulum(pivot: LP(fx: 0.468, fy: 0.8644), rope: 106, length: 106, amplitude: 21, period: 2.6, phase: 0.68)],
              gates: [Gate(button: LP(fx: 0.8358, fy: 0), angle: 0, door: Bar(a: LP(rx: -60, ry: 25), b: LP(rx: 60, ry: 25), t: 10))],
              teleports: [Teleport(a: LP(fx: 0.5749, fy: 0.1007), b: LP(rx: 0, ry: 145.7), twoWay: false)]),
        // 55. Ездящие полки
        Level(basketX: 0.2589,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, ry: 103.9), b: LP(rx: 65.1, ry: 103.9), t: 10)],
              movers: [Mover(a: LP(fx: 0.3072, fy: 0.4882), b: LP(fx: 0.795, fy: 0.4882), length: 83, period: 5.1, phase: 0.91, carriesBasket: false), Mover(a: LP(fx: 0.3129, fy: 0.4251), b: LP(fx: 0.7385, fy: 0.4251), length: 87, period: 5, phase: 0.06, carriesBasket: false)],
              conveyors: [Conveyor(a: LP(fx: 0.5374, fy: 0.0148), b: LP(fx: 0.9595, fy: 0.0148), speed: 102)]),
        // 56. Ветер и дыры
        Level(basketX: 0.2895,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.5178, fy: 0), b: LP(fx: 0.5178, fy: 0.4875), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.7642, fy: 0.7568), length: 97, speed: 1.63, angle: 0)],
              fans: [Fan(a: LP(fx: 0.1457, fy: 0.5442), b: LP(fx: 0.9925, fy: 0.5712), width: 70, power: 1.1)],
              blackHoles: [BlackHole(center: LP(fx: 0.7759, fy: 0.2512), radius: 24), BlackHole(center: LP(fx: 0.4617, fy: 0.6638), radius: 27)]),
        // 57. Карусель
        Level(basketX: 0.2489,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.0075, fy: 0.5248), b: LP(fx: 0.3847, fy: 0.6083), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.812, fy: 0.7633), length: 91, speed: 1.58, angle: 0), Spinner(center: LP(fx: 0.5547, fy: 0.4376), length: 86, speed: -1.72, angle: 0), Spinner(center: LP(rx: 0, ry: 94.6), length: 91, speed: 1.64, angle: 0)]),
        // 58. Колодец под лазером
        Level(basketX: 0.2694,
              stand: 45.5,
              bars: [Bar(a: LP(rx: 67.7, fy: 0), b: LP(rx: 67.7, ry: 64.4), t: 10), Bar(a: LP(rx: -12.6, ry: 64.4), b: LP(rx: 72.7, ry: 64.4), t: 10)],
              pendulums: [Pendulum(pivot: LP(fx: 0.4854, fy: 0.8793), rope: 244, length: 82, amplitude: 19, period: 3.4, phase: 0.39)],
              conveyors: [Conveyor(a: LP(fx: 0.5484, fy: 0.0148), b: LP(fx: 0.9595, fy: 0.0148), speed: 123)],
              lasers: [Laser(a: LP(fx: 0, ry: 139.6, dx: 30), b: LP(fx: 1, ry: 139.6, dx: -3), period: 2.7, phase: 0.95)]),
        // 59. Лёд и пластилин
        Level(basketX: 0.2792,
              stand: 45.5,
              bars: [],
              pendulums: [Pendulum(pivot: LP(fx: 0.7143, fy: 0.8807), rope: 135, length: 101, amplitude: 18, period: 2.8, phase: 0.78)],
              gates: [Gate(button: LP(fx: 0.0116, fy: 0.519), angle: -90, door: Bar(a: LP(rx: -60, ry: 37.2), b: LP(rx: 60, ry: 37.2), t: 10))],
              ices: [Ice(a: LP(fx: 0.5214, fy: 0.0481), b: LP(fx: 0.9726, fy: 0.0093), t: 10)],
              plasticines: [Plasticine(a: LP(fx: 0.6088, fy: 0.1055), b: LP(fx: 0.6088, fy: 0.5245), t: 12)]),
        // 60. Батут и лазер
        Level(basketX: 0.2963,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0, ry: 120, dx: 3), b: LP(fx: 0, ry: 120, dx: 69), t: 10), Bar(a: LP(fx: 0.0075, ry: 71.1), b: LP(rx: 48.3, ry: 71.1), t: 10)],
              trampolines: [Trampoline(a: LP(fx: 0.7452, fy: 0.08), b: LP(fx: 0.97, fy: 0.0822), power: 1.4)],
              spinners: [Spinner(center: LP(fx: 0.4791, fy: 0.6108), length: 116, speed: 1.38, angle: 0)],
              lasers: [Laser(a: LP(fx: 0, ry: 150, dx: 30), b: LP(fx: 1, ry: 150, dx: -3), period: 0, phase: 0)]),
        // 61. Едущая корзина и дыры
        Level(basketX: 0.3073,
              stand: 0,
              bars: [],
              spinners: [Spinner(center: LP(fx: 0.81, fy: 0.6056), length: 110, speed: -2.08, angle: 0)],
              movers: [Mover(a: LP(fx: 0.1563, fy: 0.03), b: LP(fx: 0.4732, fy: 0.03), length: 90, period: 6.1, phase: 0, carriesBasket: true)],
              pendulums: [Pendulum(pivot: LP(fx: 0.5163, fy: 0.9187), rope: 119, length: 76, amplitude: 17, period: 2.7, phase: 0.31)],
              crumbles: [Crumble(a: LP(fx: 0.6379, fy: 0.4789), b: LP(fx: 0.9925, fy: 0.444), t: 10)],
              blackHoles: [BlackHole(center: LP(fx: 0.224, fy: 0.5836), radius: 24)]),
        // 62. Маятники и ветер
        Level(basketX: 0.2588,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, ry: 115), b: LP(rx: 55.5, ry: 115), t: 10), Bar(a: LP(rx: 50.5, ry: 115), b: LP(rx: 50.5, ry: 73.2), t: 10)],
              pendulums: [Pendulum(pivot: LP(fx: 0.3, fy: 0.8983), rope: 119, length: 86, amplitude: 20, period: 3, phase: 0.05), Pendulum(pivot: LP(fx: 0.7, fy: 0.9066), rope: 164, length: 72, amplitude: 18, period: 3.1, phase: 0.34)],
              fans: [Fan(a: LP(fx: 0.5799, fy: 0.06), b: LP(fx: 0.5799, fy: 0.7424), width: 70, power: 0.9)],
              lasers: [Laser(a: LP(fx: 0.4527, fy: 0, dy: 18), b: LP(fx: 0.4527, fy: 1), period: 3.9, phase: 0.16)]),
        // 63. Двойной телепорт
        Level(basketX: 0.337,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.5852, fy: 0.1629), b: LP(fx: 0.5852, fy: 0.4467), t: 12), Bar(a: LP(fx: 0.0075, fy: 0.5524), b: LP(fx: 0.4039, fy: 0.6656), t: 10)],
              teleports: [Teleport(a: LP(fx: 0.8764, fy: 0.5509), b: LP(fx: 0.3143, fy: 0.7219), twoWay: false), Teleport(a: LP(fx: 0.6915, fy: 0.1966), b: LP(fx: 0.3622, fy: 0.8468), twoWay: true)],
              blackHoles: [BlackHole(center: LP(fx: 0.4301, fy: 0.3373), radius: 26)]),
        // 64. Крошащийся лабиринт
        Level(basketX: 0.3337,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.6822, fy: 0.7135), b: LP(fx: 0.9925, fy: 0.6305), t: 10), Bar(a: LP(fx: 0.1506, fy: 0.6203), b: LP(fx: 0.5628, fy: 0.4902), t: 10), Bar(a: LP(fx: 0.6228, fy: 0.3471), b: LP(fx: 0.9925, fy: 0.2822), t: 10)],
              gates: [Gate(button: LP(fx: 0.0116, fy: 0.7332), angle: -90, door: Bar(a: LP(fx: 0.5809, fy: 0), b: LP(fx: 0.5809, fy: 0.5258), t: 12))],
              crumbles: [Crumble(a: LP(fx: 0.6752, fy: 0.4966), b: LP(fx: 0.9925, fy: 0.465), t: 10), Crumble(a: LP(rx: -56, ry: 28), b: LP(rx: 56, ry: 25), t: 10)]),
        // 65. Три лазера
        Level(basketX: 0.3001,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.6737, fy: 0.451), b: LP(fx: 0.9925, fy: 0.5053), t: 10)],
              pendulums: [Pendulum(pivot: LP(fx: 0.7219, fy: 0.8858), rope: 114, length: 78, amplitude: 23, period: 2.9, phase: 0.88)],
              lasers: [Laser(a: LP(fx: 0, ry: 110, dx: 30), b: LP(fx: 1, ry: 110, dx: -3), period: 3.9, phase: 0.4), Laser(a: LP(fx: 0, ry: 240, dx: 30), b: LP(fx: 1, ry: 240, dx: -3), period: 4, phase: 0.34), Laser(a: LP(fx: 0.5971, fy: 0, dy: 18), b: LP(fx: 0.5971, fy: 1), period: 3.3, phase: 0.94)]),
        // 66. Лифт и батут
        Level(basketX: 0.2599,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.0075, ry: 80), b: LP(rx: 56.7, ry: 80), t: 10), Bar(a: LP(rx: 51.7, ry: 80), b: LP(rx: 51.7, ry: 38.7), t: 10), Bar(a: LP(fx: 0.0075, fy: 0.5907), b: LP(fx: 0.3582, fy: 0.6923), t: 10)],
              trampolines: [Trampoline(a: LP(fx: 0.754, fy: 0.08), b: LP(fx: 0.97, fy: 0.0821), power: 1.3)],
              movers: [Mover(a: LP(fx: 0.5336, fy: 0.1481), b: LP(fx: 0.5336, fy: 0.5584), length: 86, period: 5.6, phase: 0, carriesBasket: false)],
              blackHoles: [BlackHole(center: LP(fx: 0.7413, fy: 0.5514), radius: 25)]),
        // 67. Ветер, лёд и лента
        Level(basketX: 0.2316,
              stand: 90,
              bars: [],
              spinners: [Spinner(center: LP(rx: 0, ry: 109.2), length: 108, speed: -1.57, angle: 0)],
              conveyors: [Conveyor(a: LP(fx: 0.4822, fy: 0.0148), b: LP(fx: 0.9595, fy: 0.0148), speed: 135)],
              crumbles: [Crumble(a: LP(fx: 0.6413, fy: 0.414), b: LP(fx: 0.9925, fy: 0.4304), t: 10)],
              fans: [Fan(a: LP(fx: 0.1473, fy: 0.2937), b: LP(fx: 0.9925, fy: 0.3235), width: 70, power: 1.1)],
              ices: [Ice(a: LP(fx: 0.5559, fy: 0.6923), b: LP(fx: 0.9925, fy: 0.7477), t: 10)]),
        // 68. Всё крутится
        Level(basketX: 0.2496,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.0075, ry: 72.6), b: LP(rx: 53.4, ry: 72.6), t: 10), Bar(a: LP(rx: 48.4, ry: 72.6), b: LP(rx: 48.4, ry: 35.9), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.8183, fy: 0.5668), length: 92, speed: 1.38, angle: 0), Spinner(center: LP(fx: 0.6326, fy: 0.3068), length: 97, speed: -1.3, angle: 0)],
              movers: [Mover(a: LP(fx: 0.3249, fy: 0.4739), b: LP(fx: 0.7241, fy: 0.4739), length: 83, period: 3.8, phase: 0.51, carriesBasket: false)],
              pendulums: [Pendulum(pivot: LP(fx: 0.7274, fy: 0.9201), rope: 137, length: 86, amplitude: 24, period: 3.2, phase: 0.47)],
              lasers: [Laser(a: LP(fx: 0, ry: 183.3, dx: 30), b: LP(fx: 1, ry: 183.3, dx: -3), period: 3.9, phase: 0.15)]),
        // 69. Дверь в стене
        Level(basketX: 0.2529,
              stand: 90,
              bars: [Bar(a: LP(fx: 0.6348, fy: 0.5112), b: LP(fx: 0.8048, fy: 0.5112), t: 10)],
              pendulums: [Pendulum(pivot: LP(fx: 0.5145, fy: 0.9545), rope: 165, length: 78, amplitude: 21, period: 3.3, phase: 0.86)],
              gates: [Gate(button: LP(fx: 0.7198, fy: 0.5112, dy: 5), angle: 0, door: Bar(a: LP(fx: 0.6192, fy: 0), b: LP(fx: 0.6192, fy: 0.4294), t: 12))],
              crumbles: [Crumble(a: LP(rx: -56, ry: 28.6), b: LP(rx: 56, ry: 24), t: 10)],
              teleports: [Teleport(a: LP(fx: 0.8798, fy: 0.3925), b: LP(fx: 0.1069, fy: 0.8724), twoWay: false)],
              plasticines: [Plasticine(a: LP(fx: 0.4949, fy: 0.6184), b: LP(fx: 0.97, fy: 0.674), t: 12)]),
        // 70. Корзина едет под лазерами
        Level(basketX: 0.2313,
              stand: 0,
              bars: [],
              spinners: [Spinner(center: LP(fx: 0.8108, fy: 0.6782), length: 106, speed: -1.93, angle: 0)],
              movers: [Mover(a: LP(fx: 0.1656, fy: 0.03), b: LP(fx: 0.4503, fy: 0.03), length: 90, period: 5.5, phase: 0, carriesBasket: true)],
              pendulums: [Pendulum(pivot: LP(fx: 0.3683, fy: 0.9429), rope: 104, length: 79, amplitude: 17, period: 3, phase: 0.6)],
              lasers: [Laser(a: LP(fx: 0, ry: 170, dx: 30), b: LP(fx: 1, ry: 170, dx: -3), period: 2.6, phase: 0.62), Laser(a: LP(fx: 0, ry: 300, dx: 30), b: LP(fx: 1, ry: 300, dx: -3), period: 3.8, phase: 0.12)]),
        // 71. Чёрные дыры и вертушки
        Level(basketX: 0.279,
              stand: 45.5,
              bars: [Bar(a: LP(fx: 0.0075, ry: 71.2), b: LP(rx: 48.9, ry: 71.2), t: 10)],
              spinners: [Spinner(center: LP(fx: 0.7639, fy: 0.7104), length: 94, speed: -1.35, angle: 0), Spinner(center: LP(fx: 0.6391, fy: 0.3995), length: 80, speed: 1.76, angle: 0)],
              conveyors: [Conveyor(a: LP(fx: 0.4673, fy: 0.0148), b: LP(fx: 0.9595, fy: 0.0148), speed: 113)],
              plasticines: [Plasticine(a: LP(fx: 0.4353, fy: 0.5092), b: LP(fx: 0.97, fy: 0.5649), t: 12)],
              blackHoles: [BlackHole(center: LP(fx: 0.4332, fy: 0.6091), radius: 24), BlackHole(center: LP(fx: 0.718, fy: 0.2892), radius: 27), BlackHole(center: LP(fx: 0.6072, fy: 0.1713), radius: 24)]),
        // 72. Финал: всё сразу
        Level(basketX: 0.3088,
              stand: 90,
              bars: [],
              spinners: [Spinner(center: LP(fx: 0.5949, fy: 0.2671), length: 94, speed: 1.3, angle: 0)],
              pendulums: [Pendulum(pivot: LP(fx: 0.7133, fy: 0.9563), rope: 142, length: 97, amplitude: 25, period: 3.1, phase: 0.19)],
              gates: [Gate(button: LP(fx: 0.7665, fy: 0), angle: 0, door: Bar(a: LP(rx: -60, ry: 28.2), b: LP(rx: 60, ry: 28.2), t: 10))],
              crumbles: [Crumble(a: LP(fx: 0.7035, fy: 0.5844), b: LP(fx: 0.9925, fy: 0.5927), t: 10)],
              teleports: [Teleport(a: LP(fx: 0.861, fy: 0.375), b: LP(fx: 0.2641, fy: 0.7332), twoWay: false)],
              fans: [Fan(a: LP(fx: 0.1568, fy: 0.5562), b: LP(fx: 0.9925, fy: 0.5684), width: 70, power: 1.1)],
              lasers: [Laser(a: LP(fx: 0, ry: 133.1, dx: 30), b: LP(fx: 1, ry: 133.1, dx: -3), period: 2.7, phase: 0.24)])
    ]
}
