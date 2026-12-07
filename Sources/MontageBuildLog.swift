// MontageBuildLog.swift — окно «Журнал пересборок просмотра»: какие куски и почему пересобирались, и как просмотр читает каждый видеофайл
import Foundation
import AppKit

extension MontageModel {
    func showBuildLog() {
        var s = (engineActive ? T("Просмотр: новый движок, без сборки кусков") : Tf("Просмотр: старый путь (куски ffmpeg). Причина: %@", engineReason ?? T("полноэкранный просмотр"))) + "\n\n"
        s += Tf("Кусков просмотра собрано за сеанс: %@", String(Self.chunkBuilds)) + "\n\n"
        s += T("Последние сборки, новые сверху:") + "\n"
        s += Self.buildLog.isEmpty ? T("Пока ни одного куска не собиралось") : Self.buildLog.suffix(60).reversed().joined(separator: "\n")
        s += "\n\n" + T("Видео в монтаже и как их читает просмотр:") + "\n"
        for x in project.media where x.hasVideo && !x.isImage {
            let how: String
            if x.hdr { how = T("напрямую (HDR, копии не делаются)") }
            else if !MProxy.enabled { how = T("прокси выключены") }
            else if MProxy.lookup(x.path) != nil { how = T("по лёгкой копии") }
            else if x.heavy == true { how = T("копия ещё делается") }
            else { how = T("напрямую, ролик не тяжёлый") }
            let size = (x.pw != nil && x.ph != nil) ? "\(x.pw ?? 0)×\(x.ph ?? 0)" : "?"
            s += "• \(x.name): \(x.codec ?? "?"), \(size)\(x.hdr ? ", HDR" : "") — \(how)\n"
        }
        aiShowText(T("Журнал пересборок просмотра"), s, buttons: [T("Закрыть")])
    }
}
