import Foundation

/// Подогрев локальной модели: Ollama загружает её в память заранее (пустой запрос), пока пользователь выбирает настройки,
/// и первый настоящий запрос не ждёт загрузку. Для сервиса в сети ничего не делает.
enum LocalAIWarmUp {
    static func run(vision: Bool) {
        guard AICfg.isLocalMode, !(vision && AICfg.visionViaCloud) else { return }
        let name = vision ? AICfg.localVisionModel : AICfg.localModel
        guard !name.isEmpty, let url = URL(string: "http://127.0.0.1:11434/api/generate") else { return }
        Task.detached(priority: .utility) {
            guard await LocalAI.ensureRunning() else { return }
            var r = URLRequest(url: url, timeoutInterval: 600)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": name, "keep_alive": "30m"])
            _ = try? await URLSession.shared.data(for: r)
        }
    }
}
