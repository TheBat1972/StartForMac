import SwiftUI
import AppKit

// Поиск по настройкам «Пуска» из общего поиска: каждая запись знает вкладку, раздел и слова-синонимы.
// Клик открывает окно настроек на нужной вкладке, прокрученным к разделу.
// Новая настройка: добавьте запись в `SettingsIndex.entries` (вкладка — rawValue из SettingsView.Tab).

final class SettingsNavigator: ObservableObject {
    static let shared = SettingsNavigator()
    @Published var token = 0
    var pending = false
    var tab = ""
    var section = ""

    func go(tab: String, section: String) {
        self.tab = tab
        self.section = section
        pending = true
        token += 1
        (NSApp.delegate as? AppDelegate)?.openSettings()
    }
}

struct SettingEntry: Identifiable {
    let id = UUID()
    let tab: String        // interface, control, windows, finder, layout
    let section: String    // название раздела в окне настроек (как в section(T("…")))
    let title: String
    let words: String

    var tabTitle: String {
        switch tab {
        case "interface": return T("Интерфейс")
        case "assistant": return T("Помощник ИИ")
        case "control": return T("Управление")
        case "windows": return T("Окна")
        case "finder": return T("Finder и рабочий стол")
        case "layout": return T("Раскладка")
        case "updates": return T("Обновления")
        default: return T("О программе")
        }
    }
}

enum SettingsIndex {
    static var entries: [SettingEntry] {
        func e(_ tab: String, _ section: String, _ title: String, _ words: String = "") -> SettingEntry {
            SettingEntry(tab: tab, section: T(section), title: T(title), words: words)
        }
        return [
            e("interface", "Оформление", "Язык", "язык русский английский language english"),
            e("interface", "Оформление", "Тема", "светлая тёмная тема оформление appearance dark light"),
            e("interface", "Оформление", "Значки", "цветные значки иконки icons colored"),
            e("updates", "Обновления", "Проверять обновления автоматически", "обновить версия новая update upgrade"),
            e("interface", "Запуск", "Перезапускать «Пуск», если он закрылся сам", "сторож падение restart watchdog"),
            e("interface", "Запуск", "Запускать при входе в систему", "автозапуск автозагрузка вход login startup autostart"),
            e("interface", "Запуск", "Значок в верхней панели", "строка меню трей menu bar tray status"),
            e("interface", "Значки в «Программах»", "Значок «Монтаж» в «Программах»", "монтаж видео значок программы приложения установить скопировать launchpad медиа категория обновление убрать install montage icon applications copy media video editor"),
            e("assistant", "Подключение к сетям", "Настроить помощника ИИ…", "помощник ии ключ api deepseek openai openrouter модель сервис нейросеть assistant ai key model"),
            e("assistant", "Локальная нейросеть", "Установить или удалить локальную модель…", "локальная нейросеть модель ollama оллама установить удалить скачать без интернета qwen llm local ai"),
            e("interface", "Значки в «Программах»", "Значок «Загрузка и конвертация» в «Программах»", "загрузка конвертация конвертер скачать видео значок программы приложения установить скопировать launchpad отдельное приложение обновление убрать install convert download icon applications copy standalone"),
            e("interface", "Значки в «Программах»", "Значок «Рисунок» в «Программах»", "рисунок рисовалка паинт paint значок программы приложения установить скопировать launchpad графика фото категория обновление убрать install drawing icon applications copy graphics image editor"),
            e("interface", "Значки в «Программах»", "Значок «Файл менеджер» в «Программах»", "файл менеджер проводник две панели копировать файлы значок программы приложения установить скопировать launchpad утилиты отдельное приложение обновление убрать install file manager commander icon applications copy standalone"),
            e("interface", "Значки в «Программах»", "Отделить офис", "офис документ таблица презентация word excel powerpoint значок программы приложения установить скопировать launchpad работа отдельное приложение обновление убрать install office document table presentation icon applications copy standalone separate"),
            e("interface", "Окно «Пуска»", "Вернуть размер и положение окна по умолчанию…", "размер положение окно сбросить size position reset"),
            e("interface", "Окно «Пуска»", "Закрепить в Dock первым (справа от Finder)…", "dock закрепить первым pin"),
            e("interface", "Конвертер валют в поиске", "Конвертер валют в поиске", "валюта курс доллар евро рубль usd rub eur currency exchange"),
            e("interface", "Кнопки внизу меню", "Свернуть все окна", "кнопки внизу меню minimize buttons"),
            e("interface", "Кнопки внизу меню", "Показать стикеры", "кнопки внизу меню стикеры stickers buttons"),
            e("interface", "Кнопки внизу меню", "Горячие клавиши программы", "кнопки внизу меню сочетания hotkeys buttons"),
            e("interface", "Кнопки внизу меню", "Заблокировать экран", "кнопки внизу меню блокировка lock screen"),
            e("interface", "Кнопки внизу меню", "Выключить / Перезагрузить", "кнопки внизу меню выключение перезагрузка питание power shutdown restart"),
            e("interface", "Кнопки в верхней строке", "Не давать компьютеру уснуть", "кнопка чашка кофе не спать sleep caffeinate верхняя строка панель"),
            e("interface", "Кнопки в верхней строке", "Таймер, секундомер и напоминания", "кнопка таймер секундомер напоминания timer stopwatch reminders верхняя строка панель значок строка меню"),
            e("interface", "Кнопки в верхней строке", "Калькулятор", "кнопка калькулятор верхняя строка панель calculator"),
            e("interface", "Кнопки в верхней строке", "Умный буфер обмена", "кнопка буфер обмена история верхняя строка панель clipboard"),
            e("interface", "Значок «Пуска»", "Увеличение вместе с Dock", "иконка dock увеличение magnification"),
            e("interface", "Значок «Пуска»", "Высота увеличения", "иконка dock увеличение высота насколько растёт magnification level height"),
            e("interface", "Значок «Пуска»", "Окантовка значка", "иконка dock рамка outline border"),
            e("control", "Горячие клавиши", "Открыть или скрыть «StartForMac»", "сочетание хоткей клавиши открыть hotkey shortcut"),
            e("control", "Горячие клавиши", "Свернуть все окна", "сочетание хоткей клавиши свернуть hotkey shortcut minimize"),
            e("control", "Жест", "Открывать «StartForMac» жестом: большой + три пальца", "жест тачпад трекпад щипок gesture trackpad pinch"),
            e("control", "Буфер обмена", "Умный буфер обмена — ⇧⌘V", "история копирования вставка clipboard history paste"),
            e("control", "Буфер обмена", "Запоминать историю между запусками", "буфер обмена история запускать clipboard remember"),
            e("finder", "Finder и рабочий стол", "⌃Insert — копировать, ⇧Insert — вставить", "insert инсерт ctrl shift контрол шифт копировать вставить windows виндовс клавиши copy paste pc finder файндер файлы"),
            e("control", "Запись экрана", "Отправлять новые записи экрана в конвертор", "запись экрана видео конвертер screen recording convert"),
            e("control", "Запись экрана", "Начинать конвертацию сразу, без кнопки «Старт»", "запись экрана конвертация автоматически start"),
            e("control", "Запись экрана", "Папка слежения:", "запись экрана папка следить куда сохраняются watched folder screen recording"),
            e("windows", "Свернуть всё", "Возвращать окна, если экран пуст", "свернуть всё вернуть окна restore"),
            e("windows", "Свернуть всё", "Сворачивать по клику в Dock", "свернуть всё dock клик click"),
            e("windows", "Свернуть всё", "Не сворачивать «Пуск» и его программы", "свернуть всё исключение exclude"),
            e("windows", "Окна", "Окна по ⌃⌥ + стрелки", "половина экрана привязка snap tile left right"),
            e("windows", "Окна", "Переключение окон по ⌥Tab", "переключатель окон alt tab window switcher"),
            e("windows", "Окна", "Миниатюры окон", "превью thumbnails previews"),
            e("windows", "Окна", "Окна при наведении на значок в Dock", "dock наведение превью hover preview"),
            e("finder", "Finder и рабочий стол", "Убрать «Эфир активности» из строки меню", "эфир активности live activity плашка иконка строка меню значок обход защиты системы и приложений protection override универсальный доступ спрятать скрыть убрать menu bar icon hide disbar"),
            e("finder", "Finder и рабочий стол", "Кнопка «+» — новый чистый рабочий стол", "рабочий стол чистый убрать значки clean desktop"),
            e("finder", "Finder и рабочий стол", "⌘X в Finder — вырезать", "вырезать переместить файлы cut move"),
            e("finder", "Finder и рабочий стол", "Enter в Finder — открыть файл", "ввод открыть файл open return"),
            e("finder", "Finder и рабочий стол", "Delete в Finder — в Корзину", "удалить корзина trash delete"),
            e("finder", "Finder и рабочий стол", "⇧Delete в Finder — удалить мимо Корзины", "удалить сразу навсегда мимо корзины delete permanently"),
            e("finder", "Finder и рабочий стол", "«Создать» в контекстном меню Finder", "новый файл документ контекстное меню create new file context menu"),
            e("finder", "Finder и рабочий стол", "«Конвертировать в Пуске» в правом клике по файлам", "конвертировать конвертор видео аудио картинки контекстное меню правый клик convert converter context menu"),
            e("finder", "Finder и рабочий стол", "«Разобрать ИИ в Пуске» в правом клике по файлам", "разбор ии медиа видео аудио расшифровка каталог контекстное меню правый клик ai breakdown transcript catalog context menu"),
            e("finder", "Finder и рабочий стол", "«Анализ аудио и видео» в контекстном меню Finder", "анализ аудио видео медиа файл контекстное меню правый клик analyze media audio video context menu"),
            e("finder", "Finder и рабочий стол", "«Теги аудио» в контекстном меню Finder", "теги аудио mp3 flac m4a ogg контекстное меню правый клик редактор тегов audio tags context menu"),
            e("finder", "Finder и рабочий стол", "Кнопка «Сортировка» на панели Finder", "сортировка панель toolbar sort"),
            e("layout", "Раскладка", "Автоматический переключатель раскладки", "раскладка язык ввода русский английский keyboard layout switcher punto"),
            e("layout", "Раскладка", "Исправлять автоматически", "раскладка исправить слово auto correct"),
            e("layout", "Раскладка", "Скрыть системную плашку раскладки у курсора", "раскладка плашка индикатор cursor indicator"),
            e("layout", "Раскладка", "Флажок раскладки в строке меню", "раскладка флаг строка меню menu bar flag"),
            e("layout", "Раскладка", "Флаг раскладки на экране", "раскладка флаг экран on screen flag"),
            e("layout", "Раскладка", "Точка и запятая на клавише /?", "раскладка точка запятая косая черта слэш вопрос замена клавиш dot comma slash question key remap")
        ]
    }

    static func hits(_ q: String) -> [SettingEntry] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return entries.filter { ShortcutSearch.matches(q, [$0.title, $0.section, $0.tabTitle, $0.words]) }
    }
}
