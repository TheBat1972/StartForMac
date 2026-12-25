import Foundation
import AppKit
import Security
import Speech
import SwiftUI

/// «Помощник ИИ»: настройки (адрес, модель, ключ), запросы к сервису с совместимым API (DeepSeek, OpenAI, OpenRouter, локальная модель)
/// и распознавание речи на месте — для расшифровки клипов.

enum AICfg {
    private static let d = UserDefaults.standard
    static let localURL = "http://localhost:11434/v1"
    private static var oldLocal: Bool { (d.string(forKey: "ai.baseURL") ?? "").contains(":11434") }

    /// Какой помощник работает: "cloud" — сервис в сети (свой ключ), "local" — нейросеть на этом Mac (Ollama)
    static var mode: String {
        get { d.string(forKey: "ai.mode") ?? (oldLocal ? "local" : "cloud") }
        set { d.set(newValue, forKey: "ai.mode") }
    }
    static var isLocalMode: Bool { mode == "local" }

    /// Профиль сервиса в сети
    static var cloudURL: String {
        get { oldLocal ? "https://api.deepseek.com" : (d.string(forKey: "ai.baseURL") ?? "https://api.deepseek.com") }
        set { d.set(newValue, forKey: "ai.baseURL") }
    }
    static var cloudModel: String {
        get { oldLocal ? "deepseek-flash" : modern(d.string(forKey: "ai.model") ?? "deepseek-flash") }
        set { d.set(newValue, forKey: "ai.model") }
    }
    /// Прежние имена моделей DeepSeek отключены: сохранённое в настройках старое имя заменяется на deepseek-flash
    private static func modern(_ m: String) -> String {
        guard cloudURL.lowercased().contains("deepseek.com") else { return m }
        let old = ["deepseek-chat", "deepseek-reasoner", "deepseek-v4-flash", "deepseek-v4-flash-vision-exp"]
        return old.contains(m.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ? "deepseek-flash" : m
    }
    /// Профиль локальной нейросети
    static var localModel: String {
        get { d.string(forKey: "ai.localModel") ?? (oldLocal ? (d.string(forKey: "ai.model") ?? "qwen2.5:7b") : "qwen2.5:7b") }
        set { d.set(newValue, forKey: "ai.localModel") }
    }

    /// Локальная модель для картинок (Qwen3-VL через Ollama); пусто — не установлена
    static var localVisionModel: String {
        get { d.string(forKey: "ai.localVisionModel") ?? "" }
        set { d.set(newValue, forKey: "ai.localVisionModel") }
    }

    /// Что используют запросы сейчас — по выбранному помощнику
    static var baseURL: String { isLocalMode ? localURL : cloudURL }
    static var model: String { isLocalMode ? localModel : cloudModel }

    /// Модель сервиса в сети, которая читает картинки (кадры видео); пусто — по адресу сервиса
    static var visionModel: String {
        get { d.string(forKey: "ai.visionModel") ?? "" }
        set { d.set(newValue, forKey: "ai.visionModel") }
    }
    /// Модель для картинок: заданная вручную, иначе известная для сервиса (DeepSeek — deepseek-flash, OpenAI — gpt-4o-mini)
    static var effectiveVisionModel: String {
        let v = visionModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !v.isEmpty { return modern(v) }
        let h = URL(string: cloudURL)?.host?.lowercased() ?? ""
        if h.contains("deepseek") { return "deepseek-flash" }
        if h.contains("openai") { return "gpt-4o-mini" }
        return ""
    }
    /// Помощник может смотреть картинки: у локального режима — если установлена модель для картинок, у сервиса в сети — если она задана
    /// Локальный помощник, но картинки смотрит сервис в сети (текст и речь остаются на этом Mac)
    static var visionOnline: Bool {
        get { d.bool(forKey: "ai.visionOnline") }
        set { d.set(newValue, forKey: "ai.visionOnline") }
    }
    static var visionViaCloud: Bool { isLocalMode && visionOnline }
    /// Картинки считает локальная модель (для неё кадров меньше и они мельче)
    static var visionIsLocal: Bool { isLocalMode && !visionOnline }
    static var canSee: Bool {
        if visionViaCloud { return !effectiveVisionModel.isEmpty && !AIKey.read().isEmpty }
        return isLocalMode ? !localVisionModel.isEmpty : !effectiveVisionModel.isEmpty
    }
    /// Модель, которой отправляются кадры
    static var visionModelInUse: String { isLocalMode && !visionOnline ? localVisionModel : effectiveVisionModel }
    /// Что делать, если помощник не видит картинки
    static var cannotSeeHint: String {
        visionViaCloud ? T("Для картинок через сервис в сети нужны ключ и модель для картинок: укажите их в настройках помощника, в разделе «Сервис в сети».") :
        isLocalMode ? T("Локальная нейросеть пока не читает картинки: установите модель для картинок в настройках помощника («Локальная нейросеть») или включите сервис в сети с такой моделью.")
                    : T("Для этого нужна модель, которая читает картинки: укажите её в настройках помощника («Модель для картинок»).")
    }

    /// Язык речи в клипах для распознавания
    static var speechLocale: String {
        get { d.string(forKey: "ai.speechLocale") ?? (Locale.preferredLanguages.first?.hasPrefix("ru") == true ? "ru-RU" : "en-US") }
        set { d.set(newValue, forKey: "ai.speechLocale") }
    }
}

/// Ключ хранится в связке ключей macOS, а не в настройках
enum AIKey {
    private static let service = "StartForMac.AIAssistant"
    private static let account = "apikey"

    static func read() -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func write(_ value: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Состояние связи с сервисом: серая лампочка — не настроено или не проверено, зелёная — есть связь, красная — нет
final class AIStatus: ObservableObject {
    static let shared = AIStatus()
    @Published var state = 0
    @Published var detail = ""

    func note(_ r: Result<String, AIClient.Failure>) {
        switch r {
        case .success: state = 1; detail = T("Соединение работает")
        case .failure(let e): state = 2; detail = e.text
        }
    }

    /// Не настроено — серая; иначе короткий запрос проверяет связь
    func refresh() {
        guard AIClient.ready, !AICfg.model.isEmpty else { state = 0; detail = T("Не настроено"); return }
        AIClient.check { _, _ in }
    }
}

/// Лампочка связи без подписи (подсказка при наведении)
struct AILamp: View {
    @ObservedObject private var st = AIStatus.shared
    var body: some View {
        Circle()
            .fill(st.state == 1 ? Color.green : (st.state == 2 ? Color.red : Color.gray.opacity(0.65)))
            .frame(width: 9, height: 9)
            .help(st.detail)
            .onAppear { if st.state == 0 && st.detail.isEmpty { st.refresh() } }
    }
}

enum AIClient {
    struct Failure: Error { let text: String }

    /// Локальной модели (Ollama, LM Studio) ключ не нужен
    static var isLocal: Bool {
        guard let h = URL(string: AICfg.baseURL)?.host?.lowercased() else { return false }
        return h == "localhost" || h == "127.0.0.1" || h == "::1"
    }
    static var ready: Bool { !AIKey.read().isEmpty || isLocal }

    static func endpoint(cloud: Bool = false) -> URL? {
        var s = (cloud ? AICfg.cloudURL : AICfg.baseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty { return nil }
        if !s.hasSuffix("/chat/completions") { s += "/chat/completions" }
        return URL(string: s)
    }

    /// Один запрос «система + пользователь»; ответ приходит в главном потоке. json — просим ответ строго в JSON
    /// images — кадры в JPEG: уходят вместе с текстом модели для картинок (только сервис в сети)
    static func chat(system: String, user: String, json: Bool, maxTokens: Int = 4000, images: [Data] = [],
                     completion done0: @escaping (Result<String, Failure>) -> Void) {
        let completion: (Result<String, Failure>) -> Void = { r in AIStatus.shared.note(r); done0(r) }
        let viaCloud = !images.isEmpty && AICfg.visionViaCloud      // кадры смотрит сервис в сети, даже если текст считает локальная модель
        guard let url = endpoint(cloud: viaCloud) else { completion(.failure(Failure(text: T("Неверный адрес сервиса")))); return }
        if !images.isEmpty && !AICfg.canSee { completion(.failure(Failure(text: AICfg.cannotSeeHint))); return }
        var userContent: Any = user
        if !images.isEmpty {
            var parts: [[String: Any]] = [["type": "text", "text": user]]
            for im in images {
                parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + im.base64EncodedString()]])
            }
            userContent = parts
        }
        // Ollama: запрос идёт в его собственный адрес /api/chat — только там можно задать окно модели (num_ctx).
        // Через совместимый адрес /v1 окно берётся из настроек сервера: если Ollama запущен не «Пуском» (своё приложение при входе),
        // это 2–4 тысячи токенов, и длинный запрос обрезался с начала вместе с инструкцией — модель просто возвращала текст как есть
        let native = (url.host == "localhost" || url.host == "127.0.0.1") && url.port == 11434
        let reqURL = native ? (URL(string: "http://127.0.0.1:11434/api/chat") ?? url) : url
        // локальная модель на слабом железе думает долго (длинная расшифровка + кадры): ждём до получаса, сервису в сети хватает трёх минут
        var req = URLRequest(url: reqURL, timeoutInterval: (url.host == "localhost" || url.host == "127.0.0.1") ? 1800 : 180)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = AIKey.read()
        if !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        // ответ в JSON, который не читается (оборван на пределе длины или пустой — у DeepSeek так изредка бывает),
        // запрашивается ещё раз сам; оборванный — с пределом ответа вдвое больше
        func run(attempt: Int, maxTok: Int) {
        var body: [String: Any] = [
            "model": images.isEmpty ? AICfg.model : AICfg.visionModelInUse,
            "messages": [["role": "system", "content": system], ["role": "user", "content": userContent]],
            "temperature": json ? 0.2 : 0.5,
            "stream": false,
            "max_tokens": maxTok,
        ]
        if json { body["response_format"] = ["type": "json_object"] }
        // DeepSeek по умолчанию «думает» перед ответом, и рассуждение съедает предел max_tokens: приходил пустой ответ с концом «length»
        // («Не удалось разобрать ответ помощника»). Нашим задачам (разбор в JSON) рассуждение не нужно — режим мышления выключен
        if (url.host ?? "").hasSuffix("deepseek.com") { body["thinking"] = ["type": "disabled"] }
        // то же для DeepSeek через OpenRouter: выключатель там называется иначе
        if (url.host ?? "").hasSuffix("openrouter.ai"), (body["model"] as? String ?? "").hasPrefix("deepseek/") { body["reasoning"] = ["enabled": false] }
        if native {
            var um: [String: Any] = ["role": "user", "content": user]
            if !images.isEmpty { um["images"] = images.map { $0.base64EncodedString() } }
            body = [
                "model": images.isEmpty ? AICfg.model : AICfg.visionModelInUse,
                "messages": [["role": "system", "content": system], um],
                "stream": false,
                "options": ["temperature": json ? 0.2 : 0.5, "num_ctx": 16384, "num_predict": maxTok],
            ]
            if json { body["format"] = "json" }
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let t0 = Date()
        if native { AIClient.log("→ \(reqURL.path) попытка \(attempt + 1), предел \(maxTok)\nSYSTEM: \(system.prefix(600))\nUSER: \(user.prefix(3000))") }
        LocalAI.whenReady(for: url) { URLSession.shared.dataTask(with: req) { data, resp, err in
            if native {
                let raw = data.flatMap { String(data: $0, encoding: .utf8) } ?? (err?.localizedDescription ?? "—")
                AIClient.log("← \(String(format: "%.1f", Date().timeIntervalSince(t0))) с: \(raw.prefix(4000))")
            }
            DispatchQueue.main.async {
                if let err = err { completion(.failure(Failure(text: err.localizedDescription))); return }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                if code >= 300 || code == 0 {
                    let msg = (obj?["error"] as? [String: Any])?["message"] as? String ?? obj?["error"] as? String
                    completion(.failure(Failure(text: msg ?? "HTTP \(code)")))
                    return
                }
                let choices = obj?["choices"] as? [[String: Any]]
                let message = (native ? obj?["message"] : choices?.first?["message"]) as? [String: Any]
                let content = message?["content"] as? String
                if json, content.flatMap({ AIClient.parseJSON($0) }) == nil {
                    // что именно пришло — в журнал: по нему видно, чем ответ не читается (журнал: ~/Library/Logs/Montage-AI.log)
                    AIClient.log("ответ не читается (попытка \(attempt + 1), конец: \(((native ? obj?["done_reason"] : choices?.first?["finish_reason"]) as? String) ?? "—")): \((content ?? "—").prefix(1500))")
                }
                if json, attempt < 2, content.flatMap({ AIClient.parseJSON($0) }) == nil {
                    let cut = ((native ? obj?["done_reason"] : choices?.first?["finish_reason"]) as? String) == "length"
                    run(attempt: attempt + 1, maxTok: cut && !AIClient.isLocal ? min(maxTok * 2, 8192) : maxTok)
                    return
                }
                guard let content = content else {
                    completion(.failure(Failure(text: T("Сервис вернул пустой ответ"))))
                    return
                }
                completion(.success(content))
            }
        }.resume() }
        }
        run(attempt: 0, maxTok: maxTokens)
    }

    /// Журнал запросов к локальной модели: ~/Library/Logs/Montage-AI.log (последние ~2 МБ)
    private static let logQ = DispatchQueue(label: "montage.ai.log")
    static func log(_ s: String) {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        let url = dir.appendingPathComponent("Montage-AI.log")
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] " + s + "\n\n"
        logQ.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let a = try? FileManager.default.attributesOfItem(atPath: url.path), (a[.size] as? Int ?? 0) > 2_000_000 { try? FileManager.default.removeItem(at: url) }
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
            else { try? Data(line.utf8).write(to: url) }
        }
    }

    /// Ответ модели → словарь JSON (модель может обернуть его в пояснения или в ```)
    static func parseJSON(_ s: String) -> [String: Any]? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = t.firstIndex(of: "{"), let b = t.lastIndex(of: "}"), a < b { t = String(t[a...b]) }
        if let d = t.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { return o }
        // DeepSeek и похожие модели часто отдают «почти JSON»: перевод строки прямо внутри текста, запятая перед закрывающей скобкой,
        // «умные» кавычки вокруг ключей — всё это чинится, смысл ответа не меняется
        guard let d = repairJSON(t).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    /// Чинит безобидные огрехи JSON: управляющие символы внутри строк, лишние запятые перед } и ], комментарии вида // в конце строки
    static func repairJSON(_ t: String) -> String {
        var out = ""
        out.reserveCapacity(t.count)
        var inStr = false, esc = false
        let chars = Array(t)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inStr {
                if esc { out.append(c); esc = false }
                else if c == "\\" { out.append(c); esc = true }
                else if c == "\"" { out.append(c); inStr = false }
                else if c == "\n" { out += "\\n" }
                else if c == "\r" { out += "\\r" }
                else if c == "\t" { out += "\\t" }
                else if let v = c.unicodeScalars.first?.value, v < 0x20 { out += " " }
                else { out.append(c) }
            } else {
                if c == "\"" { inStr = true; out.append(c) }
                else if c == "}" || c == "]" {
                    // запятая перед закрывающей скобкой — убрать
                    var k = out.endIndex
                    while k > out.startIndex {
                        let pk = out.index(before: k)
                        if out[pk].isWhitespace { k = pk } else { break }
                    }
                    if k > out.startIndex, out[out.index(before: k)] == "," { out.remove(at: out.index(before: k)) }
                    out.append(c)
                }
                else if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                    while i < chars.count, chars[i] != "\n" { i += 1 }
                    continue
                }
                else { out.append(c) }
            }
            i += 1
        }
        return out
    }

    static func jsonString(_ obj: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    /// Проверка соединения: короткий запрос; результат — строка для показа
    static func check(done: @escaping (Bool, String) -> Void) {
        guard ready else { AIStatus.shared.state = 0; AIStatus.shared.detail = T("Не настроено"); done(false, T("Не указан ключ")); return }
        chat(system: "Reply with the single word: OK", user: "ping", json: false, maxTokens: 8) { r in
            switch r {
            case .success: done(true, T("Соединение работает"))
            case .failure(let e): done(false, e.text)
            }
        }
    }
}

// MARK: настройки (окно и вкладки — в AISettingsView.swift)

enum AIAssistant {
    static var presets: [(name: String, url: String, model: String)] {
        [("DeepSeek", "https://api.deepseek.com", "deepseek-flash"),
         ("OpenAI", "https://api.openai.com/v1", "gpt-4o-mini"),
         ("OpenRouter", "https://openrouter.ai/api/v1", "deepseek/deepseek-v4.1-flash"),
        ]
    }

    static let speechLanguages: [(code: String, name: String)] = [
        ("ru-RU", "Русский"), ("en-US", "English (US)"), ("en-GB", "English (UK)"), ("de-DE", "Deutsch"), ("fr-FR", "Français"),
        ("es-ES", "Español"), ("it-IT", "Italiano"), ("uk-UA", "Українська"), ("tr-TR", "Türkçe"), ("pl-PL", "Polski"),
    ]

    /// Настройки помощника: в «Пуске» — вкладка «Помощник ИИ» окна настроек, в «Монтаже» — окно настроек, прокрученное к этому разделу
    static func showSettings() {
        if NSApp.delegate is AppDelegate {
            SettingsNavigator.shared.go(tab: "assistant", section: "")
        } else {
            MontageSettingsWindow.shared.show(focusAI: true)
        }
    }

    /// Если помощник не настроен — предлагает настроить. true — работать нельзя
    static func needSetup() -> Bool {
        if AIClient.ready { return false }
        let al = NSAlert()
        al.messageText = T("Помощник ИИ не настроен")
        al.informativeText = T("Укажите сервис и ключ — например, DeepSeek.")
        al.addButton(withTitle: T("Настроить…"))
        al.addButton(withTitle: T("Отмена"))
        if al.runModal() == .alertFirstButtonReturn { showSettings() }
        return true
    }
}

// MARK: распознавание речи

enum MSpeech {
    static func requestAuth(_ done: @escaping (Bool) -> Void) {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: done(true)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { st in DispatchQueue.main.async { done(st == .authorized) } }
        default: done(false)
        }
    }

    /// Слова с метками времени (секунды файла) на отрезке [from, to]. Блокирует поток — вызывать не из главного.
    /// Звук режется на куски по 50 секунд: у сервера Apple лимит около минуты. Сначала через интернет, при неудаче — на компьютере
    static func transcribe(path: String, from: Double, to: Double, locale: String,
                           progress: @escaping (Double) -> Void) -> (words: [MSubs.Word], error: String?) {
        guard let ff = ToolsManager.shared.tools?.ffmpeg else { return ([], T("Не найден ffmpeg")) }
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)), rec.isAvailable else {
            return ([], T("Распознавание речи для этого языка сейчас недоступно"))
        }
        var words: [MSubs.Word] = []
        var lastError: String?
        let chunk = 50.0
        var t = from
        while t < to - 0.2 {
            let len = min(chunk, to - t)
            let wav = FileManager.default.temporaryDirectory.appendingPathComponent("ai_\(UUID().uuidString).wav")
            let p = Process()
            p.executableURL = ff
            p.arguments = ["-hide_banner", "-nostats", "-loglevel", "error", "-y", "-ss", String(format: "%.3f", t), "-t", String(format: "%.3f", len),
                           "-i", path, "-vn", "-ac", "1", "-ar", "16000", wav.path]
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run(); p.waitUntilExit() } catch { return (words, error.localizedDescription) }
            defer { try? FileManager.default.removeItem(at: wav) }
            guard FileManager.default.fileExists(atPath: wav.path) else { t += chunk; continue }

            // сначала сервер Apple (через интернет): он точнее; нет сети или ошибка — распознавание на самом компьютере
            func recognize(onDevice: Bool) -> (SFSpeechRecognitionResult?, Error?) {
                let req = SFSpeechURLRecognitionRequest(url: wav)
                req.shouldReportPartialResults = false
                req.requiresOnDeviceRecognition = onDevice
                let sem = DispatchSemaphore(value: 0)
                var result: SFSpeechRecognitionResult?
                var failure: Error?
                var finished = false
                let task = rec.recognitionTask(with: req) { r, e in
                    if finished { return }
                    if let r = r, r.isFinal { result = r; finished = true; sem.signal() }
                    else if let e = e { failure = e; finished = true; sem.signal() }
                }
                if sem.wait(timeout: .now() + 180) == .timedOut { task.cancel(); return (nil, NSError(domain: "AISpeech", code: 1, userInfo: [NSLocalizedDescriptionKey: T("Распознавание речи не ответило")])) }
                return (result, failure)
            }
            var attempt = recognize(onDevice: false)
            if attempt.0 == nil, rec.supportsOnDeviceRecognition { attempt = recognize(onDevice: true) }
            if let r = attempt.0 {
                for sg in r.bestTranscription.segments {
                    let text = sg.substring.trimmingCharacters(in: .whitespaces)
                    if text.isEmpty { continue }
                    words.append(MSubs.Word(text: text, start: t + sg.timestamp, end: t + sg.timestamp + max(0.1, sg.duration)))
                }
            } else if let e = attempt.1 {
                lastError = e.localizedDescription        // в куске без речи сервис отвечает ошибкой: это не страшно
            }
            t += chunk
            progress(min(1, (t - from) / max(0.1, to - from)))
        }
        return (words, words.isEmpty ? lastError : nil)
    }
}
