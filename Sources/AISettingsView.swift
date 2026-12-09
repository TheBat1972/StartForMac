import SwiftUI
import AppKit

/// Настройки помощника ИИ: вкладка «Помощник ИИ» в настройках «Пуска» и раздел в настройках «Монтажа».
/// Сверху выбирается, какой помощник работает: сервис в сети или локальная нейросеть. У каждого свой профиль,
/// поэтому установка локальной модели не стирает данные сервиса и наоборот.
struct AIAssistantSettingsView: View {
    @State private var mode = AICfg.mode
    @State private var url = AICfg.cloudURL
    @State private var model = AICfg.cloudModel
    @State private var key = AIKey.read()
    @State private var visionModel = AICfg.visionModel
    @State private var lang = AICfg.speechLocale
    @State private var preset = 0
    @State private var checking = false
    @State private var result = ""
    @State private var resultOK: Bool?

    /// Подсказка в пустом поле ключа: у кого его взять — по адресу сервиса
    private var keyHint: String {
        let h = (URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.host ?? "").lowercased()
        let name: String?
        if h.contains("deepseek") { name = "DeepSeek" }
        else if h.contains("openai") { name = "ChatGPT (OpenAI)" }
        else if h.contains("openrouter") { name = "OpenRouter" }
        else if h.contains("anthropic") { name = "Claude (Anthropic)" }
        else if h.contains("googleapis") || h.contains("gemini") { name = "Gemini (Google)" }
        else if h.contains("mistral") { name = "Mistral" }
        else if h.contains("groq") { name = "Groq" }
        else if h.contains("x.ai") { name = "Grok (xAI)" }
        else { name = nil }
        return name.map { Tf("Спросите ключ у %@", $0) } ?? T("Спросите ключ у своего сервиса")
    }

    private func reload() {
        mode = AICfg.mode; url = AICfg.cloudURL; model = AICfg.cloudModel
        key = AIKey.read(); lang = AICfg.speechLocale; visionModel = AICfg.visionModel
    }

    private func save() {
        AICfg.cloudURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        AICfg.cloudModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        AIKey.write(key.trimmingCharacters(in: .whitespacesAndNewlines))
        AICfg.visionModel = visionModel.trimmingCharacters(in: .whitespacesAndNewlines)
        AICfg.speechLocale = lang
        resultOK = nil; result = ""
    }

    private var activeLine: String {
        if mode == "local" { return T("Работает локальная нейросеть") + " · " + AICfg.localModel }
        let host = URL(string: AICfg.cloudURL)?.host ?? AICfg.cloudURL
        return T("Работает сервис в сети") + " · " + host + " · " + AICfg.cloudModel
    }

    private func labeled<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack { Text(title).frame(width: 110, alignment: .trailing); content() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(T("Какой помощник работает")).font(.headline)
            Picker("", selection: Binding(get: { mode }, set: { v in
                mode = v
                AICfg.mode = v
                AIStatus.shared.refresh()
            })) {
                Text(T("Сервис в сети")).tag("cloud")
                Text(T("Локальная нейросеть")).tag("local")
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 6) {
                AILamp()
                Text(activeLine).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }

            Divider()

            // распознавание речи делает система, поэтому язык один для сервиса в сети и для локальной нейросети
            Text(T("Распознавание речи")).font(.headline)
            labeled(T("Язык речи в клипах")) {
                Picker("", selection: $lang) {
                    ForEach(AIAssistant.speechLanguages, id: \.code) { Text($0.name).tag($0.code) }
                }.labelsHidden()
            }
            Text(T("Действует на любого помощника: и на сервис в сети, и на локальную нейросеть. Выберите язык, на котором говорят в ваших роликах."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)

            Divider()

            Group {
                Text(T("Подключение к сетям")).font(.headline)
                Text(T("Подойдёт любой сервис с совместимым API: DeepSeek, OpenAI, OpenRouter. Нужен свой ключ."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                labeled(T("Сервис")) {
                    Picker("", selection: $preset) {
                        Text(T("Выбрать готовый…")).tag(0)
                        ForEach(Array(AIAssistant.presets.enumerated()), id: \.offset) { Text($0.element.name).tag($0.offset + 1) }
                    }
                    .labelsHidden()
                    .onChange(of: preset) { i in
                        guard i >= 1, i <= AIAssistant.presets.count else { return }
                        url = AIAssistant.presets[i - 1].url
                        model = AIAssistant.presets[i - 1].model
                        DispatchQueue.main.async { preset = 0 }
                    }
                }
                labeled(T("Адрес")) { TextField("", text: $url) }
                labeled(T("Модель")) { TextField("", text: $model) }
                labeled(T("Ключ")) { SecureField(keyHint, text: $key) }
                labeled(T("Модель для картинок")) {
                    TextField(AICfg.effectiveVisionModel.isEmpty ? T("не задана") : AICfg.effectiveVisionModel, text: $visionModel)
                }
                Text(T("Нужна, чтобы помощник смотрел кадры видео (титры по настроению, разборка видео). У DeepSeek и OpenAI подставляется сама; у другого сервиса укажите модель, которая читает изображения. Для локальной нейросети модель для картинок ставится ниже, в разделе «Локальная нейросеть»."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .opacity(mode == "local" ? 0.55 : 1)

            HStack(spacing: 8) {
                Button(T("Проверить соединение")) {
                    save()
                    checking = true
                    AIClient.check { ok, text in
                        checking = false
                        resultOK = ok
                        result = text
                    }
                }
                .disabled(checking)
                if checking { ProgressView().scaleEffect(0.5).frame(width: 16, height: 16) }
                if let ok = resultOK {
                    Circle().fill(ok ? Color.green : Color.red).frame(width: 9, height: 9)
                    Text(result).font(.caption).foregroundColor(.secondary).lineLimit(2)
                }
            }

            Divider()

            LocalAIContent()
        }
        .onChange(of: url) { _ in save() }
        .onChange(of: model) { _ in save() }
        .onChange(of: key) { _ in save() }
        .onChange(of: visionModel) { _ in save() }
        .onChange(of: lang) { _ in save() }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .aiConfigChanged)) { _ in reload() }
    }
}
