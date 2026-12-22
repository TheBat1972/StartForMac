import Foundation
import AppKit
import SwiftUI

// Справка «Монтажа»: оглавление, разделы с описанием функций и поиск по тексту. Открывается из меню «Проект» → «Справка».
// Текст — здесь же, на русском и английском (по языку программы).

struct MHelpItem: Identifiable {
    let id: String
    let title: String
    let text: String
}

struct MHelpSection: Identifiable {
    let id: String
    let icon: String
    let title: String
    let items: [MHelpItem]
}

enum MontageHelp {
    static var sections: [MHelpSection] { Loc.english ? en : ru }

    private static func s(_ id: String, _ icon: String, _ title: String, _ items: [(String, String)]) -> MHelpSection {
        MHelpSection(id: id, icon: icon, title: title, items: items.enumerated().map { MHelpItem(id: "\(id).\($0.offset)", title: $0.element.0, text: $0.element.1) })
    }

    // MARK: русский

    static let ru: [MHelpSection] = [
        s("start", "play.rectangle", "Начало работы", [
            ("Что такое «Монтаж»", "Видеоредактор на дорожках внутри «Пуска». Работает отдельным приложением: его можно закрепить в Dock, а настройка «Значок «Монтаж» в «Программах»» кладёт его копию в «Программы». Ничего ставить не нужно: при первом запуске программа сама скачает компоненты (ffmpeg)."),
            ("Первый проект", "«Проект» → «Новый проект». Перетащите видео, фото и музыку в библиотеку (слева) или прямо на монтажный стол (внизу). Двойной щелчок по файлу в библиотеке кладёт его в конец дорожки. Размер кадра проекта можно взять по первому клипу или выбрать в «Проект» → «Размер кадра»."),
            ("Сохранение", "«Проект» → «Сохранить» (⌘S) или «Сохранить как…». Проект — это файл с описанием монтажа; сами видео остаются на своих местах. Если файл перенесли или переименовали, «Монтаж» найдёт его снова."),
            ("Отмена", "⌘Z — отменить, ⇧⌘Z — вернуть. Кнопки со стрелками есть и на панели над линией времени."),
        ]),
        s("ui", "rectangle.split.3x1", "Окно программы", [
            ("Четыре части", "Слева — библиотека файлов, в центре — окно просмотра, справа — свойства выбранного клипа, внизу — монтажный стол с дорожками. Границы между частями тянутся мышкой."),
            ("Несколько мониторов", "«Проект» → «Окна монтажа»: одно, два или четыре окна. Библиотеку, просмотр, свойства и стол можно разнести по разным экранам; вернули «одно» — всё снова в одном окне."),
            ("Библиотека", "Список или значки с превью (переключатель над списком). Несколько файлов выбираются с ⇧ или ⌘ и убираются разом (Delete или правая кнопка). Свойства файла (кодек, кадр, частота, звук) — правой кнопкой или значком (i). Поиск, папки, заметки и закладки файла."),
            ("Масштаб стола", "⌘+ и ⌘− (или ⇧+ и ⇧−) — крупнее и мельче, ⇧Z — весь проект в окне стола. Высоту дорожек можно менять."),
        ]),
        s("timeline", "rectangle.stack", "Монтажный стол", [
            ("Дорожки", "До 10 видеодорожек и 8 звуковых: меню «Дорожки» (фиолетовая кнопка над столом) добавляет и убирает их. У дорожки есть замок (защита от правок), выключение звука, соло, а у видеодорожки — синяя камера: выключить картинку всей дорожки, третий щелчок — соло."),
            ("Маркер", "Щелчок по клипу или дорожке ставит туда маркер. Двойной щелчок по столу ставит маркер и запускает проигрывание (повторный — останавливает). Пробел — пуск и пауза."),
            ("Перемещение", "Клипы двигаются мышкой и ложатся туда, куда их поставили. Они прилипают к краям соседних клипов и к маркеру; мешающие клипы раздвигаются. ⌥← и ⌥→ — сдвиг клипа на кадр (с ⇧ — на 10 кадров)."),
            ("Резка и склейка", "S или ⌘B — разрезать по маркеру. «Склеить» соединяет обратно куски одного клипа, стоящие встык. Удаление: Delete; с ⇧ — удалить и сдвинуть остальные."),
            ("Копирование", "⌘C, ⌘V, ⌘D (копия сразу за выделенным), ⌥⌘C и ⌥⌘V — копировать и вставить свойства клипа. В том же меню — «Копировать эффекты клипа» и «Вставить эффекты на выбранные». Работают и Ctrl+Insert, Shift+Insert."),
            ("Связь и звук", "Клипы можно связать (режутся и двигаются вместе). Звук видео можно отделить на свою дорожку. «Выкл.» у клипа: картинка исчезает, звук не играет, клип на столе темнеет."),
            ("Составной клип", "Несколько клипов сворачиваются в один составной (значок стопки); сборку можно отменить."),
            ("Значки на клипах", "Ромбики — ключевые кадры, «fx» — эффекты из «Панели эффектов» (щелчок открывает панель), звёздочки — переход, стрелка назад — клип играется задом наперёд."),
        ]),
        s("zone", "arrow.left.and.right.square", "Зона, закладки и точная подгонка", [
            ("Вход и выход", "I или [ — начало зоны, O или ] — конец. X (⌥X) — убрать отметки. Delete удаляет зону, ⌥[ и ⌥] — всё перед зоной и после неё. Зона повторяется при просмотре и задаёт кусок для вывода дорожек."),
            ("Закладки", "M — закладка на линии времени. Меню закладок (голубая кнопка): подписи, переходы к соседней закладке и список всех закладок."),
            ("Точная подгонка", "⌥ + перетаскивание клипа — сдвиг содержимого внутри клипа (место на столе не меняется); ⌘ + перетаскивание — сдвиг клипа между соседями; ⌥ + перетаскивание края — перенос стыка с соседом."),
            ("Переходы по стыкам", "↑ и ↓ — к предыдущему и следующему стыку, ⇧⌘← и ⇧⌘→ — к соседнему клипу, ⌘← и ⌘→ — в начало и конец."),
        ]),
        s("preview", "play.tv", "Просмотр", [
            ("Окно просмотра", "Просмотр идёт своим движком на видеокарте: простые правки видны сразу. Щипок или ⌥ + прокрутка меняют масштаб, двумя пальцами — сдвиг, двойное касание — обратно."),
            ("Скорость", "Скорость 0,5×–2×; J, K, L — назад, стоп, вперёд (повторное нажатие — быстрее, до 4×). Запятая и точка — кадр назад и вперёд."),
            ("До и после", "Кадр пополам: слева — без цветокоррекции и эффектов. Шторку можно двигать."),
            ("Кадр под мышью", "Наведите мышь на дорожки — в окне просмотра виден кадр под ней."),
            ("Снимок кадра", "Кадр под маркером сохраняется в PNG или кладётся на дорожку картинкой."),
            ("Лёгкие копии", "Тяжёлые 4K и HEVC можно смотреть по лёгким копиям; вывод всё равно идёт из оригиналов."),
            ("Полный экран", "Просмотр на весь экран с перемоткой по всему монтажу."),
        ]),
        s("clip", "slider.horizontal.3", "Свойства клипа", [
            ("Порядок", "У видео и картинок сверху стабилизация, появление и затухание, затем разделы: переход, время и скорость, цвет и изображение, звук, анимация, размер и место, обрезка кадра, шум и объектив, кеинг, автоматическая маска, ручная маска. Раскрытый раздел сам прокручивается вверх. Эффекты кадра (деформация, свет и вспышки, стили) — в «Панели эффектов»."),
            ("Скорость и время", "Скорость клипа, плавное ускорение, задом наперёд, стоп-кадр. Звук при изменении скорости сохраняет высоту."),
            ("Размер и место", "Рамка в окне просмотра: тяните клип, углы меняют размер, кружок над рамкой поворачивает (⇧ — шагами по 15°), рамка поворачивается вместе с клипом. Клип прилипает к краям и центру кадра и других клипов; ⇧ или ⌃ — двигать только по одной оси; Esc отменяет. Есть ползунки, поворот на 90°, отражение и обрезка."),
            ("Геометрия", "Третья кнопка рядом с «Размером» и «Обрезкой» над окном просмотра: на рамке четыре зелёных кружка, каждый угол видео или картинки тянется сам по себе — для перспективы, «вписать в экран» на другом кадре и других искажений. Двигается вместе с клипом и меняется по ключам. Отмена — «Сбросить геометрию» в разделе «Размер и место». Вывернуть кадр «бантиком» нельзя; у клипа с анимированной обрезкой режим не действует."),
            ("Прозрачность и наложение", "Прозрачность клипа и режим наложения на то, что под ним: умножение, экран, перекрытие, мягкий свет и другие."),
            ("Стабилизация", "Слабая, средняя или сильная — убирает дрожание камеры."),
            ("Выключить", "«Выкл.» — клип не виден и не слышен, но остаётся на столе."),
        ]),
        s("motion", "point.topleft.down.curvedto.point.bottomright.up", "Движение и ключевые кадры", [
            ("Ключи", "Поставьте маркер, измените место, размер, поворот, прозрачность, цвет или громкость — и поставьте ключ. Между ключами значение плавно меняется. Ключи видны ромбиками на клипе: их можно тянуть и удалять. В списке ключей оранжевым выделен тот, на котором стоит указатель."),
            ("Путь", "Готовые движения одним нажатием: по кругу, восьмёркой, волной. Путь правится мышкой прямо в кадре, рамка пути растягивает его, не меняя размер картинки."),
            ("Наезд и панорама", "Эффект Кена Бёрнса оживляет фото: плавный наезд, отъезд или панорама."),
            ("Анимация титров", "Титр может выезжать сбоку, появляться масштабом и уходить; подложка — «стираться»."),
        ]),
        s("color", "circle.lefthalf.filled", "Цвет", [
            ("Цвет и изображение", "Раздел в свойствах: яркость, контраст, цветность, гамма, оттенок, теплота, резкость, размытие, мозаика."),
            ("Цветокоррекция", "Отдельное окно: три цветовых колеса (тени, средние тона, света), кривые, таблицы цвета LUT (.cube, .3dl), вторичная коррекция по цвету и области, осциллограф и вектороскоп."),
            ("Автоцвет и баланс белого", "Одной кнопкой: подбираются яркость, контраст, цветность, теплота и тон по кадру; «Баланс белого» убирает только цветной оттенок."),
            ("Подбор по образцу", "Нажмите кнопку и щёлкните по клипу-образцу — выбранные клипы подгоняются под его цвет."),
            ("HDR", "Видео HDR с телефона переводится в обычный цвет, как у Apple, одинаково в просмотре и в выводе."),
            ("Шум и объектив", "Шумоподавление по кадру и по времени, убрать мерцание, исправление искажения объектива."),
        ]),
        s("fx", "square.stack.3d.up", "Панель эффектов", [
            ("Как открыть", "Кнопка «Эффекты» с фиолетовым значком на панели над линией времени (справа от кнопок зоны), кнопка «Панель эффектов…» в свойствах клипа или значок «fx» на клипе. Панель показывает клип, выбранный на столе: видео, картинку или корректирующий слой."),
            ("Эффекты", "«Добавить эффект»: размытие, мозаика, резкость, размытие движения; экспозиция, яркость, контраст, цветность, чёрно-белое, теплота, оттенок, «оставить один цвет»; свечение, виньетка, сепия, негатив, зерно, тряска камеры; у видео и картинок — ещё деформация (рябь, волна, выпуклость, рыбий глаз, закручивание, калейдоскоп, перспектива, зеркало, полярные координаты), свет и вспышки (рассеивание, анаморфные блики, лучи света, блики объектива, неон, гало, вспышки, стробоскоп) и все стили кадра (их просмотр готовится несколько секунд). Эффекты действуют сверху вниз; порядок меняется стрелками. Название эффекта — это меню: эффект можно заменить другим, области сохранятся."),
            ("Сила, смешивание и наложение", "У каждого эффекта своё значение, «Смешивание» (сколько эффекта подмешивается к исходному кадру) и «Наложение» (как результат ложится на кадр: обычно или режимами экран, умножение и другие)."),
            ("Области", "Без областей эффект действует на весь кадр. Меню «Добавить область» (прямоугольник, овал, скруглённый прямоугольник, звезда, сердце, треугольник, ромб, шестиугольник) добавляет области, сколько угодно. «Нарисовать свою» в том же меню — обведите область мышкой прямо на кадре или щёлкайте по углам, замкнуть — щелчком по первой точке или кнопкой «Готово»; нарисованная область двигается, меняет размер и следит за предметом, как обычная. Области тянутся мышкой в окне просмотра, квадратик в углу меняет размер; у каждой области свой цвет и номер — те же в панели и на кадре. Форму готовой области можно сменить в её карточке. У второй и следующих областей выбирается сложение: «Добавить», «Вычесть» (дырка: «овал минус прямоугольник»), «Пересечь» (только общая часть) или «Кроме общего» (обе области, но без того места, где они накладываются). «Мягкость края» и «Наоборот: везде, кроме областей»."),
            ("Маски клипа", "Эффект можно ограничить масками клипа: галочка «По автоматической маске» и отдельная галочка на каждую фигуру ручной маски (чего на клипе нет — неактивно). Выбранные маски и области складываются по порядку сверху вниз так же, как области: добавить, вычесть, пересечь или кроме общего; «Наоборот» берёт всё, что снаружи результата. Автоматическая и ручная маски могут быть на клипе одновременно. Чтобы маска сама ничего не меняла в кадре, выберите в свойствах клипа «Только для панели эффектов»."),
            ("Ключи силы", "Ромбик ◆ рядом со значением ставит ключ на указателе, стрелки ◀ ▶ — к соседнему ключу. Полоска ключей: щелчок по ромбику — перейти, перетаскивание — сдвинуть во времени. В списке ключей правится время и значение, выбирается характер перехода (по прямой, плавно, «пружина»), ключ удаляется."),
            ("Ключи и слежение областей", "У каждой области свои ключи: между ними она движется и меняет размер. Щелчок по «Область N» раскрывает её ключи. Кнопка-прицел — слежение: область сама идёт за предметом от указателя до конца клипа."),
            ("По ритму музыки", "Кнопка-метроном ставит ключи на биты музыки под клипом: эффект вспыхивает на каждом бите (на каждый бит, на каждый второй, на каждый такт)."),
            ("Показать маску", "Только в просмотре: белое — эффект действует, чёрное — нет, серое — частично."),
            ("Копирование и наборы", "Кнопки в шапке панели: скопировать эффекты клипа и вставить во все выбранные. Звёздочка — наборы: сохранить эффекты под именем и добавлять одним щелчком (наборы общие для всех проектов)."),
        ]),
        s("mask", "person.crop.rectangle", "Маски и вырезание фона", [
            ("Автоматическая маска", "Раздел в свойствах клипа (маска по человеку и предмету). Программа находит людей и предметы в каждом кадре; нужных и ненужных отмечают кистями; без мазков берутся все найденные. Фон убирается, размывается, делается чёрно-белым, затемняется или поправляется по цвету; край, мягкость и инверсия настраиваются. Только для видео: клип до 3 минут и не развёрнутый; счёт идёт в фоне, можно работать дальше."),
            ("Кисть и фигура", "Зелёной кистью закрасьте нужное, красной — лишнее, «Ластик» убирает мазки; при повторном открытии мазки можно поправить. Список «Фигура» — вырез овалом, звездой, сердцем или своей фигурой («Своя — нарисовать»: обведите на кадре мышкой или щёлкайте по углам): она становится маской вместо контура объекта и движется вместе с ним. Фигуру тянут мышкой, за углы меняют размер; снова подвинуть её — выбрать тот же пункт списка."),
            ("Ручная маска", "Раздел в свойствах клипа: фигуры, которые вы ставите и анимируете сами. «Добавить фигуру» — готовая или «Своя — нарисовать» прямо на кадре. В окне просмотра фигуру тянут, квадратиком меняют размер, кружком сверху поворачивают. Фигур сколько угодно: «Добавить», «Вычесть», «Пересечь», «Кроме общего». Галочка «Править в окне просмотра» прячет фигуры, чтобы они не мешали. Фон, край, мягкость и инверсия — как у автоматической. Ручную маску можно сочетать с автоматической: тогда фигуры складываются с ней, а общие настройки — в разделе «Автоматическая маска». Только для видео. Двигать фигуры в окне просмотра можно, пока раскрыт раздел «Ручная маска»; в остальное время видны только пунктирные контуры с номерами. Контуры показываются лишь на кадре своего клипа и идут вместе с ним: за размером, поворотом, геометрией и движением по ключам."),
            ("Движение маски", "Переставьте указатель, нажмите «Ключ на маркере» и передвиньте фигуру (или просто передвиньте, когда ключей уже несколько). У каждого отрезка свой ход: ровно, плавно, разгон, торможение, ступенька или своя кривая Безье. Значок прицела следит за предметом и сам расставляет ключи — их можно поправить. Пропорции фигуры при этом не меняются: она только движется и вместе с предметом растёт или уменьшается. Ключи привязаны к кадрам исходника: разрезание, подрезка и скорость движение не сбивают."),
            ("Кеинг", "Вырезание зелёного или синего фона: готовые цвета и пипетка, допуск, мягкость края, подавление отсвета, сжатие и растушёвка края, показ маски."),
        ]),
        s("layers", "square.on.square.dashed", "Корректирующий слой и скрытие области", [
            ("Корректирующий слой", "Добавляется фиолетовой кнопкой с двумя квадратами слева от кнопки «Эффекты». Цвет, размытие, мозаика и виньетка действуют на всё, что лежит под ним, пока слой стоит на столе. У слоя есть и «Панель эффектов»."),
            ("Скрыть область", "В том же меню. Размытие или мозаика в рамке (лицо, номер, экран). Рамка движется по ключам или сама следит за предметом, сохраняя свои пропорции."),
        ]),
        s("trans", "sparkles", "Переходы", [
            ("Переходы", "Наплыв, через чёрное, вспышка, сдвиги, шторки, диагональ, ирис, жалюзи, часы, спираль, мозаика, по маске-картинке, помехи, плёночный, засветка, разделение RGB, размытие, наезд, резкая панорама, жидкий, осколки, перелистывание."),
            ("Между дорожками", "Переход ставится и между клипами на разных дорожках."),
            ("Примерка", "Кнопка с глазом: наведите на переход — стык повторяется с ним, щелчок — поставить."),
            ("Расставить переходы", "Сценарий ставит на стыки выбранных клипов (или всех) выбранный переход или случайные заданной длины."),
        ]),
        s("titles", "textformat", "Титры и субтитры", [
            ("Простой титр", "Текст, шрифт, размер, цвет, контур, тень, плашка, выравнивание; место — мышкой прямо в кадре. В просмотре рисуется слоем, поэтому правки видны сразу."),
            ("Художественные титры", "Кнопка «Титры»: 100 шаблонов в 16 наборах (кино, ретро, эфир и соцсети, бегущие строки, плашки и другие). Перетащите шаблон на стол и правьте как обычный титр."),
            ("Значки", "«Титры» → «Значки…»: около 450 значков и смайликов на прозрачном фоне, с поиском и своим цветом."),
            ("Субтитры", "Загрузка и сохранение SRT; при выводе — «Вшить в картинку» или отдельный файл. Субтитры из речи и перевод — у помощника ИИ. «Подогнать субтитры под кадр» подбирает размер, чтобы реплика помещалась в ширину."),
        ]),
        s("audio", "waveform", "Звук", [
            ("Громкость и тембр", "Громкость, низкие, средние и высокие, параметрический эквалайзер по полосам, панорама, нормализация и усиление."),
            ("Чистка звука", "Шумоподавление, удаление шума комнаты по образцу (выделите кусок, где слышен только шум), срез низких, изоляция голоса."),
            ("Эффекты", "Компрессор, ограничитель, эхо, реверберация."),
            ("Дакинг", "Музыка автоматически притухает под голосом диктора; выбирайте дорожки, глубину, атаку и спад."),
            ("Запись голоса", "Запись с любого микрофона под проигрывание монтажа, на выбранную звуковую дорожку."),
            ("Удаление пауз", "Меню «Звук»: паузы вырезаются по порогу, самой короткой паузе и запасу."),
        ]),
        s("catalog", "rectangle.grid.2x2", "Каталог материала и разбор файлов", [
            ("Каталог", "Окно каталога разбирает библиотеку: что в кадре, план, люди, предметы, настроение, качество и лучший кадр. Строки тянутся на стол или кладутся двойным щелчком. Разбор хранится в проекте: новый проект начинается пустым."),
            ("Подробный разбор", "Вкладка файла: обзор, расшифровка речи, разделы, протокол, визуальный анализ (сцены, люди, объекты, текст, действия, места, кадры) и закладки. Правой кнопкой фрагмент можно воспроизвести или положить на стол."),
            ("Разобрать новое", "Кнопка внизу каталога разбирает только новые файлы и ставит закладки «кто и где»."),
        ]),
        s("ai", "brain", "Помощник ИИ", [
            ("Подключение", "«Помощник ИИ»: DeepSeek, OpenAI, OpenRouter или локальная модель (ставится одной кнопкой) с вашим ключом. Пункты, которым нужен помощник, серые, пока он не настроен; сценарии, субтитры из речи, размытие лиц и номеров, коллаж и перекадрирование работают и без него."),
            ("Команды словами", "«Убери паузы, добавь титр» — помощник покажет список действий для подтверждения."),
            ("Речь", "Субтитры из речи и на другом языке, исправление и перевод субтитров, главы и описание, поиск по смыслу, чистка запинок и слов-паразитов, пересказ."),
            ("Кадры", "Разметка «кто и где», поиск по описанию, перебивки, лучший дубль, сводка по проекту, поиск объектов с закладками."),
            ("Оформление", "Подбор музыки по настроению, фото к ролику, слайд-шоу, титры по настроению."),
            ("Сценарии", "Монтаж под ритм музыки, разрезать по закладкам, вертикальное видео 9:16, расставить переходы, разобрать библиотеку — у каждого виден шаг и есть «Отмена»."),
            ("Обработка", "Размыть лица, номера, текст на экранах и вывесках, штрихкоды; коллаж; выравнивание; перекадрирование."),
        ]),
        s("export", "square.and.arrow.up", "Вывод и экспорт", [
            ("Размер кадра и частота", "«Проект» → «Размер кадра»: готовые размеры, по выбранному клипу, свой. «Умное вписывание по объекту» — вертикаль, квадрат и другие кадры, «камера» ведёт за главным объектом. «Частота кадров» — там же."),
            ("Вывод в файл", "«Проект» → «Вывод в файл…»: форматы и готовые настройки как в конвертере видео, прогноз размера; во время вывода — оставшееся время. Можно вывести только зону."),
            ("Быстрый черновой вывод", "MP4 движком просмотра — в разы быстрее обычного вывода, для проверки."),
            ("Дорожки в библиотеку", "Выбранные дорожки в пределах зоны выводятся в файл и сразу попадают в библиотеку; фон можно оставить прозрачным."),
            ("Другие программы", "«Экспорт для другой программы»: Final Cut Pro, Premiere Pro, DaVinci Resolve."),
        ]),
        s("project", "folder", "Проект и очистка", [
            ("Меню «Проект»", "Открыть, сохранить, новый проект, размер кадра, частота, вывод, экспорт, просмотр, очистка, компоненты, окна монтажа и эта справка."),
            ("Очистить", "«Готовый просмотр», «Лёгкие копии» и «Файлы масок» — общие для всех проектов; «Разбор файлов проекта» — только открытый проект. Каждое действие спрашивает подтверждение."),
            ("Фоновые задачи", "Долгие операции идут в фоне: ход и «Отмена» — слева внизу, монтаж при этом не останавливается."),
        ]),
        s("keys", "keyboard", "Горячие клавиши", [
            ("Проигрывание", "Пробел — пуск и пауза; J, K, L — назад, стоп, вперёд; запятая и точка — кадр назад и вперёд; ← и → — на кадр."),
            ("Навигация", "↑ и ↓ — к соседнему стыку; ⇧⌘← и ⇧⌘→ — к соседнему клипу; ⌘← и ⌘→ — в начало и конец."),
            ("Правка", "S или ⌘B — разрезать; Delete — удалить, ⇧Delete — удалить и сдвинуть; ⌘C, ⌘V, ⌘D; ⌥⌘C и ⌥⌘V — свойства; ⌥← и ⌥→ — сдвинуть клип на кадр (с ⇧ — на 10); ⌘Z и ⇧⌘Z."),
            ("Зона и закладки", "I и [ — вход, O и ] — выход, X — убрать отметки, ⌥[ и ⌥] — удалить перед зоной и после, M — закладка."),
            ("Масштаб", "⌘+ и ⌘− (⇧+ и ⇧−) — стол крупнее и мельче, ⇧Z — весь проект."),
        ]),
    ]

    // MARK: English

    static let en: [MHelpSection] = [
        s("start", "play.rectangle", "Getting started", [
            ("What the Video Editor is", "A track-based video editor inside Start. It runs as a separate app: pin it to the Dock, or use the “Video Editor icon in Applications” setting to put a copy into Applications. Nothing to install: on first launch the components (ffmpeg) are downloaded automatically."),
            ("First project", "“Project” → “New project”. Drag videos, photos and music into the library (left) or straight onto the timeline (bottom). Double-click a library file to put it at the end of a track. The frame size can follow the first clip or be chosen in “Project” → “Frame size”."),
            ("Saving", "“Project” → “Save” (⌘S) or “Save as…”. A project describes the edit; the media stay where they are. Moved or renamed files are found again."),
            ("Undo", "⌘Z — undo, ⇧⌘Z — redo. Arrow buttons are on the bar above the timeline too."),
        ]),
        s("ui", "rectangle.split.3x1", "The window", [
            ("Four parts", "Library on the left, viewer in the middle, clip properties on the right, timeline at the bottom. Drag the borders to resize."),
            ("Multiple displays", "“Project” → “Editor windows”: one, two or four windows for the library, viewer, properties and timeline."),
            ("Library", "List or thumbnails. Select several files with ⇧ or ⌘ and remove them at once. File properties (codec, frame, frame rate, sound) — right-click or the (i) icon. Search, folders, notes and file bookmarks."),
            ("Timeline zoom", "⌘+ and ⌘− (or ⇧+ and ⇧−), ⇧Z — whole project. Track height is adjustable."),
        ]),
        s("timeline", "rectangle.stack", "Timeline", [
            ("Tracks", "Up to 10 video and 8 audio tracks (the purple “Tracks” menu). Tracks have a lock, mute, solo, and video tracks a blue camera to hide the picture (third click — solo)."),
            ("Playhead", "Clicking a clip or track moves the playhead there. Double-click the timeline to move it and play (again — stop). Space — play/pause."),
            ("Moving", "Clips land where you drop them, snapping to neighbour edges and the playhead; clips in the way are pushed. ⌥← / ⌥→ — nudge by a frame (with ⇧ — 10 frames)."),
            ("Split and join", "S or ⌘B — split at the playhead. “Join” reconnects butt-to-butt pieces of one clip. Delete; with ⇧ — delete and close the gap."),
            ("Copying", "⌘C, ⌘V, ⌘D, ⌥⌘C / ⌥⌘V — copy and paste clip properties. The same menu has “Copy Clip Effects” and “Paste Effects onto Selected”. Ctrl+Insert and Shift+Insert work too."),
            ("Links and sound", "Link clips so they move and split together; detach a video's sound to its own track. “Off” hides a clip's picture and sound."),
            ("Compound clip", "Collapse several clips into one; the compound can be undone."),
            ("Clip badges", "Diamonds — keyframes, “fx” — Effects panel effects (click to open), sparkles — transition, back arrow — reversed."),
        ]),
        s("zone", "arrow.left.and.right.square", "Range, bookmarks and trimming", [
            ("In and out", "I or [ — range start, O or ] — end, X (⌥X) — clear. Delete removes the range, ⌥[ / ⌥] — everything before / after it."),
            ("Bookmarks", "M — timeline bookmark; the bookmarks menu has labels, jumps and the full list."),
            ("Fine trimming", "⌥ + drag a clip — slip; ⌘ + drag — slide; ⌥ + drag an edge — roll the cut."),
            ("Navigation", "↑ / ↓ — previous / next cut, ⇧⌘← / ⇧⌘→ — neighbour clip, ⌘← / ⌘→ — start / end."),
        ]),
        s("preview", "play.tv", "Viewer", [
            ("Viewer", "Its own GPU engine: simple edits show at once. Pinch or ⌥ + scroll to zoom, two fingers to pan, double-tap to reset."),
            ("Speed", "0.5×–2×; J, K, L — back, stop, forward (repeat for up to 4×). Comma / period — frame back / forward."),
            ("Before and after", "Split frame: left side without colour correction and effects."),
            ("Hover preview", "Hover over the tracks to see the frame under the mouse."),
            ("Frame snapshot", "Save the frame at the playhead as PNG or put it on a track."),
            ("Proxies", "Heavy 4K and HEVC can play from light copies; export uses the originals."),
            ("Full screen", "Full-screen playback with scrubbing over the whole edit."),
        ]),
        s("clip", "slider.horizontal.3", "Clip properties", [
            ("Order", "For videos and pictures: stabilization, fade in and fade out on top, then the sections: transition, time and speed, colour and image, sound, animation, size and position, crop, noise and lens, keying, automatic mask, manual mask. An expanded section scrolls up into view. Frame effects (distortion, light and flashes, styles) are in the Effects Panel."),
            ("Speed and time", "Clip speed, smooth ramp, reverse, freeze frame; sound keeps its pitch."),
            ("Size and position", "Drag the clip in the viewer, corners resize, the circle rotates (⇧ — 15° steps) and the frame turns with the clip. Snapping to frame and clip edges; ⇧ or ⌃ lock an axis; Esc cancels. Sliders, 90° turns, flip and crop."),
            ("Distort", "The third button next to “Size” and “Crop” above the viewer: four green circles, each corner of a video or picture is dragged on its own — for perspective, fitting into a screen in another shot and other distortions. It follows the clip and can be keyframed. Undo with “Reset distortion” in “Size and position”. The picture cannot be folded over itself; the mode does not work on a clip with animated crop."),
            ("Opacity and blend", "Opacity and blend mode over what is below: multiply, screen, overlay, soft light and more."),
            ("Stabilization", "Weak, medium or strong."),
            ("Off", "“Off” keeps the clip on the timeline but hides it."),
        ]),
        s("motion", "point.topleft.down.curvedto.point.bottomright.up", "Motion and keyframes", [
            ("Keyframes", "Move the playhead, change position, size, rotation, opacity, colour or volume and set a keyframe; values change smoothly between keyframes. Drag or delete the diamonds on the clip. The key at the playhead is highlighted orange in the key list."),
            ("Path", "Ready-made motion: circle, figure eight, wave. Edit the path in the frame; the path box stretches it without resizing the picture."),
            ("Ken Burns", "Zoom in, zoom out or pan to bring photos to life."),
            ("Title animation", "Titles slide in, scale in and out; plates can wipe."),
        ]),
        s("color", "circle.lefthalf.filled", "Colour", [
            ("Colour and image", "Brightness, contrast, saturation, gamma, hue, warmth, sharpness, blur, mosaic."),
            ("Colour grading", "A separate window: three colour wheels, curves, LUTs (.cube, .3dl), secondary correction by colour and area, waveform and vectorscope."),
            ("Auto colour and white balance", "One button picks brightness, contrast, saturation, warmth and tint from the frame."),
            ("Match colour", "Click the button, then the reference clip: selected clips are matched to it."),
            ("HDR", "Phone HDR is converted to normal colour like Apple does, the same in viewer and export."),
            ("Noise and lens", "Spatial and temporal noise reduction, deflicker, lens correction."),
        ]),
        s("fx", "square.stack.3d.up", "Effects panel", [
            ("Opening", "The “Effects” button with a purple icon above the timeline (right of the range buttons), “Effects Panel…” in clip properties, or the “fx” badge on a clip. The panel shows the clip selected on the timeline: video, picture or adjustment layer."),
            ("Effects", "“Add effect”: blur, mosaic, sharpen, motion blur; exposure, brightness, contrast, saturation, black and white, warmth, hue, keep one colour; glow, vignette, sepia, negative, grain, camera shake; plus, for videos and pictures, distortion (ripple, wave, bulge, fisheye, twirl, kaleidoscope, perspective, mirror, polar coordinates), light and flashes (bloom, anamorphic flares, light rays, lens flare, neon, halation, flashes, strobe) and all frame styles (their preview takes a few seconds to prepare). Effects apply top to bottom; reorder with the arrows. The effect name is a menu to replace it, keeping its regions."),
            ("Value, mix and blend", "Each effect has its value, “Mix” (how much of it goes over the original) and “Blend” (normal or screen, multiply and other modes)."),
            ("Regions", "Without regions an effect covers the whole frame. The “Add region” menu (rectangle, oval, rounded rectangle, star, heart, triangle, diamond, hexagon) adds any number of regions. “Draw your own” in the same menu: outline the area with the mouse right on the frame or click its corners, close by clicking the first point or “Done”; a drawn region moves, resizes and tracks like any other. Regions are dragged in the viewer, resized by the corner square. The shape of a ready region can be changed in its card. Each region has its own colour and number, the same in the panel and on the frame. From the second region on choose “Add”, “Subtract” (a hole), “Intersect” (common part only) or “Exclude overlap” (both regions, without the part where they overlap). Edge softness and “Inverse: everywhere except the regions”."),
            ("Clip masks", "An effect can be limited by the clip masks: “By automatic mask” and a separate checkbox for every manual mask shape (missing masks are greyed out). Chosen masks and regions combine from top to bottom the same way regions do: add, subtract, intersect or exclude; “Invert” takes everything outside the result. A clip can have the automatic and the manual mask at once. To keep the mask from changing the picture itself, choose “Effects panel only” in the clip properties."),
            ("Strength keyframes", "◆ sets a keyframe at the playhead, ◀ ▶ jump between them. In the keyframe strip click a diamond to go to it, drag to move it. The keyframe list edits time and value, the easing (linear, smooth, spring) and deletes keyframes."),
            ("Region keyframes and tracking", "Each region has its own keyframes. Clicking “Region N” shows them. The scope button tracks an object from the playhead to the clip end."),
            ("To the beat", "The metronome button sets keyframes on the music beats under the clip: the effect flashes on every beat."),
            ("Show mask", "Viewer only: white — effect applies, black — not, grey — partly."),
            ("Copying and sets", "Header buttons copy the clip's effects and paste them into all selected clips. The star menu saves effects as named sets shared by all projects."),
        ]),
        s("mask", "person.crop.rectangle", "Masks and keying", [
            ("Automatic mask", "Person and object mask: finds people and objects in each frame; mark what to keep and drop with the brushes; with nothing painted everything found is taken. The background is removed, blurred, made black and white, darkened or recoloured; edge, softness and inversion are adjustable. Video only: up to 3 minutes and not reversed; it is computed in the background."),
            ("Brush and shape", "Green brush — keep, red — drop, “Eraser” removes strokes; reopen the window to adjust them. The “Shape” list cuts an oval, star, heart or your own shape (“Draw your own”: outline it on the frame or click its corners): it becomes the mask instead of the object outline and moves with the object. Drag it to move, the corners to resize; pick the same list item to move it again."),
            ("Manual mask", "A section in clip properties: shapes you place and animate yourself. “Add shape” — a ready one or “Draw your own” right on the frame. In the viewer drag the shape, resize it by the square, rotate it by the circle on top. Any number of shapes: “Add”, “Subtract”, “Intersect”, “Exclude overlap”. “Edit in the viewer” hides the shapes when they get in the way. Background, edge, softness and inversion work as in the automatic mask. It can be combined with the automatic mask: the shapes are then added to it, and the common settings are in the “Automatic mask” section. Video only. Shapes can be dragged in the viewer while the “Manual mask” section is open; otherwise only dashed outlines with numbers are shown. Outlines appear only over their own clip and follow its size, rotation, distortion and keyframed motion."),
            ("Mask motion", "Move the playhead, press “Key at marker” and move the shape (or just move it once there are several keys). Each segment has its own timing: linear, smooth, ease in, ease out, step or a custom Bezier curve. The target icon tracks an object and sets keys for you — you can edit them. The shape keeps its proportions: it only moves, and grows or shrinks with the object. Keys are tied to source frames, so splitting, trimming and speed do not break the motion."),
            ("Keying", "Green or blue screen: presets and eyedropper, tolerance, softness, despill, shrink and feather, show mask."),
        ]),
        s("layers", "square.on.square.dashed", "Adjustment layer and hide area", [
            ("Adjustment layer", "Add it with the purple two-squares button left of “Effects”. Colour, blur, mosaic and vignette apply to everything below it. It has the Effects panel too."),
            ("Hide area", "In the same menu. Blur or mosaic in a box (face, number plate, screen) that moves by keyframes or tracks the object. Tracking keeps the box proportions."),
        ]),
        s("trans", "sparkles", "Transitions", [
            ("Transitions", "Dissolve, dip to black, flash, slides, wipes, iris, blinds, clock, spiral, mosaic, luma mask, glitch, film, light leak, RGB split, blur, zoom, whip pan, liquid, shatter, page turn."),
            ("Across tracks", "Transitions work between clips on different tracks."),
            ("Try-on", "The eye button: hover a transition to loop the cut with it, click to apply."),
            ("Place transitions", "A scenario puts a chosen or random transition on the cuts of selected (or all) clips."),
        ]),
        s("titles", "textformat", "Titles and subtitles", [
            ("Simple title", "Text, font, size, colour, outline, shadow, plate, alignment; position with the mouse in the frame."),
            ("Artistic titles", "The “Titles” button: 100 templates in 16 sets. Drag one onto the timeline and edit it like any title."),
            ("Icons", "“Titles” → “Icons…”: about 450 icons and emoji, searchable and recolourable."),
            ("Subtitles", "Load and save SRT; burn in or export as a file. Speech-to-subtitles and translation are in the AI assistant. “Fit subtitles to frame” sizes lines to the frame width."),
        ]),
        s("audio", "waveform", "Sound", [
            ("Volume and EQ", "Volume, low/mid/high, parametric bands, pan, normalization and gain."),
            ("Cleaning", "Noise reduction, room noise by sample, low cut, voice isolation."),
            ("Effects", "Compressor, limiter, echo, reverb."),
            ("Ducking", "Music dips under the voice; choose tracks, depth, attack and release."),
            ("Voice recording", "Record from any microphone while the edit plays, onto a chosen audio track."),
            ("Remove pauses", "The “Sound” menu cuts pauses by threshold, shortest pause and margin."),
        ]),
        s("catalog", "rectangle.grid.2x2", "Media catalog and analysis", [
            ("Catalog", "Analyses the library: content, shot, people, objects, mood, quality, best frame. Drag rows to the timeline or double-click them. Stored per project; a new project starts empty."),
            ("Detailed analysis", "A file tab: overview, transcript, sections, minutes, visual analysis and bookmarks. Right-click to play a fragment or put it on the timeline."),
            ("Analyse new", "Analyses only new files and sets “who and where” bookmarks."),
        ]),
        s("ai", "brain", "AI assistant", [
            ("Setup", "DeepSeek, OpenAI, OpenRouter or a local model (one-button install) with your key. Items that need it are grey until it is set up; scenarios, speech subtitles, face and plate blur, collage and reframing work without it."),
            ("Commands", "“Remove pauses, add a title” — the assistant shows a list of actions to confirm."),
            ("Speech", "Subtitles from speech and in another language, fixing and translating subtitles, chapters and description, semantic search, filler cleanup, summary."),
            ("Frames", "“Who and where” tagging, search by description, B-roll, best take, project summary, object search with bookmarks."),
            ("Design", "Music by mood, photos for a video, slideshow, titles by mood."),
            ("Scenarios", "Cut to the beat, split by bookmarks, vertical 9:16, place transitions, analyse library — each shows its step and has Cancel."),
            ("Processing", "Blur faces, plates, on-screen text, barcodes; collage; levelling; reframing."),
        ]),
        s("export", "square.and.arrow.up", "Output and export", [
            ("Frame size and rate", "“Project” → “Frame size”: presets, from the selected clip, custom. “Smart fit by object” — vertical, square and others with a camera following the subject. “Frame rate” is there too."),
            ("Export to file", "“Project” → “Export to file…”: formats and presets as in the video converter, size estimate and time left. Can export only the range."),
            ("Fast draft export", "MP4 via the viewer engine — much faster, for checking."),
            ("Tracks to library", "Selected tracks within the range are rendered into the library; the background can stay transparent."),
            ("Other apps", "“Export for another app”: Final Cut Pro, Premiere Pro, DaVinci Resolve."),
        ]),
        s("project", "folder", "Project and cleanup", [
            ("Project menu", "Open, save, new, frame size, rate, export, viewer, cleanup, components, editor windows and this help."),
            ("Clear", "“Ready preview”, “Proxies” and “Mask files” are shared by all projects; “Project file analysis” — only the open one. Each asks for confirmation."),
            ("Background tasks", "Long jobs run in the background: progress and Cancel at the bottom left."),
        ]),
        s("keys", "keyboard", "Keyboard shortcuts", [
            ("Playback", "Space — play/pause; J, K, L; comma / period — frame; ← / → — frame."),
            ("Navigation", "↑ / ↓ — cuts; ⇧⌘← / ⇧⌘→ — clips; ⌘← / ⌘→ — start / end."),
            ("Editing", "S or ⌘B — split; Delete, ⇧Delete; ⌘C, ⌘V, ⌘D; ⌥⌘C / ⌥⌘V — properties; ⌥← / ⌥→ — nudge (⇧ — 10 frames); ⌘Z / ⇧⌘Z."),
            ("Range and bookmarks", "I / [ — in, O / ] — out, X — clear, ⌥[ / ⌥] — delete before / after, M — bookmark."),
            ("Zoom", "⌘+ / ⌘− (⇧+ / ⇧−), ⇧Z — whole project."),
        ]),
    ]
}

// MARK: окно

final class MontageHelpWindow: NSObject, NSWindowDelegate {
    static let shared = MontageHelpWindow()
    private var window: NSWindow?

    func show(section: String? = nil) {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = T("Справка по «Монтажу»")
        w.contentView = NSHostingView(rootView: LangRefresh { MontageHelpView(start: section) })
        w.minSize = NSSize(width: 620, height: 400)
        w.isReleasedWhenClosed = false
        w.delegate = self
        if !MWindowPlace.apply(w, "MontageHelpWindow") { w.center() }
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

struct MontageHelpView: View {
    let start: String?
    @State private var query = ""
    @State private var current: String = ""
    @State private var target: String?

    private var sections: [MHelpSection] { MontageHelp.sections }

    /// Найденные пункты: в названии раздела, пункта или в тексте (все слова запроса)
    private var hits: [(sec: MHelpSection, item: MHelpItem)] {
        let words = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        var out: [(MHelpSection, MHelpItem)] = []
        for s in sections {
            for it in s.items {
                let hay = (s.title + " " + it.title + " " + it.text).lowercased()
                if words.allSatisfy({ hay.contains($0) }) { out.append((s, it)) }
            }
        }
        return out
    }

    /// Цвет раздела: по порядку в оглавлении; у «Панели эффектов» — фиолетовый, как у её кнопки
    private func color(_ id: String) -> Color {
        if id == "fx" { return .purple }
        let palette: [Color] = [.blue, .teal, .indigo, .orange, .green, .pink, .red]
        return palette[(sections.firstIndex { $0.id == id } ?? 0) % palette.count]
    }

    /// Значок на цветной плашке, как у карточек панели эффектов
    private func tile(_ icon: String, _ col: Color, side: CGFloat) -> some View {
        Image(systemName: icon).font(.system(size: side * 0.52, weight: .semibold)).foregroundColor(.white)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
                .fill(LinearGradient(colors: [col, col.opacity(0.75)], startPoint: .top, endPoint: .bottom)))
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .padding(10)
                .frame(width: 260)
                .background(Color.primary.opacity(0.03))
            Divider()
            content
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(T("Поиск по справке"), text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.12), lineWidth: 1))
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if query.isEmpty {
                        ForEach(sections) { s in
                            let col = color(s.id), on = current == s.id
                            Button { current = s.id; target = s.id } label: {
                                HStack(spacing: 8) {
                                    tile(s.icon, col, side: 22)
                                    Text(s.title).font(.system(size: 12.5, weight: on ? .semibold : .regular)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 4).padding(.horizontal, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(col.opacity(on ? 0.16 : 0)))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(col.opacity(on ? 0.6 : 0), lineWidth: 1))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        let h = hits
                        if h.isEmpty {
                            Text(T("Ничего не найдено")).foregroundColor(.secondary).padding(6)
                        } else {
                            Text(Tf("Найдено: %@", "\(h.count)")).font(.caption).foregroundColor(.secondary).padding(.horizontal, 6)
                        }
                        ForEach(h, id: \.item.id) { r in
                            Button { current = r.sec.id; target = r.item.id } label: {
                                HStack(spacing: 8) {
                                    tile(r.sec.icon, color(r.sec.id), side: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(r.item.title).lineLimit(1)
                                        Text(r.sec.title).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 4).padding(.horizontal, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(sections) { s in
                        let col = color(s.id)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                tile(s.icon, col, side: 32)
                                Text(s.title).font(.title2.bold())
                            }
                            ForEach(s.items) { it in card(it, col).id(it.id) }
                        }
                        .id(s.id)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: target) { t in
                guard let t = t else { return }
                withAnimation { proxy.scrollTo(t, anchor: .top) }
                DispatchQueue.main.async { target = nil }
            }
            .onAppear {
                current = start ?? sections.first?.id ?? ""
                if let st = start { DispatchQueue.main.async { proxy.scrollTo(st, anchor: .top) } }
            }
        }
    }

    /// Пункт справки — карточка: цветная шапка с названием и текст под ней
    private func card(_ it: MHelpItem, _ col: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(highlight(it.title)).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(col.opacity(0.11))
            Text(highlight(it.text)).font(.system(size: 13)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(col.opacity(0.3), lineWidth: 1))
    }

    /// Найденные слова выделяются
    private func highlight(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        let words = query.lowercased().split(separator: " ").map(String.init).filter { $0.count >= 2 }
        guard !words.isEmpty else { return a }
        let low = s.lowercased()
        for w in words {
            var from = low.startIndex
            while let r = low.range(of: w, range: from..<low.endIndex) {
                let lo = low.distance(from: low.startIndex, to: r.lowerBound), len = low.distance(from: r.lowerBound, to: r.upperBound)
                let start = a.index(a.startIndex, offsetByCharacters: lo)
                let end = a.index(start, offsetByCharacters: len)
                a[start..<end].backgroundColor = .yellow.opacity(0.5)
                from = r.upperBound
            }
        }
        return a
    }
}
