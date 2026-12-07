import SwiftUI

// MARK: - Новые версии установленных локальных моделей
//
// Как и сам «Пуск», раз в сутки (и по кнопке) сверяет модели с реестром Ollama: у каждой установленной модели сравнивается набор файлов
// (config и слои) из локального манифеста ~/.ollama/models/manifests/… и из манифеста в registry.ollama.ai. Если набор отличается,
// вышла новая версия: в настройках помощника появляется сообщение с кнопкой «Обновить». Обновление — обычная загрузка модели
// (Ollama докачивает только изменившиеся файлы). Сервер для проверки не нужен; запускается он только при обновлении.

final class LocalAIUpdates: ObservableObject, @unchecked Sendable {
    static let shared = LocalAIUpdates()

    @Published var outdated: [String] = []
    @Published var status = ""
    @Published var checking = false
    @Published var updating: String?
    @Published var progress: Double?
    @Published var error = ""
    private var timer: Timer?

    static var auto: Bool {
        get { UserDefaults.standard.object(forKey: "ai.modelUpdate.auto") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "ai.modelUpdate.auto") }
    }
    private static let lastKey = "ai.modelUpdate.last"
    private static let foundKey = "ai.modelUpdate.found"
    private static let interval: Double = 24 * 3600

    /// Модели из каталога манифестов Ollama: «имя:тег» и файл манифеста
    static func localManifests() -> [(name: String, file: URL)] {
        let root = LocalAI.dataDir.appendingPathComponent("models/manifests/registry.ollama.ai/library")
        let fm = FileManager.default
        var out: [(name: String, file: URL)] = []
        for m in ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted() where !m.hasPrefix(".") {
            let dir = root.appendingPathComponent(m)
            for t in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where !t.hasPrefix(".") {
                out.append(("\(m):\(t)", dir.appendingPathComponent(t)))
            }
        }
        return out
    }
    static var hasModels: Bool { !localManifests().isEmpty }

    /// Набор файлов модели из манифеста (config и слои)
    private static func digests(_ data: Data) -> Set<String>? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var s = Set<String>()
        if let c = (o["config"] as? [String: Any])?["digest"] as? String { s.insert(c) }
        for l in (o["layers"] as? [[String: Any]]) ?? [] { if let d = l["digest"] as? String { s.insert(d) } }
        return s.isEmpty ? nil : s
    }

    // MARK: расписание

    func start() {
        if let saved = UserDefaults.standard.stringArray(forKey: Self.foundKey) {
            let have = Set(Self.localManifests().map { $0.name })
            outdated = saved.filter { have.contains($0) }
        }
        guard LocalAIUpdates.auto, timer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.checkIfDue() }
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func setAuto(_ on: Bool) {
        LocalAIUpdates.auto = on
        if on { start() } else { timer?.invalidate(); timer = nil }
    }

    private func checkIfDue() {
        guard LocalAIUpdates.auto, !checking, updating == nil, LocalAIUpdates.hasModels else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastKey)
        if Date().timeIntervalSince1970 - last >= Self.interval - 300 { check(manual: false) }
    }

    // MARK: проверка

    func check(manual: Bool) {
        guard !checking, updating == nil else { return }
        let list = Self.localManifests()
        guard !list.isEmpty else { status = T("Локальных моделей нет."); outdated = []; return }
        checking = true
        error = ""
        if manual { status = T("Проверяю…") }
        Task {
            var newer: [String] = []
            var checked = 0
            var failed = false
            for item in list {
                let parts = item.name.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2, let url = URL(string: "https://registry.ollama.ai/v2/library/\(parts[0])/manifests/\(parts[1])"),
                      let localData = try? Data(contentsOf: item.file), let local = Self.digests(localData) else { continue }
                var r = URLRequest(url: url, timeoutInterval: 20)
                r.setValue("application/vnd.docker.distribution.manifest.v2+json", forHTTPHeaderField: "Accept")
                guard let (data, resp) = try? await URLSession.shared.data(for: r) else { failed = true; continue }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 404 { continue }                    // своя или переименованная модель: в реестре её нет
                guard code == 200, let remote = Self.digests(data) else { failed = true; continue }
                checked += 1
                // новая версия — только если в реестре есть файлы, которых на диске нет (само различие манифестов ничего не значит:
                // Ollama может хранить свою запись манифеста, и тогда та же модель выглядела бы устаревшей)
                let blobs = LocalAI.dataDir.appendingPathComponent("models/blobs")
                let missing = remote.contains { !FileManager.default.fileExists(atPath: blobs.appendingPathComponent($0.replacingOccurrences(of: ":", with: "-")).path) }
                if remote != local && missing { newer.append(item.name) }
            }
            let newerF = newer, checkedF = checked, failedF = failed
            await MainActor.run {
                self.checking = false
                if failedF && checkedF == 0 {
                    self.status = T("Не удалось проверить новые версии моделей.")
                    return
                }
                if !failedF { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastKey) }
                self.outdated = newerF
                UserDefaults.standard.set(newerF, forKey: Self.foundKey)
                self.status = newerF.isEmpty ? T("У всех моделей последняя версия") : Tf("Вышли новые версии моделей: %@", String(newerF.count))
            }
        }
    }

    // MARK: обновление

    func update(_ name: String) {
        guard updating == nil, !LocalAIModelState.shared.busy else { return }
        updating = name
        progress = nil
        error = ""
        Task {
            do {
                guard await LocalAI.ensureRunning() else { throw LocalAIError(text: T("Не удалось запустить Ollama")) }
                try await LocalAI.pull(name, progress: { w, t in
                    DispatchQueue.main.async { self.progress = t > 0 ? Double(w) / Double(t) : nil }
                })
                await MainActor.run {
                    self.outdated.removeAll { $0 == name }
                    UserDefaults.standard.set(self.outdated, forKey: Self.foundKey)
                    self.status = Tf("Модель %@ обновлена", name)
                }
            } catch {
                await MainActor.run { self.error = error.localizedDescription }
            }
            await MainActor.run { self.updating = nil; self.progress = nil }
            LocalAIModelState.shared.refresh()
        }
    }
}

/// Блок в настройках помощника, в таком же виде, как обновления самого «Пуска»
struct LocalAIUpdatesView: View {
    @ObservedObject private var u = LocalAIUpdates.shared
    @State private var auto = LocalAIUpdates.auto

    var body: some View {
        Group {
            if LocalAIUpdates.hasModels {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                    Text(T("Обновления моделей")).font(.headline)
                    Toggle(T("Проверять новые версии моделей автоматически"), isOn: Binding(get: { auto }, set: { auto = $0; u.setAuto($0) }))
                    ForEach(u.outdated, id: \.self) { name in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill").foregroundColor(.accentColor)
                                Text(Tf("Вышла новая версия модели %@", name)).fontWeight(.semibold)
                                Spacer()
                                Button(T("Обновить")) { u.update(name) }
                                    .buttonStyle(MButtonStyle(prominent: true))
                                    .disabled(u.updating != nil || LocalAIModelState.shared.busy)
                            }
                            if u.updating == name {
                                if let p = u.progress { ProgressView(value: p) } else { ProgressView().progressViewStyle(.linear) }
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.75))
                    }
                    if !u.error.isEmpty { Text(u.error).font(.callout).foregroundColor(.red).fixedSize(horizontal: false, vertical: true) }
                    HStack {
                        Text(u.status.isEmpty ? T("Новые версии моделей проверяются раз в сутки.") : u.status).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button(T("Проверить сейчас")) { u.check(manual: true) }.disabled(u.checking || u.updating != nil)
                    }
                    Text(T("Скачиваются только изменившиеся части модели."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .onAppear { if !u.outdated.isEmpty && !u.checking && u.updating == nil { u.check(manual: false) } }      // старое сообщение проверяется заново, а не висит
    }
}
