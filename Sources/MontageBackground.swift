// MontageBackground.swift — долгие дела «Монтажа», которые идут в фоне и не закрывают окно (например, маска по человеку и предмету).
// Ход виден слева внизу, где раньше была сборка просмотра; у каждого дела — кнопка отмены.
import Foundation
import SwiftUI

final class MBgTask: ObservableObject, Identifiable, @unchecked Sendable {
    let id = UUID()
    let title: String
    let clip: UUID?
    @Published var progress: Double?
    @Published var detail: String?          // вторая строка: «файл 3 из 10 · осталось ~2 мин»
    private let lock = NSLock()
    private var _cancelled = false
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    var onCancel: (() -> Void)?             // что сделать при отмене (например, остановить ffmpeg)
    func cancel() { lock.lock(); _cancelled = true; lock.unlock(); onCancel?() }
    init(title: String, clip: UUID?) { self.title = title; self.clip = clip }
}

extension MontageModel {
    func startBg(_ title: String, clip: UUID? = nil) -> MBgTask {
        let t = MBgTask(title: title, clip: clip)
        bgTasks.append(t)
        return t
    }
    func finishBg(_ t: MBgTask) { bgTasks.removeAll { $0.id == t.id } }
    func bgBusy(clip: UUID) -> Bool { bgTasks.contains { $0.clip == clip } }
    func bgBusy(title: String) -> Bool { bgTasks.contains { $0.title == title } }

    /// «Осталось ~…» по уже сделанной доле работы
    static func eta(since t0: Date, done: Double) -> String {
        guard done > 0.02 else { return "" }
        let left = Date().timeIntervalSince(t0) / done * (1 - done)
        return left >= 90 ? String(format: T("осталось ~%d мин"), Int((left / 60).rounded())) : String(format: T("осталось ~%d с"), Int(left.rounded()))
    }
}

struct MBgTaskRow: View {
    @ObservedObject var t: MBgTask
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(t.title).font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let p = t.progress { Text("\(Int(p * 100))%").font(.caption).monospacedDigit().foregroundColor(.secondary) }
                Button { t.cancel() } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                    .buttonStyle(.plain).help(T("Отменить"))
            }
            if let d = t.detail { Text(d).font(.caption2).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle) }
            if let p = t.progress { ProgressView(value: p).progressViewStyle(.linear) }
            else { ProgressView().progressViewStyle(.linear) }
        }
    }
}
