// Названия функций: в файле всегда английские, на экране — на языке программы.
import Foundation

enum Names {
    private static let list = """
    SUM СУММ|SUMIF СУММЕСЛИ|SUMIFS СУММЕСЛИМН|SUMPRODUCT СУММПРОИЗВ|SUMSQ СУММКВ|SUMX2MY2 СУММРАЗНКВ|SUMX2PY2 СУММСУММКВ|SUMXMY2 СУММКВРАЗН
    AVERAGE СРЗНАЧ|AVERAGEA СРЗНАЧА|AVERAGEIF СРЗНАЧЕСЛИ|AVERAGEIFS СРЗНАЧЕСЛИМН|COUNT СЧЁТ|COUNTA СЧЁТЗ|COUNTBLANK СЧИТАТЬПУСТОТЫ|COUNTIF СЧЁТЕСЛИ|COUNTIFS СЧЁТЕСЛИМН
    MIN МИН|MAX МАКС|MINA МИНА|MAXA МАКСА|MINIFS МИНЕСЛИ|MAXIFS МАКСЕСЛИ|MEDIAN МЕДИАНА|MODE МОДА|MODE.SNGL МОДА.ОДН|LARGE НАИБОЛЬШИЙ|SMALL НАИМЕНЬШИЙ|RANK РАНГ|RANK.EQ РАНГ.РВ|RANK.AVG РАНГ.СР
    STDEV СТАНДОТКЛОН|STDEV.S СТАНДОТКЛОН.В|STDEVP СТАНДОТКЛОНП|STDEV.P СТАНДОТКЛОН.Г|VAR ДИСП|VAR.S ДИСП.В|VARP ДИСПР|VAR.P ДИСП.Г|PERCENTILE ПЕРСЕНТИЛЬ|PERCENTILE.INC ПРОЦЕНТИЛЬ.ВКЛ|QUARTILE КВАРТИЛЬ|QUARTILE.INC КВАРТИЛЬ.ВКЛ
    CORREL КОРРЕЛ|SLOPE НАКЛОН|INTERCEPT ОТРЕЗОК|FORECAST ПРЕДСКАЗ|FORECAST.LINEAR ПРЕДСКАЗ.ЛИНЕЙН|RSQ КВПИРСОН|GEOMEAN СРГЕОМ|HARMEAN СРГАРМ|AVEDEV СРОТКЛ
    IF ЕСЛИ|IFS ЕСЛИМН|IFERROR ЕСЛИОШИБКА|IFNA ЕСНД|AND И|OR ИЛИ|NOT НЕ|XOR ИСКЛИЛИ|SWITCH ПЕРЕКЛЮЧ|TRUE ИСТИНА|FALSE ЛОЖЬ|CHOOSE ВЫБОР
    VLOOKUP ВПР|HLOOKUP ГПР|LOOKUP ПРОСМОТР|XLOOKUP ПРОСМОТРX|MATCH ПОИСКПОЗ|XMATCH ПОИСКПОЗX|INDEX ИНДЕКС|OFFSET СМЕЩ|INDIRECT ДВССЫЛ|ADDRESS АДРЕС|ROW СТРОКА|ROWS ЧСТРОК|COLUMN СТОЛБЕЦ|COLUMNS ЧИСЛСТОЛБ|AREAS ОБЛАСТИ|TRANSPOSE ТРАНСП|HYPERLINK ГИПЕРССЫЛКА|FORMULATEXT Ф.ТЕКСТ
    FILTER ФИЛЬТР|SORT СОРТ|UNIQUE УНИК|SEQUENCE ПОСЛЕДОВ
    ROUND ОКРУГЛ|ROUNDUP ОКРУГЛВВЕРХ|ROUNDDOWN ОКРУГЛВНИЗ|MROUND ОКРУГЛТ|CEILING ОКРВВЕРХ|CEILING.MATH ОКРВВЕРХ.МАТ|FLOOR ОКРВНИЗ|FLOOR.MATH ОКРВНИЗ.МАТ|INT ЦЕЛОЕ|TRUNC ОТБР|EVEN ЧЁТН|ODD НЕЧЁТ|ABS ABS|SIGN ЗНАК|SQRT КОРЕНЬ|SQRTPI КОРЕНЬПИ|POWER СТЕПЕНЬ|EXP EXP|LN LN|LOG LOG|LOG10 LOG10|MOD ОСТАТ|QUOTIENT ЧАСТНОЕ|GCD НОД|LCM НОК|FACT ФАКТР|COMBIN ЧИСЛКОМБ|PERMUT ПЕРЕСТ|PRODUCT ПРОИЗВЕД|PI ПИ|RAND СЛЧИС|RANDBETWEEN СЛУЧМЕЖДУ
    SIN SIN|COS COS|TAN TAN|ASIN ASIN|ACOS ACOS|ATAN ATAN|ATAN2 ATAN2|SINH SINH|COSH COSH|TANH TANH|DEGREES ГРАДУСЫ|RADIANS РАДИАНЫ|SUBTOTAL ПРОМЕЖУТОЧНЫЕ.ИТОГИ|AGGREGATE АГРЕГАТ|MMULT МУМНОЖ
    TEXT ТЕКСТ|VALUE ЗНАЧЕН|NUMBERVALUE ЧЗНАЧ|FIXED ФИКСИРОВАННЫЙ|DOLLAR РУБЛЬ|T Т|N Ч|LEN ДЛСТР|LEFT ЛЕВСИМВ|RIGHT ПРАВСИМВ|MID ПСТР|FIND НАЙТИ|SEARCH ПОИСК|REPLACE ЗАМЕНИТЬ|SUBSTITUTE ПОДСТАВИТЬ|UPPER ПРОПИСН|LOWER СТРОЧН|PROPER ПРОПНАЧ|TRIM СЖПРОБЕЛЫ|CLEAN ПЕЧСИМВ|CONCATENATE СЦЕПИТЬ|CONCAT СЦЕП|TEXTJOIN ОБЪЕДИНИТЬ|REPT ПОВТОР|EXACT СОВПАД|CHAR СИМВОЛ|CODE КОДСИМВ|UNICHAR ЮНИСИМВ|UNICODE UNICODE
    TODAY СЕГОДНЯ|NOW ТДАТА|DATE ДАТА|TIME ВРЕМЯ|YEAR ГОД|MONTH МЕСЯЦ|DAY ДЕНЬ|HOUR ЧАС|MINUTE МИНУТЫ|SECOND СЕКУНДЫ|WEEKDAY ДЕНЬНЕД|WEEKNUM НОМНЕДЕЛИ|ISOWEEKNUM НОМНЕДЕЛИ.ISO|DATEVALUE ДАТАЗНАЧ|TIMEVALUE ВРЕМЗНАЧ|EDATE ДАТАМЕС|EOMONTH КОНМЕСЯЦА|DATEDIF РАЗНДАТ|DAYS ДНИ|DAYS360 ДНЕЙ360|NETWORKDAYS ЧИСТРАБДНИ|WORKDAY РАБДЕНЬ|YEARFRAC ДОЛЯГОДА
    ISBLANK ЕПУСТО|ISERROR ЕОШИБКА|ISERR ЕОШ|ISNA ЕНД|ISNUMBER ЕЧИСЛО|ISTEXT ЕТЕКСТ|ISNONTEXT ЕНЕТЕКСТ|ISLOGICAL ЕЛОГИЧ|ISEVEN ЕЧЁТН|ISODD ЕНЕЧЁТ|ISREF ЕССЫЛКА|ISFORMULA ЕФОРМУЛА|NA НД|TYPE ТИП|ERROR.TYPE ТИП.ОШИБКИ|SHEET ЛИСТ|SHEETS ЛИСТЫ
    PMT ПЛТ|PV ПС|FV БС|NPER КПЕР|RATE СТАВКА|NPV ЧПС|IRR ВСД|IPMT ПРПЛТ|PPMT ОСПЛТ|SLN АПЛ|XNPV ЧИСТНЗ|XIRR ЧИСТВНДОХ
    """
    /// Функции новых версий Excel пишутся в файл с приставкой, иначе Excel покажет #ИМЯ?
    private static let later: Set<String> = ["MINIFS", "MAXIFS", "IFS", "SWITCH", "XOR", "IFNA", "XLOOKUP", "XMATCH", "CONCAT", "TEXTJOIN", "FORMULATEXT", "MODE.SNGL", "RANK.EQ", "RANK.AVG", "STDEV.S", "STDEV.P", "VAR.S", "VAR.P",
        "PERCENTILE.INC", "QUARTILE.INC", "FORECAST.LINEAR", "CEILING.MATH", "FLOOR.MATH", "NUMBERVALUE", "UNICHAR", "UNICODE", "ISOWEEKNUM", "DAYS", "ISFORMULA", "SHEET", "SHEETS", "UNIQUE", "SEQUENCE", "AGGREGATE"]
    private static let sheets: Set<String> = ["FILTER", "SORT"]
    static let pairs: [(en: String, ru: String)] = list.split(whereSeparator: { $0 == "|" || $0 == "\n" }).compactMap { x -> (en: String, ru: String)? in
        let p = x.split(separator: " ").map(String.init)
        return p.count == 2 ? (en: p[0], ru: p[1]) : nil
    }
    private static let ruOf = Dictionary(pairs.map { ($0.en, $0.ru) }, uniquingKeysWith: { a, _ in a })
    private static let enOf = Dictionary(pairs.map { (plain($0.ru), $0.en) }, uniquingKeysWith: { a, _ in a })
    private static func plain(_ s: String) -> String { s.uppercased().replacingOccurrences(of: "Ё", with: "Е") }

    /// Набранное или прочитанное имя → английское. Незнакомое остаётся как есть
    static func canon(_ s: String, _ loc: Bool) -> String {
        var u = s.uppercased()
        for p in ["_XLFN._XLWS.", "_XLFN.", "_XLWS."] where u.hasPrefix(p) { let k = String(u.dropFirst(p.count)); if ruOf[k] != nil { return k }; return s }
        if ruOf[u] != nil { return u }
        if loc, let e = enOf[plain(s)] { return e }
        u = ruOf[u] != nil ? u : s
        return u
    }
    static func file(_ s: String) -> String { later.contains(s) ? "_xlfn." + s : (sheets.contains(s) ? "_xlfn._xlws." + s : s) }
    static func local(_ s: String) -> String { ruOf[s] ?? s }
    /// Подсказки при наборе
    static func hints(_ q: String) -> [String] {
        let p = plain(q)
        guard !p.isEmpty else { return [] }
        var out: [String] = []
        for x in pairs where plain(Loc.english ? x.en : x.ru).hasPrefix(p) || (!Loc.english && x.en.hasPrefix(p)) { out.append(x.en) }
        return Array(out.sorted { local($0).count < local($1).count }.prefix(9))
    }
}
