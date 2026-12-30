import SwiftUI
import SpriteKit

/// Безопасные отступы экрана — задаются из SwiftUI, сцены подписываются на изменения.
enum SafeArea {
    static var insets = EdgeInsets()
    static let changed = Notification.Name("ChalkBall.safeAreaChanged")
}

/// Прогресс игрока: до какого уровня открыт доступ.
enum Progress {
    static var maxLevel: Int {
        get {
            if Debug.unlockAllLevels { return Levels.all.count }
            return min(max(ChalkPlatform.defaults.integer(forKey: "maxLevel"), ChalkPlatform.defaults.integer(forKey: "level"), 1), Levels.all.count)
        }
        set { ChalkPlatform.defaults.set(min(newValue, Levels.all.count), forKey: "maxLevel") }
    }

    /// «Сбросить всё»: закрыть уровни, стереть рекорды и звёзды — как сразу после установки.
    static func resetEverything() {
        reset()
        Scores.resetAll()
        GameCenter.shared.reportReset()     // сообщить о сбросе другим устройствам через Game Center
    }

    /// Сброс пришёл с другого устройства игрока (через Game Center).
    static func adoptRemoteReset(epoch: Int, carried: Int) {
        reset()
        Scores.resetAll(epoch: epoch, carried: carried)
    }

    /// «Начать сначала»: закрыть все уровни, кроме первого.
    static func reset() {
        ChalkPlatform.defaults.set(1, forKey: "maxLevel")
        ChalkPlatform.defaults.set(1, forKey: "level")
    }
}

/// Переходы между титульным экраном и игрой.
enum Nav {
    static func showTitle(from scene: SKScene) {
        guard let view = scene.view else { return }
        let t = TitleScene(size: ChalkPlatform.sceneSize(view))
        t.scaleMode = ChalkPlatform.scaleMode
        view.presentScene(t, transition: .fade(with: .black, duration: 0.45))
    }

    static func showEditor(level: Int, from scene: SKScene) {
        guard let view = scene.view else { return }
        let e = LevelEditorScene(size: ChalkPlatform.sceneSize(view))
        e.scaleMode = ChalkPlatform.scaleMode
        e.levelNumber = level
        view.presentScene(e, transition: .fade(with: .black, duration: 0.45))
    }

    static func showGame(level: Int, from scene: SKScene) {
        guard let view = scene.view else { return }
        let g = GameScene(size: ChalkPlatform.sceneSize(view))
        g.scaleMode = ChalkPlatform.scaleMode
        g.startLevel = level
        view.presentScene(g, transition: .fade(with: .black, duration: 0.45))
    }
}
