// «Передохни»: Pacman — классический Пакман, перенесённый с Qt/C++ («SnakeLive/Pacman») на Swift.
// Десять лабиринтов (выбираются случайно), пять привидений, таблетки-«пилюли» делают привидений съедобными,
// порталы по краям. Пакман и привидения двигаются плавно (непрерывно между клетками, без прыжков).
// Бонусы: предмет уровня под домиком и случайные бонусы (PacBonus), жизнь за 10 000 очков и за десять монет.
// Три жизни, уровни, рекорды. Картинки и звуки — в папке PacmanRes внутри приложения.
import AppKit

// MARK: - Ресурсы и звуки

private enum PacmanRes {
    private static let dir: URL? = Bundle.main.resourceURL?.appendingPathComponent("PacmanRes")
    private static var images: [String: NSImage] = [:]

    static func image(_ name: String) -> NSImage? {
        if let i = images[name] { return i }
        guard let u = dir?.appendingPathComponent(name), let i = NSImage(contentsOf: u) else { return nil }
        images[name] = i
        return i
    }

    static func url(_ name: String) -> URL? { return dir?.appendingPathComponent(name) }
}

private enum PacmanSound: String, CaseIterable {
    case pill = "pill.wav", ghost = "ghost.wav", over = "over.wav"
    private static var cache: [String: NSSound] = [:]

    private func sound() -> NSSound? {
        if let s = PacmanSound.cache[rawValue] { return s }
        guard let u = PacmanRes.url(rawValue), let s = NSSound(contentsOf: u, byReference: false) else { return nil }
        PacmanSound.cache[rawValue] = s
        return s
    }

    func play() {
        guard let s = sound() else { return }
        s.stop()
        s.volume = 1
        s.play()
    }

    /// Собирает звуки заранее и беззвучно запускает — первый настоящий звук не подвешивает игру
    static func warmUp() {
        for k in PacmanSound.allCases {
            guard let s = k.sound() else { continue }
            s.volume = 0
            s.play()
            s.stop()
        }
    }
}

// MARK: - Лабиринты по мотивам оригинала (1 — стена, 2 — точка, 3 — таблетка, 0 — пусто)
// Коридоры везде шириной в одну клетку: двух дорожек точек рядом быть не должно. Лабиринты симметричны, тупиков нет.

private let pacMazes: [[[Int]]] = [
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,2,2,2,2,2,2,1,2,2,2,2,2,2,2,2,3,1],
        [1,2,1,1,2,1,1,1,1,2,1,2,1,1,1,1,2,1,1,2,1],
        [1,2,1,1,2,1,1,1,1,2,1,2,1,1,1,1,2,1,1,2,1],
        [1,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,1],
        [1,2,1,1,2,1,2,1,1,1,1,1,1,1,2,1,2,1,1,2,1],
        [1,2,2,2,2,1,2,2,2,2,1,2,2,2,2,1,2,2,2,2,1],
        [1,1,1,1,2,1,1,1,1,2,1,2,1,1,1,1,2,1,1,1,1],
        [1,0,0,1,2,1,0,0,0,0,0,0,0,0,0,1,2,1,0,0,1],
        [1,1,1,1,2,1,0,1,1,1,0,1,1,1,0,1,2,1,1,1,1],
        [2,2,2,2,2,0,0,1,0,0,0,0,0,1,0,0,2,2,2,2,2],
        [1,1,1,1,2,1,0,1,1,1,0,1,1,1,0,1,2,1,1,1,1],
        [1,0,0,1,2,1,0,0,0,0,0,0,0,0,0,1,2,1,0,0,1],
        [1,1,1,1,2,1,2,1,1,1,1,1,1,1,2,1,2,1,1,1,1],
        [1,2,2,2,2,2,2,2,2,2,1,2,2,2,2,2,2,2,2,2,1],
        [1,2,1,1,2,1,1,1,1,3,1,3,1,1,1,1,2,1,1,2,1],
        [1,2,2,1,2,2,2,2,2,2,0,2,2,2,2,2,2,1,2,2,1],
        [1,1,2,1,2,1,2,1,1,1,1,1,1,1,2,1,2,1,2,1,1],
        [1,2,2,2,2,1,2,2,2,2,1,2,2,2,2,1,2,2,2,2,1],
        [1,2,1,1,1,1,1,1,1,2,1,2,1,1,1,1,1,1,1,2,1],
        [1,3,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,3,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,2,2,2,1,0,0,0,0,0,1,2,2,2,2,2,3,1],
        [1,2,1,2,1,1,2,1,1,0,0,0,1,1,2,1,1,2,1,2,1],
        [1,2,1,2,2,2,2,2,2,1,0,1,2,2,2,2,2,2,1,2,1],
        [1,2,1,2,1,1,1,1,2,1,1,1,2,1,1,1,1,2,1,2,1],
        [1,2,1,2,1,1,1,2,2,2,2,2,2,2,1,1,1,2,1,2,1],
        [1,2,1,2,3,2,1,2,1,2,1,2,1,2,1,2,3,2,1,2,1],
        [1,2,1,1,1,2,1,2,1,2,1,2,1,2,1,2,1,1,1,2,1],
        [1,2,2,2,2,2,0,0,0,0,0,0,0,0,0,2,2,2,2,2,1],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [2,2,2,2,2,2,0,1,0,0,0,0,0,1,0,2,2,2,2,2,2],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [1,0,0,0,1,2,0,0,0,0,0,0,0,0,0,2,1,0,0,0,1],
        [1,0,0,0,1,2,1,1,1,2,1,2,1,1,1,2,1,0,0,0,1],
        [1,1,1,1,1,2,1,1,1,2,1,2,1,1,1,2,1,1,1,1,1],
        [1,2,2,2,2,2,2,1,2,2,2,2,2,1,2,2,2,2,2,2,1],
        [1,2,1,1,2,1,2,2,2,1,0,1,2,2,2,1,2,1,1,2,1],
        [1,2,1,1,2,1,2,1,2,2,2,2,2,1,2,1,2,1,1,2,1],
        [1,2,1,1,2,2,2,1,1,2,1,2,1,1,2,2,2,1,1,2,1],
        [1,2,1,1,2,1,2,2,2,2,2,2,2,2,2,1,2,1,1,2,1],
        [1,3,2,2,2,2,2,1,1,1,1,1,1,1,2,2,2,2,2,3,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,3,1],
        [1,2,1,1,2,1,2,1,2,1,1,1,2,1,2,1,2,1,1,2,1],
        [1,2,1,1,2,2,2,2,2,1,1,1,2,2,2,2,2,1,1,2,1],
        [1,2,2,2,2,1,1,1,2,2,2,2,2,1,1,1,2,2,2,2,1],
        [1,2,1,1,2,1,2,2,2,1,1,1,2,2,2,1,2,1,1,2,1],
        [1,2,1,1,2,1,2,1,2,1,1,1,2,1,2,1,2,1,1,2,1],
        [1,2,1,1,2,1,2,1,2,1,1,1,2,1,2,1,2,1,1,2,1],
        [1,2,2,2,2,2,0,0,0,0,0,0,0,0,0,2,2,2,2,2,1],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [2,2,2,2,2,2,0,1,0,0,0,0,0,1,0,2,2,2,2,2,2],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [1,2,2,2,2,2,0,0,0,0,0,0,0,0,0,2,2,2,2,2,1],
        [1,2,1,1,2,1,2,1,1,1,2,1,1,1,2,1,2,1,1,2,1],
        [1,2,1,1,2,2,2,2,1,1,2,1,1,2,2,2,2,1,1,2,1],
        [1,2,2,2,2,1,1,2,2,2,2,2,2,2,1,1,2,2,2,2,1],
        [1,2,1,1,2,2,2,1,1,1,0,1,1,1,2,2,2,1,1,2,1],
        [1,2,2,2,2,1,2,2,2,2,2,2,2,2,2,1,2,2,2,2,1],
        [1,2,1,1,2,1,2,1,2,1,1,1,2,1,2,1,2,1,1,2,1],
        [1,3,1,1,2,2,2,1,2,1,1,1,2,1,2,2,2,1,1,3,1],
        [1,2,2,2,2,1,2,2,2,2,2,2,2,2,2,1,2,2,2,2,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,3,1],
        [1,2,1,1,2,1,1,1,1,2,1,2,1,1,1,1,2,1,1,2,1],
        [1,2,1,1,2,2,2,2,2,2,1,2,2,2,2,2,2,1,1,2,1],
        [1,2,2,2,2,1,1,2,1,2,1,2,1,2,1,1,2,2,2,2,1],
        [1,1,2,1,2,1,2,2,1,2,2,2,1,2,2,1,2,1,2,1,1],
        [1,2,2,1,2,1,2,1,1,2,1,2,1,1,2,1,2,1,2,2,1],
        [1,2,1,1,2,1,2,1,1,2,1,2,1,1,2,1,2,1,1,2,1],
        [1,2,2,2,2,2,0,0,0,0,0,0,0,0,0,2,2,2,2,2,1],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [2,2,2,2,2,2,0,1,0,0,0,0,0,1,0,2,2,2,2,2,2],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [1,2,2,2,1,2,0,0,0,0,0,0,0,0,0,2,1,2,2,2,1],
        [1,2,1,2,1,2,1,1,2,1,1,1,2,1,1,2,1,2,1,2,1],
        [1,2,1,2,2,2,1,2,2,2,2,2,2,2,1,2,2,2,1,2,1],
        [1,2,1,2,1,2,1,2,1,1,2,1,1,2,1,2,1,2,1,2,1],
        [1,2,2,2,1,2,2,2,1,2,0,2,1,2,2,2,1,2,2,2,1],
        [1,1,1,2,1,2,1,2,1,2,1,2,1,2,1,2,1,2,1,1,1],
        [1,3,2,2,1,2,2,2,1,2,2,2,1,2,2,2,1,2,2,3,1],
        [1,2,1,1,1,1,1,2,1,1,2,1,1,2,1,1,1,1,1,2,1],
        [1,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,1,2,2,2,2,2,1,2,2,2,2,2,1,2,2,3,1],
        [1,2,1,2,1,2,1,1,1,2,1,2,1,1,1,2,1,2,1,2,1],
        [1,2,1,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,1,2,1],
        [1,2,1,1,1,1,2,1,1,2,1,2,1,1,2,1,1,1,1,2,1],
        [1,2,2,2,2,2,2,1,2,2,2,2,2,1,2,2,2,2,2,2,1],
        [1,2,1,1,1,1,2,1,2,1,2,1,2,1,2,1,1,1,1,2,1],
        [1,2,1,1,2,2,2,1,2,1,2,1,2,1,2,2,2,1,1,2,1],
        [1,2,2,2,2,1,0,0,0,0,0,0,0,0,0,1,2,2,2,2,1],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [2,2,2,2,2,2,0,1,0,0,0,0,0,1,0,2,2,2,2,2,2],
        [1,1,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,1,1],
        [1,2,2,2,2,2,0,0,0,0,0,0,0,0,0,2,2,2,2,2,1],
        [1,2,1,1,2,1,2,1,1,1,1,1,1,1,2,1,2,1,1,2,1],
        [1,2,2,2,2,1,2,2,2,2,2,2,2,2,2,1,2,2,2,2,1],
        [1,2,1,1,2,1,2,1,1,1,2,1,1,1,2,1,2,1,1,2,1],
        [1,2,1,1,2,2,2,2,2,2,0,2,2,2,2,2,2,1,1,2,1],
        [1,3,1,1,2,1,1,2,1,2,1,2,1,2,1,1,2,1,1,3,1],
        [1,2,1,1,2,1,1,2,1,2,1,2,1,2,1,1,2,1,1,2,1],
        [1,2,1,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,1,2,1],
        [1,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,2,2,2,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    // новые; боковых проходов может быть два, и не только напротив домика
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,2,1,1,2,2,2,2,2,2,2,1,1,2,2,2,3,1],
        [1,2,1,1,2,1,1,2,1,1,2,1,1,2,1,1,2,1,1,2,1],
        [1,2,2,1,2,2,2,2,2,2,2,2,2,2,2,2,2,1,2,2,1],
        [1,1,2,2,2,1,1,2,1,1,2,1,1,2,1,1,2,2,2,1,1],
        [1,1,1,1,2,2,1,2,1,1,2,1,1,2,1,2,2,1,1,1,1],
        [1,1,1,1,1,2,1,2,2,2,2,2,2,2,1,2,1,1,1,1,1],
        [2,2,2,2,2,2,1,2,1,1,1,1,1,2,1,2,2,2,2,2,2],
        [1,1,2,1,1,2,0,0,0,0,0,0,0,0,0,2,1,1,2,1,1],
        [1,1,2,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,2,1,1],
        [1,1,2,2,2,2,0,1,0,0,0,0,0,1,0,2,2,2,2,1,1],
        [1,1,2,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,2,1,1],
        [1,2,2,1,1,2,0,0,0,0,0,0,0,0,0,2,1,1,2,2,1],
        [2,2,1,1,1,2,1,2,1,1,2,1,1,2,1,2,1,1,1,2,2],
        [1,2,1,1,1,2,1,2,2,2,2,2,2,2,1,2,1,1,1,2,1],
        [1,2,1,1,2,2,1,2,1,1,2,1,1,2,1,2,2,1,1,2,1],
        [1,2,2,1,2,1,2,2,2,2,0,2,2,2,2,1,2,1,2,2,1],
        [1,1,2,2,2,1,2,1,1,2,1,2,1,1,2,1,2,2,2,1,1],
        [1,2,2,1,2,1,2,1,1,2,1,2,1,1,2,1,2,1,2,2,1],
        [1,2,1,1,2,1,2,1,1,2,2,2,1,1,2,1,2,1,1,2,1],
        [1,3,2,2,2,2,2,1,1,1,1,1,1,1,2,2,2,2,2,3,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,2,2,2,2,2,2,1,2,2,2,2,2,2,2,2,3,1],
        [1,2,1,1,1,1,1,2,1,2,2,2,1,2,1,1,1,1,1,2,1],
        [2,2,1,1,1,1,2,2,1,2,1,2,1,2,2,1,1,1,1,2,2],
        [1,2,2,2,2,2,2,1,1,2,1,2,1,1,2,2,2,2,2,2,1],
        [1,1,1,2,1,2,1,1,2,2,2,2,2,1,1,2,1,2,1,1,1],
        [1,1,2,2,1,2,2,2,2,1,2,1,2,2,2,2,1,2,2,1,1],
        [1,1,2,1,1,1,2,1,1,1,2,1,1,1,2,1,1,1,2,1,1],
        [1,1,2,2,2,1,0,0,0,0,0,0,0,0,0,1,2,2,2,1,1],
        [1,1,1,1,2,2,0,1,1,1,0,1,1,1,0,2,2,1,1,1,1],
        [2,2,2,2,2,1,0,1,0,0,0,0,0,1,0,1,2,2,2,2,2],
        [1,1,2,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,2,1,1],
        [1,1,2,2,2,1,0,0,0,0,0,0,0,0,0,1,2,2,2,1,1],
        [1,1,2,1,2,1,1,2,1,1,1,1,1,2,1,1,2,1,2,1,1],
        [1,1,2,1,2,2,1,2,1,1,1,1,1,2,1,2,2,1,2,1,1],
        [1,2,2,1,1,2,2,2,2,2,2,2,2,2,2,2,1,1,2,2,1],
        [1,2,1,1,1,1,1,2,1,1,0,1,1,2,1,1,1,1,1,2,1],
        [1,2,1,1,1,1,1,2,2,2,2,2,2,2,1,1,1,1,1,2,1],
        [1,3,1,1,2,2,2,2,1,2,1,2,1,2,2,2,2,1,1,3,1],
        [1,2,1,1,2,1,1,1,1,2,1,2,1,1,1,1,2,1,1,2,1],
        [1,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,2,2,2,2,1,2,2,2,2,1,2,2,2,2,1,2,2,2,2,1],
        [1,2,1,1,2,2,2,1,1,2,1,2,1,1,2,2,2,1,1,2,1],
        [1,3,2,2,2,1,1,1,1,2,2,2,1,1,1,1,2,2,2,3,1],
        [1,1,2,1,2,2,1,1,1,2,1,2,1,1,1,2,2,1,2,1,1],
        [2,2,2,1,1,2,1,2,2,2,1,2,2,2,1,2,1,1,2,2,2],
        [1,2,1,1,1,2,2,2,1,2,2,2,1,2,2,2,1,1,1,2,1],
        [1,2,2,1,2,2,1,1,1,1,1,1,1,1,1,2,2,1,2,2,1],
        [1,1,2,2,2,1,0,0,0,0,0,0,0,0,0,1,2,2,2,1,1],
        [1,2,2,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,2,2,1],
        [1,2,1,1,2,2,0,1,0,0,0,0,0,1,0,2,2,1,1,2,1],
        [1,2,1,2,2,1,0,1,1,1,0,1,1,1,0,1,2,2,1,2,1],
        [1,2,2,2,1,1,0,0,0,0,0,0,0,0,0,1,1,2,2,2,1],
        [1,2,1,1,1,2,2,1,1,1,2,1,1,1,2,2,1,1,1,2,1],
        [1,2,1,1,1,2,1,1,2,2,2,2,2,1,1,2,1,1,1,2,1],
        [1,2,2,1,1,2,1,1,2,1,1,1,2,1,1,2,1,1,2,2,1],
        [1,1,2,1,1,2,2,2,2,2,0,2,2,2,2,2,1,1,2,1,1],
        [1,2,2,2,1,2,1,1,1,1,1,1,1,1,1,2,1,2,2,2,1],
        [1,2,1,2,2,2,1,1,1,2,2,2,1,1,1,2,2,2,1,2,1],
        [1,3,1,2,1,2,2,1,2,2,1,2,2,1,2,2,1,2,1,3,1],
        [1,2,2,2,1,1,2,2,2,1,1,1,2,2,2,1,1,2,2,2,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,2,2,2,2,2,2,2,1,1,1,1,1,2,2,2,2,2,2,2,1],
        [1,3,1,2,1,2,1,2,2,2,2,2,2,2,1,2,1,2,1,3,1],
        [1,2,1,2,1,2,1,2,1,1,1,1,1,2,1,2,1,2,1,2,1],
        [1,2,2,2,2,2,1,2,2,2,2,2,2,2,1,2,2,2,2,2,1],
        [1,1,1,2,1,1,1,2,1,1,1,1,1,2,1,1,1,2,1,1,1],
        [1,1,1,2,1,1,1,2,2,2,2,2,2,2,1,1,1,2,1,1,1],
        [1,1,2,2,2,2,1,1,2,1,1,1,2,1,1,2,2,2,2,1,1],
        [1,1,2,1,1,2,0,0,0,0,0,0,0,0,0,2,1,1,2,1,1],
        [1,1,2,2,1,1,0,1,1,1,0,1,1,1,0,1,1,2,2,1,1],
        [2,2,1,2,2,2,0,1,0,0,0,0,0,1,0,2,2,2,1,2,2],
        [1,2,1,1,1,1,0,1,1,1,0,1,1,1,0,1,1,1,1,2,1],
        [1,2,2,1,1,1,0,0,0,0,0,0,0,0,0,1,1,1,2,2,1],
        [1,1,2,1,1,2,2,1,1,1,1,1,1,1,2,2,1,1,2,1,1],
        [1,2,2,1,1,2,1,1,1,1,1,1,1,1,1,2,1,1,2,2,1],
        [1,2,1,1,2,2,2,1,2,2,2,2,2,1,2,2,2,1,1,2,1],
        [1,2,1,1,2,1,2,2,2,1,0,1,2,2,2,1,2,1,1,2,1],
        [1,2,1,1,2,1,1,1,1,1,2,1,1,1,1,1,2,1,1,2,1],
        [1,3,1,2,2,1,1,1,2,2,2,2,2,1,1,1,2,2,1,3,1],
        [1,2,1,2,1,1,2,2,2,1,1,1,2,2,2,1,1,2,1,2,1],
        [1,2,2,2,2,2,2,1,2,2,2,2,2,1,2,2,2,2,2,2,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ],
    [
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        [1,3,2,2,1,2,2,2,1,1,1,1,1,2,2,2,1,2,2,3,1],
        [1,2,1,2,1,2,1,2,2,2,2,2,2,2,1,2,1,2,1,2,1],
        [1,2,1,2,2,2,1,1,1,1,1,1,1,1,1,2,2,2,1,2,1],
        [2,2,2,1,2,1,1,1,2,2,2,2,2,1,1,1,2,1,2,2,2],
        [1,1,2,1,2,1,2,2,2,1,1,1,2,2,2,1,2,1,2,1,1],
        [1,1,2,1,2,1,2,1,2,2,1,2,2,1,2,1,2,1,2,1,1],
        [1,1,2,2,2,1,2,1,1,2,1,2,1,1,2,1,2,2,2,1,1],
        [1,1,1,1,2,1,0,0,0,0,0,0,0,0,0,1,2,1,1,1,1],
        [1,1,1,2,2,2,0,1,1,1,0,1,1,1,0,2,2,2,1,1,1],
        [1,1,2,2,1,1,0,1,0,0,0,0,0,1,0,1,1,2,2,1,1],
        [1,1,2,1,2,2,0,1,1,1,0,1,1,1,0,2,2,1,2,1,1],
        [1,2,2,1,2,1,0,0,0,0,0,0,0,0,0,1,2,1,2,2,1],
        [1,2,1,2,2,1,1,2,1,1,1,1,1,2,1,1,2,2,1,2,1],
        [1,2,1,2,1,1,1,2,2,2,1,2,2,2,1,1,1,2,1,2,1],
        [1,2,2,2,2,2,2,1,1,2,1,2,1,1,2,2,2,2,2,2,1],
        [2,2,1,2,1,1,2,1,1,2,0,2,1,1,2,1,1,2,1,2,2],
        [1,2,1,2,2,1,2,1,1,1,1,1,1,1,2,1,2,2,1,2,1],
        [1,3,1,1,2,2,2,1,1,1,1,1,1,1,2,2,2,1,1,3,1],
        [1,2,1,2,2,1,2,1,1,2,2,2,1,1,2,1,2,2,1,2,1],
        [1,2,2,2,1,1,2,2,2,2,1,2,2,2,2,1,1,2,2,2,1],
        [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]
    ]
]

// MARK: - Бонусы

/// Бонусный предмет уровня: появляется под домиком после 70 точек и ещё раз ближе к концу
private struct PacItem {
    let icon: String, name: String, points: Int
    static func of(level: Int) -> PacItem {
        switch level {
        case 1: return PacItem(icon: "🍒", name: "Вишня", points: 100)
        case 2: return PacItem(icon: "🍓", name: "Клубника", points: 300)
        case 3, 4: return PacItem(icon: "🍊", name: "Апельсин", points: 500)
        case 5, 6: return PacItem(icon: "🍎", name: "Яблоко", points: 700)
        case 7, 8: return PacItem(icon: "🍈", name: "Дыня", points: 1000)
        case 9, 10: return PacItem(icon: "👾", name: "Космический корабль", points: 2000)
        case 11, 12: return PacItem(icon: "🔔", name: "Колокольчик", points: 3000)
        default: return PacItem(icon: "🔑", name: "Ключ", points: 5000)
        }
    }
}

private enum PacRarity: CaseIterable {
    case common, uncommon, rare, epic, legendary
    /// Доля в процентах
    var share: Int { switch self { case .common: return 50; case .uncommon: return 25; case .rare: return 15; case .epic: return 8; case .legendary: return 2 } }
    var color: NSColor {
        switch self {
        case .common: return NSColor(calibratedWhite: 0.85, alpha: 1)
        case .uncommon: return NSColor(calibratedRed: 0.35, green: 0.9, blue: 0.45, alpha: 1)
        case .rare: return NSColor(calibratedRed: 0.35, green: 0.65, blue: 1, alpha: 1)
        case .epic: return NSColor(calibratedRed: 0.8, green: 0.45, blue: 1, alpha: 1)
        case .legendary: return NSColor(calibratedRed: 1, green: 0.8, blue: 0.2, alpha: 1)
        }
    }
}

/// Случайные бонусы. На поле одновременно бывает только один
private enum PacBonus: CaseIterable {
    case fruit, coin, broom
    case bolt, magnet, slow, radar, trail, surprise
    case shield, freeze, hide, double, fire
    case bomb, back, teleport, walls, diamond
    case heart, star

    var rarity: PacRarity {
        switch self {
        case .fruit, .coin, .broom: return .common
        case .bolt, .magnet, .slow, .radar, .trail, .surprise: return .uncommon
        case .shield, .freeze, .hide, .double, .fire: return .rare
        case .bomb, .back, .teleport, .walls, .diamond: return .epic
        case .heart, .star: return .legendary
        }
    }
    /// Сколько действует, секунды; 0 — срабатывает сразу
    var time: Double {
        switch self {
        case .bolt, .magnet: return 8
        case .slow, .trail: return 10
        case .radar, .double: return 15
        case .freeze, .fire, .walls: return 5
        case .hide: return 7
        case .star: return 6
        case .shield: return .infinity          // до первого столкновения
        default: return 0
        }
    }
    var icon: String {
        switch self {
        case .fruit: return "🍒"                // рисуется предмет текущего уровня
        case .coin: return "🪙"
        case .broom: return "🧹"
        case .bolt: return "⚡️"
        case .magnet: return "🧲"
        case .slow: return "⏳"
        case .radar: return "🎯"
        case .trail: return "🧊"
        case .surprise: return "🎁"
        case .shield: return "🛡️"
        case .freeze: return "❄️"
        case .hide: return "👻"
        case .double: return "✖️"
        case .fire: return "🔥"
        case .bomb: return "💣"
        case .back: return "🔄"
        case .teleport: return "🌀"
        case .walls: return "🚪"
        case .diamond: return "💎"
        case .heart: return "❤️"
        case .star: return "🌟"
        }
    }
    /// Что делает — показывается под полем при подборе
    var text: String {
        switch self {
        case .fruit: return "Фрукт: дополнительные очки"
        case .coin: return "Монета: десять монет — дополнительная жизнь"
        case .broom: return "Очистка: все точки рядом собраны"
        case .bolt: return "Молния: Пакман быстрее на 40 %"
        case .magnet: return "Магнит: точки рядом летят к Пакману"
        case .slow: return "Песочные часы: привидения вдвое медленнее"
        case .radar: return "Радар: видно, куда пойдут привидения"
        case .trail: return "Ледяной след: привидения вязнут в следе Пакмана"
        case .surprise: return "Сюрприз"
        case .shield: return "Щит: спасёт от одного столкновения"
        case .freeze: return "Снежинка: привидения замерли и не опасны"
        case .hide: return "Невидимость: привидения потеряли Пакмана"
        case .double: return "Множитель: все очки удваиваются"
        case .fire: return "Огонь: ловите привидений"
        case .bomb: return "Бомба: все привидения в домике"
        case .back: return "Возврат: привидения начинают сначала"
        case .teleport: return "Телепорт: Пакман в безопасном месте"
        case .walls: return "Проход сквозь стены"
        case .diamond: return "Алмаз: 5000 очков"
        case .heart: return "Сердце: дополнительная жизнь"
        case .star: return "Суперзвезда: неуязвимость и скорость"
        }
    }

    /// Сначала редкость, потом любой бонус этой редкости
    static func random(surprise: Bool = true) -> PacBonus {
        var n = Int.random(in: 0..<100), rarity = PacRarity.common
        for x in PacRarity.allCases { rarity = x; if n < x.share { break }; n -= x.share }
        return allCases.filter { $0.rarity == rarity && (surprise || $0 != .surprise) }.randomElement() ?? .coin
    }
}

/// Предмет, лежащий на поле
private struct PacDrop {
    let x: Int, y: Int
    let bonus: PacBonus?        // nil — предмет уровня под домиком
    var life: Double
    /// Последние три секунды мигает
    var visible: Bool { return life > 3 || Int(life * 6) % 2 == 0 }
}

/// Точка, летящая к Пакману (очки за неё уже начислены)
private struct PacFly {
    let x: Double, y: Double
    var t = 0.0
}

private struct PacCell: Hashable { let x: Int, y: Int }

// MARK: - Движущиеся фигуры

/// Фигура, непрерывно идущая по клеткам: (x, y) — клетка, из которой идёт, (dx, dy) — направление, t — доля пути 0…1
private struct PacMover {
    var x: Int, y: Int
    var dx = 0, dy = 0
    var t = 0.0
    var moving: Bool { return dx != 0 || dy != 0 }
    /// Точная позиция для рисования (в клетках, может выйти за край поля при переходе через портал)
    var px: Double { return Double(x) + Double(dx) * t }
    var py: Double { return Double(y) + Double(dy) * t }
}

private struct PacGhost {
    var m: PacMover
    var tip: Int            // 0…4: красный, оранжевый, «F», «S», «T»
    var scared = false
    var wait: Double        // пауза в «домике» перед выходом, секунды
    var faceRight = true
}

private struct PacFloat {
    var text: String
    var p: CGPoint          // в клетках
    var life: Double
}

final class PacmanView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private enum State { case ready, playing, paused, dying, levelDone, over }

    private let Xs = 21, Ys = 22
    private let cs: CGFloat = 28
    private let origin = CGPoint(x: 20, y: 56)
    private var W: CGFloat { return CGFloat(Xs) * cs }
    private var H: CGFloat { return CGFloat(Ys) * cs }
    private let home = (x: 10, y: 10)
    private let start = (x: 10, y: 16)
    private let ghostNames = ["r", "o", "f", "s", "t"]
    private let chaseProb = [0.9, 0.55, 0.75, 0.65, 0.8]

    private var maze: [[Int]] = pacMazes[0]
    private var dotsLeft = 0
    private var pac = PacMover(x: 10, y: 16)
    private var want = (dx: 0, dy: 0)
    private var face = "r"
    private var ghosts: [PacGhost] = []
    private var floats: [PacFloat] = []
    private var level = 1, score = 0, lives = 3
    private var state: State = .ready
    private var autoPaused = false
    private var frightT = 0.0
    private var chain = 0                             // сколько привидений поймано подряд: 200, 400, 800, 1600
    private var lifeGiven = false                     // жизнь за 10 000 очков даётся один раз за игру
    private var coins = 0
    private var reachable: Set<PacCell> = []          // клетки, куда можно дойти
    private var dotsTotal = 0, itemsShown = 0
    private var item: PacDrop?                        // предмет уровня
    private var drop: PacDrop?                        // случайный бонус
    private var dropWait = 12.0                       // до появления следующего
    private var effects: [PacBonus: Double] = [:]     // что действует и сколько осталось
    private var grace = 0.0                           // неуязвимость сразу после сработавшего щита
    private var ice: [PacCell: Double] = [:]          // ледяной след
    private var flies: [PacFly] = []
    private var magnetWait = 0.0
    private var taken: [String] = []                  // собранные предметы, последние — в конце
    private var hint = "", hintT = 0.0                // что сделал подобранный бонус
    private var deathT = 0.0
    private var anim = 0.0
    private var chomp = 0.0      // фаза жевания: один полный «рот открыт-закрыт» на ~1,1 клетки пути

    private var timer: Timer?
    private var lastT: CFTimeInterval = 0

    private var recs: GameRecordsPanel?
    private let recsRect = NSRect(x: 638, y: 56, width: 190, height: 480)
    private let newBtn = NSRect(x: 150, y: 12, width: 120, height: 30)
    private let pauseBtn = NSRect(x: 280, y: 12, width: 110, height: 30)

    /// Сложность (скорость): 0 — лёгкая, 1 — обычная, 2 — трудная; хранится в настройках
    private var difficulty: Int = {
        let d = UserDefaults.standard.object(forKey: "pacman.difficulty") as? Int ?? 1
        return max(0, min(2, d))
    }()
    private let diffMul = [0.7, 1.0, 1.3]
    private let diffNames = ["Легко", "Нормально", "Трудно"]
    /// Привидений четыре, на первых трёх уровнях — три; сложность меняет только скорость
    private var ghostCount: Int { return level <= 3 ? 3 : 4 }
    private let diffBtn = NSRect(x: 400, y: 12, width: 150, height: 30)

    private var speedMul: Double { return min(1.5, 1 + 0.05 * Double(level - 1)) * diffMul[difficulty] }
    private var pacSpeed: Double { return 3.6 * speedMul * (on(.bolt) || on(.star) ? 1.4 : 1) }
    private func on(_ b: PacBonus) -> Bool { return effects[b] != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        recs = GameRecordsPanel(key: "pacman.records", host: self)
        recs?.onFinish = { [weak self] in self?.newGame() }
        newGame()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { timer?.invalidate() }

    // MARK: Уровни

    private func newGame() {
        recs?.cancel()
        level = 1; score = 0; lives = 3
        coins = 0; lifeGiven = false; taken = []
        setupLevel()
    }

    private var mazeIndex = -1

    private func setupLevel() {
        // лабиринт каждый раз другой, не тот же самый подряд
        var idx = Int.random(in: 0..<pacMazes.count)
        if idx == mazeIndex { idx = (idx + 1 + Int.random(in: 0..<(pacMazes.count - 1))) % pacMazes.count }
        mazeIndex = idx
        maze = pacMazes[idx]
        dotsLeft = maze.reduce(0) { $0 + $1.filter { $0 == 2 || $0 == 3 }.count }
        resetActors()
        dotsTotal = dotsLeft; itemsShown = 0
        item = nil; drop = nil
        dropWait = Double.random(in: 10...16)
        findReachable()
        hint = ""; hintT = 0
        floats = []
        frightT = 0
        autoPaused = false
        state = .ready
        stopTimer()
        needsDisplay = true
    }

    private func resetActors() {
        pac = PacMover(x: start.x, y: start.y)
        if maze[start.y][start.x] != 1 {
            if maze[start.y][start.x] != 0 { dotsLeft -= 1 }
            maze[start.y][start.x] = 0
        }
        want = (0, 0)
        face = "r"
        ghosts = (0..<ghostCount).map { i in
            PacGhost(m: PacMover(x: home.x, y: home.y), tip: i, scared: false, wait: 1.2 + Double(i) * 1.8)
        }
        frightT = 0
        // временные эффекты теряются вместе с жизнью
        chain = 0; grace = 0; effects = [:]; ice = [:]; flies = []
    }

    // MARK: Бонусы

    private func isHouse(_ x: Int, _ y: Int) -> Bool { return (y == home.y && x >= 8 && x <= 12) || (x == home.x && (y == home.y - 1 || y == home.y + 1)) }

    private func findReachable() {
        var seen: Set<PacCell> = [PacCell(x: start.x, y: start.y)], queue = [PacCell(x: start.x, y: start.y)]
        while let c = queue.popLast() {
            for d in [(1, 0), (-1, 0), (0, 1), (0, -1)] where canGo(c.x, c.y, d.0, d.1) {
                let n = PacCell(x: wrapX(c.x + d.0), y: c.y + d.1)
                if seen.insert(n).inserted { queue.append(n) }
            }
        }
        reachable = seen.filter { !isHouse($0.x, $0.y) }
    }

    /// Все очки идут через множитель; первые 10 000 дают жизнь
    @discardableResult
    private func add(_ n: Int) -> Int {
        let v = on(.double) ? n * 2 : n
        score += v
        if !lifeGiven && score >= 10000 {
            lifeGiven = true
            lives += 1
            float("❤️ +1", pac.px, pac.py - 0.8)
        }
        return v
    }

    private func float(_ text: String, _ x: Double, _ y: Double) {
        floats.append(PacFloat(text: text, p: CGPoint(x: x + 0.5, y: y), life: 1.2))
    }

    /// Появление, исчезновение и подбор предметов, убывание эффектов
    private func updateBonuses(_ dt: Double) {
        for (b, t) in effects where t.isFinite {
            if t - dt > 0 { effects[b] = t - dt } else {
                effects[b] = nil
                if b == .walls { leaveWall() }
            }
        }
        grace = max(0, grace - dt)
        hintT = max(0, hintT - dt)
        for (c, t) in ice { ice[c] = t - dt > 0 ? t - dt : nil }
        if on(.trail) { ice[PacCell(x: pac.x, y: pac.y)] = 6 }
        flies = flies.compactMap { (f0: PacFly) -> PacFly? in
            var f = f0
            f.t += dt * 5
            return f.t < 1 ? f : nil
        }
        if on(.magnet) {
            magnetWait -= dt
            if magnetWait <= 0 { magnetWait = 0.1; pull(radius: 3.2, limit: 1) }
        }

        // Предмет уровня: после 70 точек и после 170. В наших лабиринтах точек меньше, чем в классическом, поэтому второй
        // раз предмет выходит не позже чем за 50 точек до конца, иначе его не успеть взять
        let eaten = dotsTotal - dotsLeft
        if (itemsShown == 0 && eaten >= 70) || (itemsShown == 1 && eaten >= min(170, dotsTotal - 50)) {
            itemsShown += 1
            item = PacDrop(x: home.x, y: home.y + 2, bonus: nil, life: 15)
        }
        if var i = item {
            i.life -= dt
            item = i.life > 0 ? i : nil
            if near(i) { item = nil; takeItem(i) }
        }
        if var d = drop {
            d.life -= dt
            drop = d.life > 0 ? d : nil
            if near(d), let b = d.bonus { drop = nil; take(b, d) }
            if drop == nil { dropWait = Double.random(in: 14...22) }
        } else {
            dropWait -= dt
            if dropWait <= 0 { spawnDrop() }
        }
    }

    private func near(_ d: PacDrop) -> Bool { return abs(pac.px - Double(d.x)) + abs(pac.py - Double(d.y)) < 0.6 }

    private func spawnDrop() {
        let free = reachable.filter { c in
            maze[c.y][c.x] != 3 && !(c.x == home.x && c.y == home.y + 2) && abs(c.x - pac.x) + abs(c.y - pac.y) >= 5
        }
        guard let c = free.randomElement() else { return }
        drop = PacDrop(x: c.x, y: c.y, bonus: PacBonus.random(), life: 12)
    }

    private func takeItem(_ d: PacDrop) {
        let i = PacItem.of(level: level)
        PacmanSound.pill.play()
        float("+\(add(i.points))", Double(d.x), Double(d.y))
        taken.append(i.icon)
        hint = T(i.name); hintT = 3
    }

    private func take(_ b0: PacBonus, _ d: PacDrop) {
        var b = b0
        let gift = b == .surprise
        if gift { b = PacBonus.random(surprise: false) }
        PacmanSound.pill.play()
        hint = (gift ? "🎁 " : "") + T(b.text); hintT = 4
        let x = Double(d.x), y = Double(d.y)
        if b.time > 0 {
            // повторный подбор обновляет время, сила та же
            effects[b] = b.time
            float(b.icon, x, y)
            if b == .fire && frightT <= 0 { chain = 0 }
            return
        }
        switch b {
        case .fruit: takeItem(d)
        case .coin:
            coins += 1
            if coins % 10 == 0 { lives += 1; float("❤️ +1", x, y) } else { float("🪙 +1", x, y) }
        case .broom:
            float(b.icon, x, y)
            pull(radius: 4.2, limit: 100)
        case .bomb:
            float(b.icon, x, y)
            for i in ghosts.indices { ghosts[i] = PacGhost(m: PacMover(x: home.x, y: home.y), tip: ghosts[i].tip, scared: false, wait: 5) }
        case .back:
            float(b.icon, x, y)
            for i in ghosts.indices { ghosts[i] = PacGhost(m: PacMover(x: home.x, y: home.y), tip: ghosts[i].tip, scared: false, wait: 1.2 + Double(i) * 1.8) }
        case .teleport: teleport()
        case .diamond: float("+\(add(5000))", x, y)
        case .heart: lives += 1; float("❤️ +1", x, y)
        default: break
        }
    }

    /// Собирает ближайшие точки (таблетки не трогает: их съедают вовремя)
    private func pull(radius: Double, limit: Int) {
        var list: [(d: Double, x: Int, y: Int)] = []
        for y in 0..<Ys { for x in 0..<Xs where maze[y][x] == 2 {
            let d = hypot(Double(x) - pac.px, Double(y) - pac.py)
            if d <= radius { list.append((d: d, x: x, y: y)) }
        } }
        list.sort { $0.d < $1.d }
        for q in list.prefix(limit) {
            eat(q.x, q.y)
            flies.append(PacFly(x: Double(q.x), y: Double(q.y)))
        }
    }

    /// Туда, где до ближайшего привидения дальше всего
    private func teleport() {
        let danger = ghosts.filter { $0.wait <= 0 }
        let list = reachable.map { (c: PacCell) -> (c: PacCell, d: Double) in
            (c: c, d: danger.map { hypot(Double(c.x) - $0.m.px, Double(c.y) - $0.m.py) }.min() ?? Double.random(in: 0...1))
        }.sorted { $0.d > $1.d }
        guard let to = list.prefix(8).randomElement()?.c else { return }
        place(to)
        float("🌀", Double(to.x), Double(to.y))
    }

    private func place(_ c: PacCell) {
        pac = PacMover(x: c.x, y: c.y)
        want = (0, 0)
        eat(c.x, c.y)
    }

    /// Проход сквозь стены кончился, а Пакман в стене или в замкнутой комнате: выходит в ближайший коридор
    private func leaveWall() {
        func fine(_ x: Int, _ y: Int) -> Bool { return reachable.contains(PacCell(x: wrapX(x), y: y)) || (y >= 0 && y < Ys && isHouse(x, y)) }
        if fine(pac.x, pac.y) && fine(pac.x + pac.dx, pac.y + pac.dy) { return }
        let keep = want
        guard let c = reachable.min(by: { hypot(Double($0.x) - pac.px, Double($0.y) - pac.py) < hypot(Double($1.x) - pac.px, Double($1.y) - pac.py) }) else { return }
        place(c)
        want = keep
    }

    /// Куда привидение пойдёт дальше, если будет гнаться напрямую (радар)
    private func predict(_ g0: PacGhost) -> [CGPoint] {
        var x = g0.m.x + g0.m.dx, y = g0.m.y + g0.m.dy, dx = g0.m.dx, dy = g0.m.dy
        var out = [CGPoint(x: g0.m.px, y: g0.m.py)]
        for _ in 0..<5 {
            guard x >= 0, x < Xs else { break }          // дальше боковой проход
            out.append(CGPoint(x: Double(x), y: Double(y)))
            var opts = [(1, 0), (-1, 0), (0, 1), (0, -1)].filter { canGo(x, y, $0.0, $0.1) }
            if opts.count > 1 { opts.removeAll { $0.0 == -dx && $0.1 == -dy } }
            func d2(_ o: (Int, Int)) -> Int { let a = x + o.0 - pac.x, b = y + o.1 - pac.y; return a * a + b * b }
            guard let o = g0.scared ? opts.max(by: { d2($0) < d2($1) }) : opts.min(by: { d2($0) < d2($1) }) else { break }
            dx = o.0; dy = o.1
            x += dx; y += dy
        }
        return out
    }

    // MARK: Таймер

    private func startTimer() {
        if timer != nil { return }
        lastT = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, now - lastT)
        lastT = now
        anim += dt
        floats = floats.compactMap { (f0: PacFloat) -> PacFloat? in
            var f = f0
            f.life -= dt
            f.p.y -= CGFloat(dt) * 0.9
            return f.life > 0 ? f : nil
        }

        if state == .dying {
            deathT -= dt
            if deathT <= 0 { finishDeath() }
            needsDisplay = true
            return
        }
        guard state == .playing else { return }

        if pac.moving { chomp += dt * pacSpeed * 0.9 }
        movePac(dt)
        updateBonuses(dt)
        if frightT > 0 {
            frightT -= dt
            if frightT <= 0 { for i in ghosts.indices { ghosts[i].scared = false } }
        }
        if !on(.freeze) { for i in ghosts.indices { moveGhost(i, dt) } }
        checkCollisions()
        if state == .playing && dotsLeft <= 0 {
            state = .levelDone
            stopTimer()
            add(100 * level)
        }
        needsDisplay = true
    }

    // MARK: Движение

    private func wrapX(_ x: Int) -> Int { return (x + Xs) % Xs }

    private func canGo(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> Bool {
        let ny = y + dy
        if ny < 0 || ny >= Ys { return false }
        let nx = x + dx
        if nx < 0 || nx >= Xs {
            return maze[ny][wrapX(nx)] != 1 && maze[ny][x] != 1
        }
        return maze[ny][nx] != 1
    }

    /// Пакман с «проходом сквозь стены» идёт и через них, кроме наружных
    private func pacCanGo(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> Bool {
        if canGo(x, y, dx, dy) { return true }
        return on(.walls) && x + dx >= 1 && x + dx <= Xs - 2 && y + dy >= 1 && y + dy <= Ys - 2
    }

    private func movePac(_ dt: Double) {
        var rem = pacSpeed * dt
        var guardN = 0
        while guardN < 8 {
            guardN += 1
            if !pac.moving {
                if (want.dx != 0 || want.dy != 0) && pacCanGo(pac.x, pac.y, want.dx, want.dy) {
                    pac.dx = want.dx; pac.dy = want.dy; pac.t = 0
                } else { return }
            }
            // мгновенный разворот посреди пути
            if want.dx == -pac.dx && want.dy == -pac.dy && pac.t > 0 && pac.x + pac.dx >= 0 && pac.x + pac.dx < Xs {
                pac.x += pac.dx; pac.y += pac.dy
                pac.dx = -pac.dx; pac.dy = -pac.dy
                pac.t = 1 - pac.t
            }
            if pac.dx != 0 { face = pac.dx > 0 ? "r" : "l" } else { face = pac.dy > 0 ? "d" : "u" }
            let need = 1 - pac.t
            if rem < need {
                pac.t += rem
                // точка съедена, как только Пакман её накрыл, не дожидаясь центра клетки: иначе при развороте она остаётся
                if pac.t >= 0.6 { eat(wrapX(pac.x + pac.dx), pac.y + pac.dy) }
                return
            }
            rem -= need
            // пришли в центр клетки
            pac.x = wrapX(pac.x + pac.dx)
            pac.y += pac.dy
            pac.t = 0
            eat(pac.x, pac.y)
            if (want.dx != 0 || want.dy != 0) && pacCanGo(pac.x, pac.y, want.dx, want.dy) {
                pac.dx = want.dx; pac.dy = want.dy
            } else if !pacCanGo(pac.x, pac.y, pac.dx, pac.dy) {
                pac.dx = 0; pac.dy = 0
                return
            }
        }
    }

    private func eat(_ x: Int, _ y: Int) {
        let v = maze[y][x]
        if v == 2 {
            maze[y][x] = 0; dotsLeft -= 1; add(10)
        } else if v == 3 {
            maze[y][x] = 0; dotsLeft -= 1; add(50)
            PacmanSound.pill.play()
            frightT = 8
            chain = 0
            for i in ghosts.indices where ghosts[i].wait <= 0 { ghosts[i].scared = true }
        }
    }

    private func moveGhost(_ i: Int, _ dt: Double) {
        if ghosts[i].wait > 0 {
            ghosts[i].wait -= dt
            return
        }
        let base = ghosts[i].scared ? 2.1 : 3.0
        let slow = on(.slow) || ice[PacCell(x: ghosts[i].m.x, y: ghosts[i].m.y)] != nil
        var rem = base * speedMul * (slow ? 0.5 : 1) * dt
        var g = ghosts[i]
        var n = 0
        while n < 8 {
            n += 1
            if !g.m.moving { chooseDir(&g) }
            if !g.m.moving { break }
            let need = 1 - g.m.t
            if rem < need { g.m.t += rem; break }
            rem -= need
            g.m.x = wrapX(g.m.x + g.m.dx)
            g.m.y += g.m.dy
            g.m.t = 0
            chooseDir(&g)
        }
        if g.m.dx != 0 { g.faceRight = g.m.dx > 0 }
        ghosts[i] = g
    }

    /// Выбор направления в центре клетки: без разворота (кроме тупика); догоняет или убегает от Пакмана
    private func chooseDir(_ g: inout PacGhost) {
        let dirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        var opts = dirs.filter { canGo(g.m.x, g.m.y, $0.0, $0.1) }
        if opts.count > 1 { opts.removeAll { $0.0 == -g.m.dx && $0.1 == -g.m.dy && g.m.moving } }
        guard !opts.isEmpty else { g.m.dx = 0; g.m.dy = 0; return }
        var pick = opts[Int.random(in: 0..<opts.count)]
        // невидимого Пакмана привидения не ищут, бродят как попало
        if !on(.hide) && Double.random(in: 0...1) < chaseProb[g.tip] {
            func d2(_ o: (Int, Int)) -> Int {
                let ax = g.m.x + o.0 - pac.x, ay = g.m.y + o.1 - pac.y
                return ax * ax + ay * ay
            }
            pick = g.scared ? opts.max { d2($0) < d2($1) }! : opts.min { d2($0) < d2($1) }!
        }
        g.m.dx = pick.0; g.m.dy = pick.1; g.m.t = 0
    }

    private func checkCollisions() {
        for i in ghosts.indices where ghosts[i].wait <= 0 {
            let dx = ghosts[i].m.px - pac.px, dy = ghosts[i].m.py - pac.py
            if dx * dx + dy * dy < 0.5 * 0.5 {
                if ghosts[i].scared || on(.fire) {
                    let prize = 200 << min(chain, 3)
                    chain += 1
                    PacmanSound.ghost.play()
                    float("+\(add(prize))", ghosts[i].m.px, ghosts[i].m.py)
                    ghosts[i] = PacGhost(m: PacMover(x: home.x, y: home.y), tip: ghosts[i].tip, scared: false, wait: 3)
                } else if on(.star) || on(.freeze) || grace > 0 {
                    continue
                } else if on(.shield) {
                    effects[.shield] = nil
                    grace = 2
                    PacmanSound.ghost.play()
                    float("🛡️", pac.px, pac.py)
                } else {
                    state = .dying
                    deathT = 1.0
                    PacmanSound.over.play()
                    return
                }
            }
        }
    }

    private func finishDeath() {
        lives -= 1
        if lives <= 0 {
            state = .over
            stopTimer()
            needsDisplay = true
            if score > 0 { recs?.beginEntry(score: score, in: recsRect) }
        } else {
            resetActors()
            state = .ready
            stopTimer()
        }
        needsDisplay = true
    }

    // MARK: Пауза

    private func setPaused(_ p: Bool) {
        if p {
            guard state == .playing else { return }
            state = .paused
            stopTimer()
        } else {
            guard state == .paused else { return }
            state = .playing
            startTimer()
        }
        autoPaused = false
        needsDisplay = true
    }

    /// Окно потеряло фокус или закрыто: игра встаёт на паузу сама
    func autoPause() {
        if state == .playing { setPaused(true); autoPaused = true }
    }

    /// Окно снова показано: продолжаем, если пауза была автоматической
    func resume() {
        if state == .paused && autoPaused { setPaused(false) }
    }

    // MARK: Управление

    private func begin() {
        guard state == .ready else { return }
        state = .playing
        startTimer()
        needsDisplay = true
    }

    private func action() {
        switch state {
        case .ready: begin()
        case .playing: setPaused(true)
        case .paused: setPaused(false)
        case .levelDone: level += 1; setupLevel()
        case .over: if recs?.entering != true { newGame() }
        case .dying: break
        }
    }

    override func keyDown(with e: NSEvent) {
        var d: (Int, Int)?
        switch e.keyCode {
        case 123, 0: d = (-1, 0)
        case 124, 2: d = (1, 0)
        case 125, 1: d = (0, 1)
        case 126, 13: d = (0, -1)
        case 49, 35: action(); return
        default: super.keyDown(with: e); return
        }
        if let d = d {
            want = (d.0, d.1)
            if state == .ready { begin() }
        }
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if newBtn.contains(p) { recs?.cancel(); newGame(); return }
        if diffBtn.contains(p) {
            difficulty = (difficulty + 1) % 3
            UserDefaults.standard.set(difficulty, forKey: "pacman.difficulty")
            while ghosts.count > ghostCount { ghosts.removeLast() }
            while ghosts.count < ghostCount {
                ghosts.append(PacGhost(m: PacMover(x: home.x, y: home.y), tip: ghosts.count, scared: false, wait: 2))
            }
            needsDisplay = true
            return
        }
        if pauseBtn.contains(p) {
            if state == .playing { setPaused(true) } else if state == .paused { setPaused(false) }
            return
        }
        if recsRect.insetBy(dx: -10, dy: -8).contains(p) || p.x > 628 { return }
        action()
    }

    // MARK: Рисование

    private let textShadow: NSShadow = {
        let s = NSShadow()
        s.shadowColor = NSColor(white: 0, alpha: 0.9)
        s.shadowOffset = NSSize(width: 0, height: -1)
        s.shadowBlurRadius = 3
        return s
    }()

    private func plate(_ r: NSRect) { GameUI.plate(r, radius: 8) }

    private func drawString(_ s: String, _ r: NSRect, size: CGFloat, color: NSColor = .white,
                            align: NSTextAlignment = .left, bold: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
            .foregroundColor: color, .paragraphStyle: p, .shadow: textShadow]
        (s as NSString).draw(in: r, withAttributes: attrs)
    }

    @discardableResult
    private func drawImage(_ name: String, in r: NSRect, alpha: CGFloat = 1) -> Bool {
        guard let img = PacmanRes.image(name) else { return false }
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        return true
    }

    private func button(_ r: NSRect, _ title: String, enabled: Bool = true) {
        GameUI.button(r, enabled: enabled, prominent: title == T("Новая игра"))     // оформление как в «Монтаже»
        drawString(title, NSRect(x: r.minX, y: r.minY + 7, width: r.width, height: 18), size: 13,
                   color: NSColor(white: 1, alpha: enabled ? 1 : 0.5), align: .center)
    }

    /// Прямоугольник клетки с дробными координатами (для плавного движения)
    private func cell(_ px: Double, _ py: Double, scale: CGFloat = 1) -> NSRect {
        let s = cs * scale
        return NSRect(x: origin.x + CGFloat(px) * cs + (cs - s) / 2, y: origin.y + CGFloat(py) * cs + (cs - s) / 2, width: s, height: s)
    }

    /// Рисует Пакмана с ртом разной ширины: open 0 — закрыт, 1 — широко открыт (дальше — раскрытие при гибели)
    private func drawPac(_ r: NSRect, open: CGFloat, alpha: CGFloat) {
        let rad = r.width / 2 * 0.94
        let half = min(172, 3 + 34 * open)
        guard let ctx = NSGraphicsContext.current else { return }
        ctx.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: r.midX, yBy: r.midY)
        switch face {
        case "l": t.scaleX(by: -1, yBy: 1)
        case "d": t.rotate(byDegrees: 90)
        case "u": t.rotate(byDegrees: -90)
        default: break
        }
        t.concat()
        let body = NSBezierPath()
        body.move(to: .zero)
        body.appendArc(withCenter: .zero, radius: rad, startAngle: half, endAngle: 360 - half, clockwise: false)
        body.close()
        NSGradient(starting: NSColor(calibratedRed: 1, green: 0.93, blue: 0.45, alpha: alpha),
                   ending: NSColor(calibratedRed: 1, green: 0.76, blue: 0, alpha: alpha))?
            .draw(in: body, relativeCenterPosition: NSPoint(x: -0.2, y: -0.25))
        NSColor(calibratedWhite: 0.1, alpha: alpha).setStroke()
        body.lineWidth = 1.3
        body.stroke()
        // глаз
        let er = rad * 0.15
        let eye = NSRect(x: rad * 0.28 - er, y: -rad * 0.5 - er, width: er * 2, height: er * 2)
        NSColor(calibratedRed: 0.25, green: 0.2, blue: 0.05, alpha: alpha).setFill()
        NSBezierPath(ovalIn: eye).fill()
        NSColor(white: 1, alpha: 0.7 * alpha).setFill()
        NSBezierPath(ovalIn: NSRect(x: eye.minX + er * 0.35, y: eye.minY + er * 0.25, width: er * 0.5, height: er * 0.5)).fill()
        ctx.restoreGraphicsState()
    }

    private func emoji(_ s: String, in r: NSRect, alpha: CGFloat = 1) {
        let font = NSFont(name: "AppleColorEmoji", size: r.height * 0.74) ?? NSFont.systemFont(ofSize: r.height * 0.74)
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: 1, alpha: alpha)]
        let size = (s as NSString).size(withAttributes: a)
        (s as NSString).draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: a)
    }

    private func drawDrop(_ d: PacDrop) {
        guard d.visible else { return }
        let r = cell(Double(d.x), Double(d.y), scale: 1.12 + 0.08 * CGFloat(sin(anim * 5)))
        let color = d.bonus?.rarity.color ?? NSColor(calibratedRed: 1, green: 0.85, blue: 0.4, alpha: 1)
        NSGradient(starting: color.withAlphaComponent(0.55), ending: color.withAlphaComponent(0))?
            .draw(in: NSBezierPath(ovalIn: r.insetBy(dx: -5, dy: -5)), relativeCenterPosition: .zero)
        let fruit = d.bonus == nil || d.bonus == .fruit
        emoji(fruit ? PacItem.of(level: level).icon : (d.bonus?.icon ?? ""), in: r)
    }

    /// Действующие эффекты с обратным отсчётом — на верхней стене поля
    private func drawEffects() {
        let list = PacBonus.allCases.filter { on($0) }
        let w: CGFloat = 54, gap: CGFloat = 4
        var x = origin.x + (W - CGFloat(list.count) * (w + gap) + gap) / 2
        for b in list {
            let left = effects[b] ?? 0, r = NSRect(x: x, y: origin.y + 1, width: w, height: cs - 2)
            NSColor(white: 0, alpha: 0.8).setFill()
            let p = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
            p.fill()
            // под конец рамка мигает
            b.rarity.color.withAlphaComponent(left > 3 || Int(left * 6) % 2 == 0 ? 0.9 : 0.25).setStroke()
            p.lineWidth = 1.5
            p.stroke()
            emoji(b.icon, in: NSRect(x: r.minX + 4, y: r.minY + 3, width: 20, height: 20))
            drawString(left.isFinite ? "\(Int(left.rounded(.up)))" : "1", NSRect(x: r.minX + 25, y: r.minY + 4, width: w - 28, height: 18), size: 14, align: .center, bold: true)
            x += w + gap
        }
    }

    /// Справа внизу: предмет уровня, монеты, собранное
    private func drawBonusPanel() {
        let r = NSRect(x: 638, y: 560, width: 190, height: 140)
        plate(r.insetBy(dx: -10, dy: -8))
        drawString(T("Бонусы"), NSRect(x: r.minX, y: r.minY, width: r.width, height: 20), size: 15, bold: true)
        let i = PacItem.of(level: level)
        emoji(i.icon, in: NSRect(x: r.minX, y: r.minY + 27, width: 24, height: 24))
        drawString(T(i.name) + ": \(i.points)", NSRect(x: r.minX + 30, y: r.minY + 30, width: r.width - 30, height: 18), size: 13)
        emoji("🪙", in: NSRect(x: r.minX, y: r.minY + 53, width: 24, height: 24))
        drawString(T("Монеты") + ": \(coins % 10) / 10", NSRect(x: r.minX + 30, y: r.minY + 56, width: r.width - 30, height: 18), size: 13)
        emoji("❤️", in: NSRect(x: r.minX, y: r.minY + 79, width: 24, height: 24))
        drawString(lifeGiven ? T("Жизнь за очки получена") : T("Жизнь за 10 000 очков"), NSRect(x: r.minX + 30, y: r.minY + 83, width: r.width - 30, height: 18), size: 12, color: NSColor(white: 1, alpha: 0.85))
        for (k, t) in taken.suffix(7).enumerated() { emoji(t, in: NSRect(x: r.minX + CGFloat(k) * 26, y: r.minY + 110, width: 24, height: 24)) }
    }

    override func draw(_ dirtyRect: NSRect) {
        // фон
        if let bg = PacmanRes.image("pacfon.jpg") {
            let s = max(bounds.width / bg.size.width, bounds.height / bg.size.height)
            let w = bg.size.width * s, h = bg.size.height * s
            bg.draw(in: NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            NSColor(calibratedRed: 0.05, green: 0.05, blue: 0.15, alpha: 1).setFill()
            bounds.fill()
        }

        plate(NSRect(x: 10, y: 6, width: bounds.width - 20, height: 42))
        plate(NSRect(x: 10, y: origin.y + H + 6, width: W + 20, height: 30))

        // шапка
        drawString(T("Очки") + ": \(score)", NSRect(x: 20, y: 14, width: 125, height: 26), size: 18, bold: true)
        button(newBtn, T("Новая игра"))
        button(pauseBtn, state == .paused ? T("Продолжить") : T("Пауза"), enabled: state == .playing || state == .paused)
        button(diffBtn, T("Сложность") + ": " + T(diffNames[difficulty]))
        drawString(T("Уровень") + " \(level)   " + T("Жизни") + ": \(lives)",
                   NSRect(x: 560, y: 16, width: 270, height: 22), size: 14, align: .right)

        // поле
        let field = NSRect(x: origin.x, y: origin.y, width: W, height: H)
        NSColor(white: 0, alpha: 0.72).setFill()
        field.fill()
        NSColor(white: 1, alpha: 0.5).setStroke()
        NSBezierPath(rect: field.insetBy(dx: -1, dy: -1)).stroke()

        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(rect: field).addClip()

        let pulse = 0.8 + 0.2 * CGFloat(sin(anim * 8))
        for y in 0..<Ys {
            for x in 0..<Xs {
                let v = maze[y][x]
                if v == 0 { continue }
                let r = NSRect(x: origin.x + CGFloat(x) * cs, y: origin.y + CGFloat(y) * cs, width: cs, height: cs)
                switch v {
                case 1:
                    // пока открыт проход сквозь стены, внутренние стены полупрозрачные
                    let ghostly = on(.walls) && x > 0 && x < Xs - 1 && y > 0 && y < Ys - 1
                    if !drawImage("1.png", in: r, alpha: ghostly ? 0.4 : 1) {
                        NSColor(calibratedRed: 0.1, green: 0.2, blue: 0.8, alpha: ghostly ? 0.4 : 1).setFill()
                        NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill()
                    }
                case 2:
                    if !drawImage("2.png", in: r) {
                        NSColor(calibratedRed: 1, green: 0.9, blue: 0.6, alpha: 1).setFill()
                        NSBezierPath(ovalIn: r.insetBy(dx: cs * 0.4, dy: cs * 0.4)).fill()
                    }
                default:
                    let pr = r.insetBy(dx: cs * (1 - pulse) / 2, dy: cs * (1 - pulse) / 2)
                    if !drawImage("3.png", in: pr) {
                        NSColor.white.setFill()
                        NSBezierPath(ovalIn: pr.insetBy(dx: cs * 0.22, dy: cs * 0.22)).fill()
                    }
                }
            }
        }

        for (c, t) in ice {
            NSColor(calibratedRed: 0.55, green: 0.85, blue: 1, alpha: CGFloat(min(0.45, t * 0.2))).setFill()
            NSBezierPath(roundedRect: cell(Double(c.x), Double(c.y)).insetBy(dx: 3, dy: 3), xRadius: 7, yRadius: 7).fill()
        }
        for f in flies {
            let x = f.x + (pac.px - f.x) * f.t * f.t, y = f.y + (pac.py - f.y) * f.t * f.t
            if !drawImage("2.png", in: cell(x, y)) {
                NSColor(calibratedRed: 1, green: 0.9, blue: 0.6, alpha: 1).setFill()
                NSBezierPath(ovalIn: cell(x, y, scale: 0.2)).fill()
            }
        }
        if let i = item { drawDrop(i) }
        if let d = drop { drawDrop(d) }

        // радар: предполагаемый путь каждого привидения
        if on(.radar) {
            for g in ghosts where g.wait <= 0 {
                let pts = predict(g).map { NSPoint(x: origin.x + ($0.x + 0.5) * cs, y: origin.y + ($0.y + 0.5) * cs) }
                guard pts.count > 1, let end = pts.last else { continue }
                let p = NSBezierPath()
                p.move(to: pts[0])
                for q in pts.dropFirst() { p.line(to: q) }
                p.lineWidth = 2.5
                p.setLineDash([5, 5], count: 2, phase: CGFloat(-anim * 20))
                NSColor(calibratedRed: 1, green: 0.35, blue: 0.3, alpha: 0.85).setStroke()
                p.stroke()
                NSColor(calibratedRed: 1, green: 0.35, blue: 0.3, alpha: 0.95).setFill()
                NSBezierPath(ovalIn: NSRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)).fill()
            }
        }

        // привидения
        let blink = frightT > 0 && frightT < 2 && Int(frightT * 5) % 2 == 0
        for g in ghosts {
            let side = g.faceRight ? "r" : "l"
            let name: String
            if g.scared && !blink { name = "g" + side } else { name = ghostNames[g.tip] + side }
            let r = cell(g.m.px, g.m.py)
            if !drawImage(name + ".png", in: r) {
                (g.scared ? NSColor.cyan : NSColor.red).setFill()
                NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
            }
            if on(.freeze) {
                NSColor(calibratedRed: 0.6, green: 0.88, blue: 1, alpha: 0.5).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
            }
        }

        // свечение вокруг Пакмана: чем он сейчас защищён или силён
        let glow: NSColor? = on(.star) ? PacRarity.legendary.color : (on(.fire) ? NSColor(calibratedRed: 1, green: 0.4, blue: 0.1, alpha: 1)
            : (on(.shield) || grace > 0 ? PacRarity.rare.color : nil))
        if let c = glow, state != .dying {
            let r = cell(pac.px, pac.py, scale: 1.55 + 0.12 * CGFloat(sin(anim * 9)))
            NSGradient(starting: c.withAlphaComponent(0.75), ending: c.withAlphaComponent(0))?.draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: .zero)
            if on(.shield) || grace > 0 {
                c.withAlphaComponent(0.9).setStroke()
                let ring = NSBezierPath(ovalIn: cell(pac.px, pac.py, scale: 1.2))
                ring.lineWidth = 2
                ring.stroke()
            }
        }

        // Пакман: рот открывается и закрывается, пока он идёт; при гибели раскрывается и исчезает
        var open: CGFloat = pac.moving ? CGFloat(0.06 + 0.94 * abs(sin(chomp * Double.pi))) : 0.5
        var alpha: CGFloat = 1
        var scale: CGFloat = 1
        if state == .dying {
            open = 1 + CGFloat(1 - deathT) * 4
            alpha = CGFloat(max(0, min(1, deathT * 1.6)))
            scale = 1 - CGFloat(1 - deathT) * 0.3
        }
        if on(.hide) && state != .dying { alpha = 0.4 }
        drawPac(cell(pac.px, pac.py, scale: scale), open: open, alpha: alpha)

        // всплывающие очки
        for f in floats {
            drawString(f.text, NSRect(x: min(max(origin.x, origin.x + f.p.x * cs - 45), origin.x + W - 90), y: origin.y + f.p.y * cs - 8, width: 90, height: 20), size: 14,
                       color: NSColor(calibratedRed: 1, green: 0.9, blue: 0.4, alpha: CGFloat(min(1, f.life * 2))),
                       align: .center, bold: true)
        }
        NSGraphicsContext.current?.restoreGraphicsState()
        drawEffects()

        // подвал: подсказка об управлении или что сделал подобранный бонус
        drawString(hintT > 0 ? hint : T("Стрелки или WASD — движение · пробел — пауза · съешьте все точки"),
                   NSRect(x: 20, y: origin.y + H + 13, width: W, height: 18), size: 12,
                   color: NSColor(white: 1, alpha: 0.9))

        // рекорды
        plate(recsRect.insetBy(dx: -10, dy: -8))
        recs?.draw(in: recsRect)
        drawBonusPanel()

        // завеса и надписи
        var title = "", sub = ""
        switch state {
        case .ready:
            if level == 1 && score == 0 { title = "Pacman" }
            sub = T("Нажмите пробел или стрелку, чтобы начать")
        case .paused:
            title = T("Пауза"); sub = T("Нажмите, чтобы продолжить")
        case .levelDone:
            title = T("Уровень") + " \(level) " + T("пройден!"); sub = T("Нажмите, чтобы продолжить")
        case .over:
            title = T("Игра окончена")
            sub = T("Очки") + ": \(score)   ·   " + T("Нажмите, чтобы начать заново")
        case .playing, .dying:
            break
        }
        if !sub.isEmpty {
            let y = state == .ready ? field.midY + 60 : field.midY
            GameUI.plate(NSRect(x: field.minX + 20, y: y - 46, width: field.width - 40, height: 84), alpha: state == .ready ? 0.45 : 0.66)
            if !title.isEmpty {
                drawString(title, NSRect(x: field.minX, y: y - 40, width: field.width, height: 40), size: 30,
                           color: NSColor(calibratedRed: 1, green: 0.88, blue: 0.2, alpha: 1), align: .center, bold: true)
            }
            drawString(sub, NSRect(x: field.minX, y: y + 6, width: field.width, height: 22), size: 15,
                       color: NSColor(white: 1, alpha: 0.9), align: .center)
        }
    }
}

final class PacmanWindowController: NSObject, NSWindowDelegate {
    static let shared = PacmanWindowController()
    private var window: NSWindow?
    private var game: PacmanView?

    func show() {
        if window == nil {
            let size = NSSize(width: 850, height: 720)
            PacmanSound.warmUp()
            let v = PacmanView(frame: NSRect(origin: .zero, size: size))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            GameHost.install(w, v)
            w.delegate = self
            if !w.setFrameUsingName("PacmanWindow") { w.center() }
            w.setFrameAutosaveName("PacmanWindow")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = "Pacman"
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game {
            window?.makeFirstResponder(g)
            g.resume()
        }
    }

    @objc private func languageChanged() {
        game?.needsDisplay = true
    }

    func windowDidResignKey(_ notification: Notification) { game?.autoPause() }
    func windowWillClose(_ notification: Notification) { game?.autoPause() }
}
