import AppKit
import UniformTypeIdentifiers

/// Обмен проектом с другими программами: FCPXML (Final Cut Pro, DaVinci Resolve), Premiere XML (xmeml) и EDL (CMX 3600).
/// Переносятся дорожки, места клипов, обрезки, скорость, громкость, прозрачность, простые титры; цвет, кеинг, подложки и переходы остаются в «Монтаже»
enum MExchangeFormat: CaseIterable {
    case fcpxml, xmeml, edl

    var title: String {
        switch self {
        case .fcpxml: return T("Final Cut Pro / DaVinci Resolve (FCPXML)…")
        case .xmeml: return T("Premiere Pro / DaVinci Resolve (XML)…")
        case .edl: return T("Список склеек (EDL, CMX 3600)…")
        }
    }
    var ext: String {
        switch self { case .fcpxml: return "fcpxml"; case .xmeml: return "xml"; case .edl: return "edl" }
    }
}

enum MExchange {
    // MARK: общее

    private struct Item {
        let clip: MClip
        let media: MMedia?
        var path: String { clip.path }
        var isAudioOnly: Bool { clip.kind == .audio }
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func frames(_ sec: Double, _ fps: Int) -> Int { max(0, Int((sec * Double(fps)).rounded())) }
    private static func rat(_ sec: Double, _ fps: Int) -> String { "\(frames(sec, fps) * 100)/\(fps * 100)s" }

    private static func fileURL(_ path: String) -> String { URL(fileURLWithPath: path).absoluteString }

    private static func items(_ p: MProject) -> [Item] {
        p.clips.sorted { ($0.start, $0.track) < ($1.start, $1.track) }.map { c in
            Item(clip: c, media: p.media.first(where: { $0.path == c.path }))
        }
    }

    private static func dB(_ v: Double) -> String {
        v <= 0.0001 ? "-96dB" : String(format: "%.2fdB", 20 * log10(v))
    }

    // MARK: FCPXML 1.8

    static func fcpxml(_ p: MProject, name: String) -> String {
        let fps = max(1, p.fps)
        let its = items(p)
        let total = max(1, its.map { $0.clip.end }.max() ?? 1)
        var assets: [String: String] = [:]          // ключ → id
        var assetXML: [String] = []
        func asset(_ it: Item) -> String {
            let key = it.path + (it.isAudioOnly ? "#a" : "#v")
            if let id = assets[key] { return id }
            let id = "a\(assets.count + 1)"
            assets[key] = id
            let m = it.media
            let dur = max(it.clip.srcDuration, m?.duration ?? 0, it.clip.outPoint)
            let hasV = !it.isAudioOnly && (m?.hasVideo ?? true)
            let hasA = it.isAudioOnly || (m?.hasAudio ?? it.clip.hasAudio)
            var a = "<asset id=\"\(id)\" name=\"\(esc(m?.name ?? it.clip.name))\" src=\"\(esc(fileURL(it.path)))\" start=\"0s\" duration=\"\(rat(it.clip.kind == .image ? 0 : dur, fps))\""
            a += " hasVideo=\"\(hasV ? 1 : 0)\" hasAudio=\"\(hasA ? 1 : 0)\""
            if hasV { a += " format=\"r1\"" }
            if hasA { a += " audioSources=\"1\" audioChannels=\"2\" audioRate=\"48000\"" }
            a += "/>"
            assetXML.append(a)
            return id
        }
        var body: [String] = []
        var needTitleFx = false
        var styleN = 0
        for it in its {
            let c = it.clip
            let off = rat(c.start, fps)
            let dur = rat(c.duration, fps)
            if c.kind == .title {
                if c.plate != nil || c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                needTitleFx = true
                styleN += 1
                let lane = c.track - MTracks.video + 1 + MTracks.video          // поверх видео
                _ = lane
                let ln = c.track + 1
                let col = fcpColor(c.textColor)
                let size = Int((Double(p.height) * c.textSize).rounded())
                body.append("""
                    <title ref="rT" lane="\(ln)" offset="\(off)" name="\(esc(String(c.text.prefix(40))))" start="3600s" duration="\(dur)">
                        <text><text-style ref="ts\(styleN)">\(esc(c.text))</text-style></text>
                        <text-style-def id="ts\(styleN)"><text-style font="\(esc(c.fontName ?? "Helvetica"))" fontSize="\(size)" fontColor="\(col)"\(c.bold == true ? " bold=\"1\"" : "")\(c.italic == true ? " italic=\"1\"" : "")/></text-style-def>
                    </title>
                """)
                continue
            }
            let id = asset(it)
            let start = rat(c.inPoint, fps)
            let lane = MTracks.isVideo(c.track) ? c.track + 1 : -(c.track - MTracks.video + 1)
            var inner = ""
            if abs(c.speed - 1) > 0.001 {
                let srcLen = c.outPoint - c.inPoint
                inner += "<timeMap><timept time=\"0s\" value=\"\(rat(c.inPoint, fps))\" interp=\"linear\"/><timept time=\"\(dur)\" value=\"\(rat(c.inPoint + srcLen, fps))\" interp=\"linear\"/></timeMap>"
            }
            if let o = c.opacity, o < 0.999, !it.isAudioOnly { inner += "<adjust-blend amount=\"\(String(format: "%.3f", o))\"/>" }
            let vol = (c.kind == .video && c.muted) ? 0 : c.volume
            if abs(vol - 1) > 0.001 || (c.kind == .video && c.muted) { inner += "<adjust-volume amount=\"\(dB(vol))\"/>" }
            let tag = "asset-clip"
            body.append("<\(tag) ref=\"\(id)\" lane=\"\(lane)\" offset=\"\(off)\" name=\"\(esc(c.name))\" start=\"\(start)\" duration=\"\(dur)\"\(c.kind == .image ? " tcFormat=\"NDF\"" : "")>\(inner)</\(tag)>")
        }
        var res = "<format id=\"r1\" name=\"FFVideoFormat\(p.height)p\(fps)\" frameDuration=\"1/\(fps)s\" width=\"\(p.width)\" height=\"\(p.height)\"/>\n"
        res += assetXML.joined(separator: "\n")
        if needTitleFx { res += "\n<effect id=\"rT\" name=\"Basic Title\" uid=\".../Titles.localized/Build In:Out.localized/Basic Title.localized/Basic Title.moti\"/>" }
        let pname = esc(name)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.8">
        <resources>
        \(res)
        </resources>
        <library>
        <event name="\(pname)">
        <project name="\(pname)">
        <sequence format="r1" duration="\(rat(total, fps))" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">
        <spine>
        <gap name="Gap" offset="0s" start="0s" duration="\(rat(total, fps))">
        \(body.joined(separator: "\n"))
        </gap>
        </spine>
        </sequence>
        </project>
        </event>
        </library>
        </fcpxml>
        """
    }

    /// Цвет титра в виде «r g b a» (0…1)
    private static func fcpColor(_ name: String) -> String {
        let table: [String: String] = ["white": "1 1 1 1", "black": "0 0 0 1", "yellow": "1 1 0 1", "red": "1 0 0 1", "green": "0 0.5 0 1",
                                       "blue": "0 0 1 1", "cyan": "0 1 1 1", "orange": "1 0.65 0 1", "gray": "0.5 0.5 0.5 1", "pink": "1 0.75 0.8 1",
                                       "purple": "0.5 0 0.5 1", "magenta": "1 0 1 1", "gold": "1 0.84 0 1", "brown": "0.65 0.16 0.16 1", "lime": "0.2 0.9 0.2 1", "navy": "0 0 0.5 1"]
        if let t = table[name.lowercased()] { return t }
        var h = name.lowercased()
        if h.hasPrefix("#") { h.removeFirst() } else if h.hasPrefix("0x") { h.removeFirst(2) }
        if h.count >= 6, let v = UInt32(h.prefix(6), radix: 16) {
            return String(format: "%.3f %.3f %.3f 1", Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
        }
        return "1 1 1 1"
    }

    // MARK: Premiere XML (xmeml, версия 4)

    static func xmeml(_ p: MProject, name: String) -> String {
        let fps = max(1, p.fps)
        let its = items(p)
        let total = frames(max(1, its.map { $0.clip.end }.max() ?? 1), fps)
        var fileIDs: [String: String] = [:]
        var firstFile: Set<String> = []
        func rate() -> String { "<rate><timebase>\(fps)</timebase><ntsc>FALSE</ntsc></rate>" }
        func fileXML(_ it: Item, audio: Bool, video: Bool) -> String {
            let key = it.path
            let id = fileIDs[key] ?? "file-\(fileIDs.count + 1)"
            fileIDs[key] = id
            if firstFile.contains(key) { return "<file id=\"\(id)\"/>" }
            firstFile.insert(key)
            let m = it.media
            let dur = frames(max(it.clip.srcDuration, m?.duration ?? 0, it.clip.outPoint), fps)
            let hasA = m?.hasAudio ?? it.clip.hasAudio, hasV = (m?.hasVideo ?? true) && !it.isAudioOnly
            var media = "<media>"
            if hasV { media += "<video><samplecharacteristics>\(rate())<width>\(p.width)</width><height>\(p.height)</height></samplecharacteristics></video>" }
            if hasA { media += "<audio><samplecharacteristics><depth>16</depth><samplerate>48000</samplerate></samplecharacteristics><channelcount>2</channelcount></audio>" }
            media += "</media>"
            return "<file id=\"\(id)\"><name>\(esc(m?.name ?? it.clip.name))</name><pathurl>\(esc(fileURL(it.path)))</pathurl>\(rate())<duration>\(dur)</duration>\(media)</file>"
        }
        func clipItem(_ it: Item, idx: Int, audio: Bool) -> String {
            let c = it.clip
            let s = frames(c.start, fps), e = frames(c.end, fps)
            let i0 = frames(c.inPoint, fps), o0 = frames(c.outPoint, fps)
            var x = "<clipitem id=\"ci\(idx)\(audio ? "a" : "v")\"><name>\(esc(c.name))</name><enabled>TRUE</enabled><duration>\(frames(max(c.srcDuration, c.outPoint), fps))</duration>\(rate())"
            x += "<start>\(s)</start><end>\(e)</end><in>\(i0)</in><out>\(o0)</out>"
            x += fileXML(it, audio: audio, video: !audio)
            var filters = ""
            if abs(c.speed - 1) > 0.001 {
                filters += "<filter><effect><name>Time Remap</name><effectid>timeremap</effectid><effectcategory>motion</effectcategory><effecttype>motion</effecttype><mediatype>video</mediatype>"
                filters += "<parameter><parameterid>variablespeed</parameterid><name>variablespeed</name><valuemin>0</valuemin><valuemax>1</valuemax><value>0</value></parameter>"
                filters += "<parameter><parameterid>speed</parameterid><name>speed</name><valuemin>-100000</valuemin><valuemax>100000</valuemax><value>\(String(format: "%.2f", c.speed * 100))</value></parameter>"
                filters += "<parameter><parameterid>reverse</parameterid><name>reverse</name><value>\(c.reversed == true ? "TRUE" : "FALSE")</value></parameter></effect></filter>"
            }
            if audio {
                let vol = (c.kind == .video && c.muted) ? 0 : c.volume
                if abs(vol - 1) > 0.001 {
                    filters += "<filter><effect><name>Audio Levels</name><effectid>audiolevels</effectid><effectcategory>audiolevels</effectcategory><effecttype>audiolevels</effecttype><mediatype>audio</mediatype><parameter><parameterid>level</parameterid><name>Level</name><value>\(String(format: "%.4f", vol))</value></parameter></effect></filter>"
                }
                x += "<sourcetrack><mediatype>audio</mediatype><trackindex>1</trackindex></sourcetrack>"
            } else if let o = c.opacity, o < 0.999 {
                filters += "<filter><effect><name>Basic Motion</name><effectid>basic</effectid><effectcategory>motion</effectcategory><effecttype>motion</effecttype><mediatype>video</mediatype></effect></filter><filter><effect><name>Opacity</name><effectid>opacity</effectid><effectcategory>motion</effectcategory><effecttype>motion</effecttype><mediatype>video</mediatype><parameter><parameterid>opacity</parameterid><name>opacity</name><value>\(String(format: "%.1f", o * 100))</value></parameter></effect></filter>"
            }
            return x + filters + "</clipitem>"
        }
        var video = ""
        for t in MTracks.videoTracks {
            let row = its.enumerated().filter { $0.element.clip.track == t && $0.element.clip.kind != .title && $0.element.clip.kind != .audio }
            if row.isEmpty { continue }
            video += "<track>" + row.map { clipItem($0.element, idx: $0.offset, audio: false) }.joined() + "</track>"
        }
        var audio = ""
        // звук самих видеоклипов — на своих звуковых дорожках после дорожек проекта
        for t in MTracks.audioTracks {
            let row = its.enumerated().filter { $0.element.clip.track == t && $0.element.clip.kind == .audio }
            if row.isEmpty { continue }
            audio += "<track>" + row.map { clipItem($0.element, idx: $0.offset, audio: true) }.joined() + "</track>"
        }
        for t in MTracks.videoTracks {
            let row = its.enumerated().filter { $0.element.clip.track == t && $0.element.clip.kind == .video && $0.element.clip.hasAudio && !$0.element.clip.muted }
            if row.isEmpty { continue }
            audio += "<track>" + row.map { clipItem($0.element, idx: $0.offset, audio: true) }.joined() + "</track>"
        }
        let pname = esc(name)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE xmeml>
        <xmeml version="4">
        <sequence id="sequence-1">
        <name>\(pname)</name>
        <duration>\(total)</duration>
        \(rate())
        <timecode>\(rate())<string>00:00:00:00</string><frame>0</frame><displayformat>NDF</displayformat></timecode>
        <media>
        <video><format><samplecharacteristics>\(rate())<width>\(p.width)</width><height>\(p.height)</height><pixelaspectratio>square</pixelaspectratio></samplecharacteristics></format>\(video)</video>
        <audio><numOutputChannels>2</numOutputChannels>\(audio)</audio>
        </media>
        </sequence>
        </xmeml>
        """
    }

    // MARK: EDL (CMX 3600)

    private static func tc(_ f: Int, _ fps: Int, base: Int = 0) -> String {
        let t = f + base
        let ff = t % fps, ss = (t / fps) % 60, mm = (t / fps / 60) % 60, hh = t / fps / 3600
        return String(format: "%02d:%02d:%02d:%02d", hh, mm, ss, ff)
    }

    static func edl(_ p: MProject, name: String) -> String {
        let fps = max(1, p.fps)
        var out = "TITLE: \(name)\nFCM: NON-DROP FRAME\n\n"
        let base = fps * 3600                              // монтаж начинается с 01:00:00:00
        var n = 0
        // по дорожкам: сначала видео снизу вверх, затем звук; события на разных дорожках могут пересекаться по времени
        let order = MTracks.videoTracks + MTracks.audioTracks
        for t in order {
            let row = p.clips.filter { $0.track == t && $0.kind != .title }.sorted { $0.start < $1.start }
            for c in row {
                n += 1
                let ch = MTracks.isVideo(t) ? "V" : "A"
                let sIn = frames(c.inPoint, fps), sOut = sIn + frames(c.duration * abs(c.speed), fps)
                let rIn = frames(c.start, fps), rOut = rIn + frames(c.duration, fps)
                let reel = "AX"
                out += String(format: "%03d  %@       %@     C        ", n, reel, ch)
                out += "\(tc(sIn, fps)) \(tc(sOut, fps)) \(tc(rIn, fps, base: base)) \(tc(rOut, fps, base: base))\n"
                if abs(c.speed - 1) > 0.001 {
                    out += String(format: "M2   %@       %.1f                %@\n", reel, c.speed * Double(fps), tc(sIn, fps))
                }
                out += "* FROM CLIP NAME: \(c.name)\n"
                out += "* SOURCE FILE: \(c.path)\n"
                out += "* TRACK: \(MTracks.name(t))\n\n"
            }
        }
        for c in p.clips where c.kind == .title {
            out += "* TITLE (не переносится): \(c.text.replacingOccurrences(of: "\n", with: " ")) @ \(tc(frames(c.start, fps), fps, base: base))\n"
        }
        return out
    }

    // MARK: окно сохранения

    static func run(_ f: MExchangeFormat, _ m: MontageModel) {
        let p = m.project
        guard !p.clips.isEmpty else { m.message = T("В монтаже нет клипов"); return }
        let name = m.projectURL?.deletingPathExtension().lastPathComponent ?? T("Монтаж")
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + "." + f.ext
        panel.allowedContentTypes = [UTType(filenameExtension: f.ext)].compactMap { $0 }
        panel.message = T("Файлы-источники указываются по их путям и не копируются: оставьте их на месте.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text: String
        switch f {
        case .fcpxml: text = fcpxml(p, name: name)
        case .xmeml: text = xmeml(p, name: name)
        case .edl: text = edl(p, name: name)
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            m.message = T("Экспортировано:") + " " + url.lastPathComponent
        } catch {
            m.message = T("Не удалось сохранить файл") + ": " + error.localizedDescription
        }
    }
}
