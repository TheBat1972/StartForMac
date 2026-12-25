# Таблица

Электронные таблицы для Mac: файлы Excel (.xlsx). Русский и английский, светлая и тёмная темы.

## Сборка

```
./build.sh dev      # быстро, только изменённое
./build.sh          # обычная сборка (arm64 + Intel)
```

Промежуточные файлы лежат в `build/`. Подпись берётся из `.sign.local`, а если его нет — из `../../.sign.local`.

## Главное правило совместимости

Лист, которого не касались, возвращается в файл теми же байтами. Части файла, которых программа не знает (макросы и другое), остаются как были. Формула с незнакомой функцией сохраняет значение, посчитанное Excel. Перед записью результат читается заново и проверяется, а копия исходного файла кладётся в `~/Library/Application Support/Table/Backups`.

## Из чего состоит

| Файл | Что делает |
|---|---|
| Xml.swift, Pack.swift | ZIP, XML, части книги и связи |
| Cells.swift | ячейки, строки, столбцы, адреса |
| SheetIO.swift, Book.swift | чтение и запись листов, общих строк, имён, «умных» таблиц |
| Styles.swift | шрифты, заливки, рамки, цвета темы |
| NumFmt.swift | форматы чисел и дат, разбор набранного |
| Lexer.swift, Parser.swift, Names.swift | формулы: знаки, выражение, русские названия функций |
| Functions.swift, Functions2.swift | сами функции |
| Engine.swift | пересчёт: кто от кого зависит |
| Editor.swift, Shift.swift, Moves.swift | правка, отмена, вставка строк, буфер, сортировка, фильтры |
| Grid.swift, Painter.swift | сетка: мышь, клавиши, рисование |
| Cond.swift, CondPanels.swift | условное форматирование: расчёт, значки, окна правил |
| CellFormat.swift | окно «Формат ячеек» |
| Art.swift | диаграммы и рисунки поверх ячеек: место, запись в файл |
| Ink.swift, InkHand.swift, InkEdit.swift, InkShape.swift, InkRibbon.swift | рисование от руки: линии и файл, мышь и трекпад, правка, узнавание фигур, вкладка «Рисование» |
| ChartKit.swift, ChartArt.swift, ChartTab.swift | диаграммы: разметка, рисование, вкладка на ленте |
| ChartFold.swift, ChartAxis.swift, ChartPane.swift | ряды и сложение одинаковых подписей, оси, панель настроек |
| Pivot.swift, PivotIO.swift, PivotEdit.swift, PivotPane.swift | сводные таблицы: расчёт, файл, действия, панель полей |
| Remarks.swift, RemarkPane.swift, Spell.swift, Protect.swift | рецензирование: примечания, орфография, защита листа и книги |
| Figure.swift, ObjectEdit.swift, Shapes.swift, Geometry.swift | картинки, фигуры и надписи: рисование, правка, каталог фигур |
| Picture.swift, PictureAdjust.swift, BackgroundRemoval.swift, Metafile.swift | правка рисунков: коррекция, обрезка, удаление фона, рисунки EMF и WMF |
| SignIcons.swift, IconPanel.swift, SymbolPanel.swift | значки и символы |
| MathText.swift, MathEditor.swift | математические формулы и окно их набора |
| Tools.swift, Validation.swift | флажки, форма, своя сортировка, повторы, текст по столбцам, умные таблицы, проверка данных |
| Outline.swift, NameBook.swift, Sparks.swift | группировка строк и столбцов, имена областей, маленькие графики в ячейках |
| ChartKinds.swift, ChartGallery.swift, ChartSolid.swift | виды диаграмм, их выбор и рекомендуемые; рисование объёмных, биржевых, лепестковых и поверхностей |
| ChartX.swift, ChartXArt.swift, ChartMap.swift | диаграммы нового образца (Excel 2016): каскад, воронка, дерево, солнечные лучи, статистические, карта |
| ChartParts.swift | выделение и правка частей диаграммы: заголовок, легенда, подписи, оси, доли |
| PivotChart.swift | сводная диаграмма: связь со сводной таблицей и панель полей |
| Slicer.swift, WideFilter.swift, GoalSeek.swift | срезы, расширенный фильтр, подбор параметра |
| Compare.swift, SheetTwin.swift | сравнение двух книг; копия листа с диаграммами и таблицами |
| Xls.swift | чтение старых книг .xls и перевод их в .xlsx |
| Print.swift | страница, печать, PDF |
| CellEditor.swift | набор в ячейке, строка формул, подсказки |
| Ribbon.swift, RibbonKit.swift, Panels.swift, Window.swift | лента, панели, окно |
| App.swift, Rescue.swift | программа, меню, копии, восстановление после сбоя |
| Localization.swift, Loc.swift, Habit.swift | язык, тема, память настроек |
