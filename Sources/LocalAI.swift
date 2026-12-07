import Foundation
import AppKit
import SwiftUI

/// «Локальная модель»: Ollama и нейросеть ставятся на этот Mac одной кнопкой (скачать, запустить, загрузить модель,
/// настроить помощника ИИ), а при необходимости удаляются целиком. Ключ и интернет после установки не нужны.

struct LocalAIError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

struct LocalAIModelInfo: Identifiable {
    let id: String          // имя модели, например qwen2.5:7b
    let size: Int64
}

enum LocalAI {
    static let api = URL(string: "http://127.0.0.1:11434")!
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var dataDir: URL { home.appendingPathComponent(".ollama") }

    // MARK: что установлено

    static var appCandidates: [URL] {
        [home.appendingPathComponent("Applications/Ollama.app"), URL(fileURLWithPath: "/Applications/Ollama.app")]
    }
    static var installedApps: [URL] { appCandidates.filter { FileManager.default.fileExists(atPath: $0.path) } }

    /// Исполняемый файл ollama: из приложения или поставленный отдельно (Homebrew и т. п.)
    static var cli: URL? {
        var paths = installedApps.map { $0.appendingPathComponent("Contents/Resources/ollama").path }
        paths += ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama"]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    // MARK: подбор модели под память

    struct Choice: Identifiable {
        let model: String
        let title: String
        let gb: Double
        var id: String { model }
    }
    static var choices: [Choice] {
        [Choice(model: "qwen2.5:3b", title: T("Лёгкая: быстро, ответы проще"), gb: 1.9),
         Choice(model: "qwen2.5:7b", title: T("Средняя: хороший баланс"), gb: 4.7),
         Choice(model: "qwen2.5:14b", title: T("Мощная: заметно умнее"), gb: 9.0),
         Choice(model: "qwen2.5:32b", title: T("Максимальная: для Mac с большой памятью"), gb: 20.0)]
    }
    /// Модели для картинок (Qwen3-VL, версия без «размышлений»: отвечает быстрее)
    static var visionChoices: [Choice] {
        [Choice(model: "qwen3-vl:4b-instruct", title: T("Для картинок, лёгкая"), gb: 3.3),
         Choice(model: "qwen3-vl:8b-instruct", title: T("Для картинок, точнее"), gb: 6.1)]
    }
    /// Лёгкая модель на проверке дала тот же результат, что и точная, но быстрее: она по умолчанию на любом Mac
    static var recommendedVision: Choice { visionChoices[0] }
    static var memoryGB: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 }
    /// Mac с процессором Intel: модель считается на процессоре, заметно медленнее, чем на Apple Silicon
    static var isIntel: Bool {
        #if arch(x86_64)
        return true
        #else
        return false
        #endif
    }
    /// Ollama требует macOS 14 (Sonoma) или новее
    static var osOK: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 14 }
    static var recommended: Choice {
        let c = choices
        if isIntel { return c[0] }
        if memoryGB >= 48 { return c[3] }
        if memoryGB >= 24 { return c[2] }
        if memoryGB >= 12 { return c[1] }
        return c[0]
    }
    static var freeDiskBytes: Int64 {
        let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? Int64.max
    }
    static func size(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    // MARK: сервер

    private static var server: Process?

    static func isRunning() async -> Bool {
        var r = URLRequest(url: api.appendingPathComponent("api/version"))
        r.timeoutInterval = 1.5
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    /// Запускает сервер напрямую из ollama (без окон и вопросов про установку в /usr/local/bin)
    @discardableResult
    static func startServer() -> Bool {
        if let s = server, s.isRunning { return true }
        guard let exe = cli else { return false }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["serve"]
        var env = ProcessInfo.processInfo.environment
        env["OLLAMA_HOST"] = "127.0.0.1:11434"
        env["OLLAMA_CONTEXT_LENGTH"] = "16384"          // длинные расшифровки речи не должны обрезаться
        env["OLLAMA_KEEP_ALIVE"] = "30m"                // модель остаётся в памяти между запросами: не грузится заново на каждую порцию кадров
        env["OLLAMA_FLASH_ATTENTION"] = "1"             // быстрее считает длинный контекст и картинки, меньше памяти
        env["OLLAMA_KV_CACHE_TYPE"] = "q8_0"            // кэш внимания вдвое компактнее
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        server = p
        return true
    }

    static func ensureRunning() async -> Bool {
        if await isRunning() { return true }
        guard startServer() else { return false }
        for _ in 0..<60 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if await isRunning() { return true }
        }
        return false
    }

    /// Перед запросом к локальной модели сервер поднимается сам, если он стоит, но не запущен
    static func whenReady(for url: URL, _ run: @escaping () -> Void) {
        let host = url.host?.lowercased() ?? ""
        guard (host == "localhost" || host == "127.0.0.1"), url.port == 11434, cli != nil else { run(); return }
        Task {
            _ = await ensureRunning()
            DispatchQueue.main.async { run() }
        }
    }

    // MARK: скачивание и установка

    fileprivate static var currentDownload: URLSessionDownloadTask?

    static func download(_ url: URL, progress: @escaping (Double, Int64, Int64) -> Void) async throws -> URL {
        let d = LocalAIDownloader()
        d.onProgress = progress
        let s = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            d.cont = c
            let t = s.downloadTask(with: url)
            currentDownload = t
            t.resume()
        }
    }

    static func run(_ exe: String, _ args: [String]) async -> Int32 {
        await withCheckedContinuation { (c: CheckedContinuation<Int32, Never>) in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { c.resume(returning: -1); return }
                p.waitUntilExit()
                c.resume(returning: p.terminationStatus)
            }
        }
    }

    /// Скачивает zip с Ollama; возвращает путь к архиву
    static func downloadApp(progress: @escaping (Double, Int64, Int64) -> Void) async throws -> URL {
        let urls = ["https://ollama.com/download/Ollama-darwin.zip",
                    "https://github.com/ollama/ollama/releases/latest/download/Ollama-darwin.zip"]
        var last: Error?
        for u in urls {
            do { return try await download(URL(string: u)!, progress: progress) }
            catch is CancellationError { throw CancellationError() }
            catch { last = error }
        }
        throw last ?? LocalAIError(text: T("Не удалось скачать Ollama"))
    }

    /// Распаковывает архив в «Программы» пользователя (права администратора не нужны)
    static func installApp(from zip: URL) async throws {
        let fm = FileManager.default
        let dest = home.appendingPathComponent("Applications")
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let tmp = fm.temporaryDirectory.appendingPathComponent("ollama-unpack-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp); try? fm.removeItem(at: zip) }
        guard await run("/usr/bin/ditto", ["-xk", zip.path, tmp.path]) == 0 else {
            throw LocalAIError(text: T("Не удалось распаковать архив Ollama"))
        }
        let app = tmp.appendingPathComponent("Ollama.app")
        guard fm.fileExists(atPath: app.path) else { throw LocalAIError(text: T("В архиве не нашлось Ollama")) }
        let target = dest.appendingPathComponent("Ollama.app")
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: app, to: target)
    }

    // MARK: модели

    static func installedModels() async -> [LocalAIModelInfo] {
        var r = URLRequest(url: api.appendingPathComponent("api/tags"))
        r.timeoutInterval = 4
        guard let (data, _) = try? await URLSession.shared.data(for: r),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["models"] as? [[String: Any]] else { return [] }
        return list.compactMap { m in
            guard let n = m["name"] as? String else { return nil }
            return LocalAIModelInfo(id: n, size: (m["size"] as? NSNumber)?.int64Value ?? 0)
        }
    }

    static func deleteModel(_ name: String) async -> Bool {
        var r = URLRequest(url: api.appendingPathComponent("api/delete"))
        r.httpMethod = "DELETE"
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": name])
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    /// Загрузка модели: прогресс идёт по самому большому файлу (остальные — мелочь)
    /// Обрыв связи не начинает загрузку заново: Ollama хранит недокачанные файлы, поэтому запрос просто повторяется
    /// и докачка идёт с того же места; сдаёмся, только если несколько попыток подряд не сдвинули загрузку
    static func pull(_ model: String, progress: @escaping (Int64, Int64) -> Void, retry: @escaping (Int) -> Void = { _ in },
                     phase: @escaping (String) -> Void = { _ in }) async throws {
        var best: Int64 = 0
        var idle = 0
        while true {
            do {
                try await pullOnce(model, progress: { w, t in
                    if w > best { best = w; idle = 0 }
                    progress(w, t)
                }, phase: phase)
                return
            } catch {
                if error is CancellationError || (error as NSError).code == NSURLErrorCancelled { throw error }
                idle += 1
                if idle > 8 { throw error }
                retry(idle)
                try await Task.sleep(nanoseconds: UInt64(min(idle, 5)) * 3_000_000_000)
                _ = await ensureRunning()
            }
        }
    }

    private static func pullOnce(_ model: String, progress: @escaping (Int64, Int64) -> Void, phase: @escaping (String) -> Void) async throws {
        var r = URLRequest(url: api.appendingPathComponent("api/pull"))
        r.httpMethod = "POST"
        r.timeoutInterval = 3600
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model, "stream": true])
        let (bytes, resp) = try await URLSession.shared.bytes(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw LocalAIError(text: T("Не удалось начать загрузку модели"))
        }
        var big: Int64 = 0
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let d = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            if let e = o["error"] as? String { throw LocalAIError(text: e) }
            // после скачивания Ollama ещё проверяет файлы и записывает модель: это минуты, и полоса стоит на 100%
            if let st = o["status"] as? String {
                if st.hasPrefix("verifying") { phase(T("проверяю файлы модели…")) }
                else if st.hasPrefix("writing") || st.hasPrefix("removing") { phase(T("записываю модель…")) }
            }
            let total = (o["total"] as? NSNumber)?.int64Value ?? 0
            let done = (o["completed"] as? NSNumber)?.int64Value ?? 0
            if total >= big && total > 50_000_000 { big = total; progress(done, total) }
        }
    }

    // MARK: удаление

    /// Останавливает сервер и убирает Ollama вместе со всеми моделями; настройки помощника возвращаются к исходным
    static func removeAll() -> String? {
        server?.terminate()
        server = nil
        for a in NSWorkspace.shared.runningApplications where a.localizedName == "Ollama" { a.terminate() }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-x", "ollama"]
        try? p.run(); p.waitUntilExit()
        Thread.sleep(forTimeInterval: 1.0)
        var failed: [String] = []
        for a in installedApps {
            do { try FileManager.default.trashItem(at: a, resultingItemURL: nil) } catch { failed.append(a.path) }
        }
        if FileManager.default.fileExists(atPath: dataDir.path) {
            do { try FileManager.default.removeItem(at: dataDir) } catch { failed.append(dataDir.path) }
        }
        // после удаления помощник возвращается к сервису в сети; его настройки не затронуты
        AICfg.mode = "cloud"
        UserDefaults.standard.removeObject(forKey: "ai.localModel")
        UserDefaults.standard.removeObject(forKey: "ai.localVisionModel")
        AIStatus.shared.refresh()
        return failed.isEmpty ? nil : failed.joined(separator: "\n")
    }

    /// Двойное подтверждение; true — удалено (или хотя бы начато)
    static func confirmAndRemove() -> Bool {
        let bytes = Int64(dirSize(dataDir))
        let a1 = NSAlert()
        a1.alertStyle = .warning
        a1.messageText = T("Удалить локальную модель и Ollama?")
        a1.informativeText = T("Будут остановлены и удалены Ollama и все загруженные модели") + " (" + size(bytes) + "). " +
            T("Чтобы пользоваться локальной моделью снова, их придётся скачать заново.")
        a1.addButton(withTitle: T("Отмена"))
        a1.addButton(withTitle: T("Продолжить…"))
        guard a1.runModal() == .alertSecondButtonReturn else { return false }
        let a2 = NSAlert()
        a2.alertStyle = .critical
        a2.messageText = T("Точно удалить?")
        a2.informativeText = T("Это нельзя отменить: модели из папки .ollama удаляются без корзины.")
        a2.addButton(withTitle: T("Не удалять"))
        a2.addButton(withTitle: T("Удалить навсегда"))
        guard a2.runModal() == .alertSecondButtonReturn else { return false }
        if let err = removeAll() {
            let a = NSAlert()
            a.messageText = T("Не всё удалось убрать")
            a.informativeText = err
            a.runModal()
        }
        return true
    }

    private static func dirSize(_ url: URL) -> Int {
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var n = 0
        for case let u as URL in en { n += (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        return n
    }
}

/// Скачивание файла с прогрессом
private final class LocalAIDownloader: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Double, Int64, Int64) -> Void)?
    var cont: CheckedContinuation<URL, Error>?

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            onProgress?(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let c = cont else { return }
        cont = nil
        if (downloadTask.response as? HTTPURLResponse)?.statusCode != 200 {
            c.resume(throwing: LocalAIError(text: T("Сервер скачивания не ответил")))
            return
        }
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("Ollama-\(UUID().uuidString).zip")
        do { try FileManager.default.moveItem(at: location, to: dst); c.resume(returning: dst) }
        catch { c.resume(throwing: error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let e = error, let c = cont else { return }
        cont = nil
        if (e as NSError).code == NSURLErrorCancelled { c.resume(throwing: CancellationError()) } else { c.resume(throwing: e) }
    }
}

// MARK: - Состояние окна

struct LocalAIStage: Identifiable {
    enum State { case pending, active, done, skipped, failed }
    let id: Int
    let title: String
    let weight: Double
    var state: State = .pending
    var fraction: Double?        // у активного этапа; nil — ход неизвестен
    var detail = ""
}

final class LocalAIModelState: ObservableObject {
    static let shared = LocalAIModelState()

    @Published var busy = false
    @Published var stages: [LocalAIStage] = []
    @Published var error = ""
    @Published var done = ""
    @Published var installed: [LocalAIModelInfo] = []
    @Published var appInstalled = false
    @Published var running = false
    @Published var selected = LocalAI.recommended.model
    @Published var selectedVision = LocalAI.recommendedVision.model
    private var task: Task<Void, Never>?

    /// Общий ход в долях от единицы: пропущенные этапы считаются выполненными
    var overall: Double {
        let total = stages.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return 0 }
        let got = stages.reduce(0.0) { acc, s in
            switch s.state {
            case .done, .skipped: return acc + s.weight
            case .active: return acc + s.weight * (s.fraction ?? 0)
            default: return acc
            }
        }
        return got / total
    }

    func refresh() {
        Task {
            let run = await LocalAI.isRunning()
            let list = run ? await LocalAI.installedModels() : []
            await MainActor.run {
                self.appInstalled = LocalAI.cli != nil
                self.running = run
                self.installed = list
            }
        }
    }

    private func stage(_ i: Int, _ f: @escaping (inout LocalAIStage) -> Void) {
        DispatchQueue.main.async { if i < self.stages.count { f(&self.stages[i]) } }
    }

    func cancel() {
        task?.cancel()
        LocalAI.currentDownloadCancel()
    }

    /// Всё одной кнопкой: место → Ollama → запуск → модель → настройка помощника
    func setup(vision: Bool = false) {
        guard !busy else { return }
        let model = vision ? selectedVision : selected
        let choice = (vision ? LocalAI.visionChoices : LocalAI.choices).first { $0.model == model }
        let needApp = LocalAI.cli == nil
        error = ""; done = ""
        stages = [
            LocalAIStage(id: 0, title: T("Проверка системы и места на диске"), weight: 2),
            LocalAIStage(id: 1, title: T("Скачивание Ollama"), weight: 12),
            LocalAIStage(id: 2, title: T("Установка Ollama"), weight: 3),
            LocalAIStage(id: 3, title: T("Запуск Ollama"), weight: 5),
            LocalAIStage(id: 4, title: T("Загрузка модели") + " " + model, weight: 68),
            LocalAIStage(id: 5, title: T("Настройка помощника и проверка"), weight: 10),
        ]
        busy = true
        task = Task {
            var current = 0
            do {
                // 1. система и место
                self.stage(0) { $0.state = .active }
                if !LocalAI.osOK { throw LocalAIError(text: T("Ollama работает на macOS 14 (Sonoma) и новее")) }
                let need = Int64(((choice?.gb ?? 5) + (needApp ? 1.0 : 0)) * 1.15 * 1_073_741_824)
                if LocalAI.freeDiskBytes < need {
                    throw LocalAIError(text: T("Мало места на диске: нужно примерно") + " " + LocalAI.size(need) + ", " +
                                       T("свободно") + " " + LocalAI.size(LocalAI.freeDiskBytes))
                }
                self.stage(0) { $0.state = .done }
                // 2–3. Ollama
                current = 1
                if needApp {
                    self.stage(1) { $0.state = .active; $0.fraction = 0 }
                    let zip = try await LocalAI.downloadApp { p, w, t in
                        self.stage(1) { $0.fraction = p; $0.detail = LocalAI.size(w) + " / " + LocalAI.size(t) }
                    }
                    self.stage(1) { $0.state = .done; $0.detail = "" }
                    current = 2
                    self.stage(2) { $0.state = .active }
                    try await LocalAI.installApp(from: zip)
                    self.stage(2) { $0.state = .done }
                } else {
                    self.stage(1) { $0.state = .skipped; $0.detail = T("уже установлена") }
                    self.stage(2) { $0.state = .skipped }
                }
                try Task.checkCancellation()
                // 4. запуск
                current = 3
                self.stage(3) { $0.state = .active }
                guard await LocalAI.ensureRunning() else { throw LocalAIError(text: T("Ollama не запустилась")) }
                self.stage(3) { $0.state = .done }
                // 5. модель
                current = 4
                let have = await LocalAI.installedModels().contains { $0.id == model }
                if have {
                    self.stage(4) { $0.state = .skipped; $0.detail = T("уже загружена") }
                } else {
                    self.stage(4) { $0.state = .active; $0.fraction = 0; $0.detail = T("подготовка…") }
                    try await LocalAI.pull(model, progress: { w, t in
                        self.stage(4) { $0.fraction = Double(w) / Double(max(t, 1)); $0.detail = LocalAI.size(w) + " / " + LocalAI.size(t) }
                    }, retry: { n in
                        self.stage(4) { $0.detail = T("связь оборвалась, докачиваю…") + " (" + String(n) + ")" }
                    }, phase: { text in
                        self.stage(4) { $0.detail = text }
                    })
                    self.stage(4) { $0.state = .done; $0.detail = "" }
                }
                try Task.checkCancellation()
                // 6. настройка и проверка
                current = 5
                self.stage(5) { $0.state = .active }
                await MainActor.run {
                    if vision {
                        AICfg.localVisionModel = model       // обычная модель и режим помощника не меняются
                    } else {
                        AICfg.localModel = model
                        AICfg.mode = "local"
                    }
                }
                let ok: Bool = await withCheckedContinuation { c in
                    DispatchQueue.main.async { AIClient.check { ok, _ in c.resume(returning: ok) } }
                }
                self.stage(5) { $0.state = .done; $0.detail = ok ? "" : T("модель отвечает медленно — проверьте позже") }
                await MainActor.run {
                    self.done = vision ? T("Готово: помощник ИИ на этом Mac теперь умеет смотреть картинки.")
                                       : T("Готово: помощник ИИ работает на этом Mac, без интернета и ключа.")
                    AIStatus.shared.refresh()
                    NotificationCenter.default.post(name: .aiConfigChanged, object: nil)
                }
            } catch {
                if error is CancellationError || (error as NSError).code == NSURLErrorCancelled {
                    self.stage(current) { $0.state = .failed; $0.detail = T("отменено") }
                    await MainActor.run { self.error = T("Установка отменена. Уже скачанное сохранится, повторный запуск продолжит с этого места.") }
                } else {
                    self.stage(current) { $0.state = .failed }
                    await MainActor.run { self.error = error.localizedDescription }
                }
            }
            await MainActor.run { self.busy = false }
            self.refresh()
        }
    }

    func use(_ name: String) {
        AICfg.localModel = name
        AICfg.mode = "local"
        done = T("Помощник ИИ теперь использует модель") + " " + name
        error = ""
        AIStatus.shared.refresh()
        NotificationCenter.default.post(name: .aiConfigChanged, object: nil)
    }

    /// Эта модель будет получать кадры
    func useForImages(_ name: String) {
        AICfg.localVisionModel = name
        done = T("Для картинок помощник использует модель") + " " + name
        error = ""
        NotificationCenter.default.post(name: .aiConfigChanged, object: nil)
    }

    func delete(_ name: String) {
        // модель тяжёлая, качать её заново долго: два подтверждения подряд
        let size = installed.first { $0.id == name }.map { LocalAI.size($0.size) } ?? ""
        let a1 = NSAlert()
        a1.alertStyle = .warning
        a1.messageText = Tf("Удалить модель %@?", name)
        a1.informativeText = (size.isEmpty ? "" : size + ". ") + T("Чтобы пользоваться ею снова, её придётся скачать заново.")
        a1.addButton(withTitle: T("Отмена"))
        a1.addButton(withTitle: T("Продолжить…"))
        guard a1.runModal() == .alertSecondButtonReturn else { return }
        let a2 = NSAlert()
        a2.alertStyle = .critical
        a2.messageText = T("Точно удалить?")
        a2.informativeText = Tf("Модель %@ будет удалена с этого Mac без корзины.", name)
        a2.addButton(withTitle: T("Не удалять"))
        a2.addButton(withTitle: T("Удалить навсегда"))
        guard a2.runModal() == .alertSecondButtonReturn else { return }
        if AICfg.localVisionModel == name { AICfg.localVisionModel = "" }
        Task {
            _ = await LocalAI.deleteModel(name)
            self.refresh()
        }
    }

    func removeEverything() {
        guard !busy, LocalAI.confirmAndRemove() else { return }
        stages = []; error = ""; done = T("Ollama и модели удалены.")
        installed = []; appInstalled = false; running = false
        NotificationCenter.default.post(name: .aiConfigChanged, object: nil)
        refresh()
    }
}

extension LocalAI {
    fileprivate static func currentDownloadCancel() { currentDownload?.cancel() }
}

// MARK: - Окно

struct LocalAIView: View {
    var body: some View {
        ScrollView { LocalAIContent().padding(18) }
            .frame(width: 520, height: 600)
    }
}

extension Notification.Name { static let aiConfigChanged = Notification.Name("aiConfigChanged") }

struct LocalAIContent: View {
    @ObservedObject private var m = LocalAIModelState.shared

    private func icon(_ s: LocalAIStage) -> some View {
        Group {
            switch s.state {
            case .pending: Image(systemName: "circle").foregroundColor(.secondary)
            case .active: ProgressView().scaleEffect(0.5).frame(width: 16, height: 16)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            case .skipped: Image(systemName: "checkmark.circle").foregroundColor(.secondary)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundColor(.red)
            }
        }
        .frame(width: 18)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(T("Локальная нейросеть")).font(.headline)
            Text(T("Помощник ИИ сможет работать без интернета и без ключа. Ollama и модель скачиваются один раз и настраиваются сами."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                row(T("Память Mac"), String(format: "%.0f", LocalAI.memoryGB) + " " + T("ГБ"))
                row(T("Ollama"), m.appInstalled ? T("установлена") : T("не установлена"))
                row(T("Сервер"), m.running ? T("запущен") : T("не запущен"))
            }

            Picker(T("Модель"), selection: $m.selected) {
                ForEach(LocalAI.choices) { c in
                    Text(c.title + " — " + c.model + ", ~" + String(format: "%.1f", c.gb) + " " + T("ГБ")
                         + (c.model == LocalAI.recommended.model ? " ★" : "")).tag(c.model)
                }
            }
            .disabled(m.busy)
            if LocalAI.isIntel {
                Text(T("У этого Mac процессор Intel: модель считается на процессоре и отвечает заметно медленнее, чем на Apple Silicon. Лучше взять лёгкую."))
                    .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Text(T("★ — подходит вашему Mac. Чем больше модель, тем умнее ответы и тем она медленнее и тяжелее."))
                .font(.caption).foregroundColor(.secondary)

            HStack {
                Button(T("Установить и настроить")) { m.setup() }.keyboardShortcut(.defaultAction).disabled(m.busy)
            }

            Divider()
            Text(T("Модель для картинок")).font(.headline)
            Text(T("Нужна, чтобы помощник смотрел кадры видео: титры по настроению, разборка видео. Ставится отдельно от основной модели; решаете вы. Лёгкая по умолчанию: на проверке она давала тот же результат, что и точная, но быстрее; точную можно выбрать, если в кадрах много мелких деталей."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker(T("Модель для картинок"), selection: $m.selectedVision) {
                ForEach(LocalAI.visionChoices) { c in
                    Text(c.title + " — " + c.model + ", ~" + String(format: "%.1f", c.gb) + " " + T("ГБ")
                         + (c.model == LocalAI.recommendedVision.model ? " ★" : "")).tag(c.model)
                }
            }
            .disabled(m.busy)
            Toggle(T("Смотреть картинки через сервис в сети, даже если текст считает локальная модель"), isOn: Binding(
                get: { AICfg.visionOnline }, set: { AICfg.visionOnline = $0; m.objectWillChange.send() }))
            Text(T("Речь, пересказы и тексты остаются на этом Mac, а кадры видео для разбора, разметки и каталога уходят в сервис в сети: он видит и работает заметно лучше. Нужны ключ и модель для картинок в разделе «Сервис в сети»."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(T("Установить модель для картинок")) { m.setup(vision: true) }.disabled(m.busy)
                if !AICfg.localVisionModel.isEmpty {
                    Text(T("Сейчас:") + " " + AICfg.localVisionModel).font(.caption).foregroundColor(.secondary)
                }
            }

            // ход установки, ошибка и итог общие для обеих моделей — текстовой и для картинок
            if !m.stages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        ProgressView(value: m.overall)
                        Text(String(format: "%.0f%%", m.overall * 100)).monospacedDigit().font(.caption).frame(width: 40, alignment: .trailing)
                    }
                    ForEach(m.stages) { s in
                        HStack(spacing: 6) {
                            icon(s)
                            Text(s.title).font(.callout).fontWeight(s.state == .active ? .semibold : .regular)
                                .foregroundColor(s.state == .pending ? .secondary : .primary)
                            Spacer()
                            if !s.detail.isEmpty { Text(s.detail).font(.caption).foregroundColor(.secondary).monospacedDigit() }
                        }
                        if s.state == .active, let f = s.fraction {
                            ProgressView(value: f).padding(.leading, 24)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            }

            if !m.error.isEmpty { Text(m.error).font(.callout).foregroundColor(.red).fixedSize(horizontal: false, vertical: true) }
            if !m.done.isEmpty { Text(m.done).font(.callout).foregroundColor(.green).fixedSize(horizontal: false, vertical: true) }

            if m.busy {
                Button(T("Отменить")) { m.cancel() }
            }


            if !m.installed.isEmpty {
                Divider()
                Text(T("Установленные модели")).font(.headline)
                ForEach(m.installed) { mi in
                    HStack {
                        Text(mi.id)
                        Text(LocalAI.size(mi.size)).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        if mi.id.contains("-vl") {
                            Button(T("Для картинок")) { m.useForImages(mi.id) }.disabled(m.busy)
                        } else {
                            Button(T("Использовать")) { m.use(mi.id) }.disabled(m.busy)
                        }
                        Button(T("Удалить")) { m.delete(mi.id) }.disabled(m.busy)
                    }
                }
            }

            LocalAIUpdatesView()

            if m.appInstalled || FileManager.default.fileExists(atPath: LocalAI.dataDir.path) {
                Divider()
                HStack {
                    Button(T("Удалить Ollama и все модели…")) { m.removeEverything() }.disabled(m.busy)
                    Spacer()
                }
                Text(T("Полностью убирает Ollama и загруженные модели с этого Mac. Нужно двойное подтверждение."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .onAppear { m.refresh() }
    }

    private func row(_ a: String, _ b: String) -> some View {
        HStack { Text(a).foregroundColor(.secondary).frame(width: 110, alignment: .leading); Text(b) }.font(.callout)
    }
}

final class LocalAIWindowController {
    static let shared = LocalAIWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = T("Локальная модель")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: LocalAIView())
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        LocalAIModelState.shared.refresh()
    }
}
