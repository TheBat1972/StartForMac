import SwiftUI
import Combine
import AppKit
import CoreImage
import Vision
import CoreLocation
import UniformTypeIdentifiers

// MARK: - Генератор QR-кодов
// Матрица модулей строится Core Image, дальше код рисуется сам (квадраты, скруглённые, точки, логотип) и сохраняется в PNG, SVG и PDF.
// После каждой правки готовый код читается обратно через Vision и сравнивается с исходным текстом.

enum QRKind: Int, CaseIterable, Identifiable {
    case text, url, wifi, contact, mail, phone, calendar, geo
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .text: return T("Текст")
        case .url: return T("Ссылка")
        case .wifi: return T("Wi-Fi")
        case .contact: return T("Контакт")
        case .mail: return T("Почта")
        case .phone: return T("Телефон и SMS")
        case .calendar: return T("Событие")
        case .geo: return T("Геоточка")
        }
    }
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .url: return "link"
        case .wifi: return "wifi"
        case .contact: return "person.crop.rectangle"
        case .mail: return "envelope"
        case .phone: return "phone"
        case .calendar: return "calendar"
        case .geo: return "mappin.and.ellipse"
        }
    }
}

enum QRShape: Int { case square, rounded, dots }

enum QRECC: Int, CaseIterable {
    case l, m, q, h
    var letter: String { ["L", "M", "Q", "H"][rawValue] }
    var label: String { ["L · 7 %", "M · 15 %", "Q · 25 %", "H · 30 %"][rawValue] }
}

enum QRStatus { case none, checking, ok, differs, unreadable, tooLong }

struct QRStyle {
    var shape: QRShape = .square
    var margin = 4
    var fg = NSColor.black
    var bg = NSColor.white
    var logo: NSImage?
    var logoPct: Double = 0.18
}

// MARK: Движок

enum QREngine {
    /// Матрица модулей (true — тёмный), без полей. nil — данных слишком много
    static func matrix(_ text: String, ecc: QRECC) -> [[Bool]]? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue(ecc.letter, forKey: "inputCorrectionLevel")
        guard let img = f.outputImage else { return nil }
        let n = Int(img.extent.width)
        guard n >= 21, Int(img.extent.height) == n else { return nil }
        guard let cg = CIContext(options: nil).createCGImage(img, from: img.extent) else { return nil }
        var px = [UInt8](repeating: 255, count: n * n)
        let ok: Bool = px.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .none
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        return (0..<n).map { r in (0..<n).map { c in px[r * n + c] < 128 } }
    }

    /// Контур всех тёмных модулей в «модульных» координатах (начало слева сверху, ось Y вниз). Заливать по правилу even-odd
    static func path(_ m: [[Bool]], _ shape: QRShape) -> CGPath {
        let n = m.count
        let p = CGMutablePath()
        func inFinder(_ r: Int, _ c: Int) -> Bool { (r < 7 && c < 7) || (r < 7 && c >= n - 7) || (r >= n - 7 && c < 7) }
        for r in 0..<n {
            for c in 0..<n where m[r][c] {
                if shape != .square && inFinder(r, c) { continue }
                let rect = CGRect(x: c, y: r, width: 1, height: 1)
                switch shape {
                case .square: p.addRect(rect)
                case .rounded: p.addRoundedRect(in: rect, cornerWidth: 0.3, cornerHeight: 0.3)
                case .dots: p.addEllipse(in: rect.insetBy(dx: 0.08, dy: 0.08))
                }
            }
        }
        if shape != .square {
            let rad: [CGFloat] = shape == .rounded ? [1.8, 1.2, 0.9] : [3.0, 2.0, 1.5]
            for (r0, c0) in [(0, 0), (0, n - 7), (n - 7, 0)] {
                p.addRoundedRect(in: CGRect(x: c0, y: r0, width: 7, height: 7), cornerWidth: rad[0], cornerHeight: rad[0])
                p.addRoundedRect(in: CGRect(x: c0 + 1, y: r0 + 1, width: 5, height: 5), cornerWidth: rad[1], cornerHeight: rad[1])
                p.addRoundedRect(in: CGRect(x: c0 + 2, y: r0 + 2, width: 3, height: 3), cornerWidth: rad[2], cornerHeight: rad[2])
            }
        }
        return p
    }

    static func draw(into ctx: CGContext, side: CGFloat, matrix m: [[Bool]], style st: QRStyle) {
        let n = CGFloat(m.count)
        let total = n + 2 * CGFloat(st.margin)
        let s = side / total
        ctx.setFillColor(st.bg.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(st.margin) * s, y: side - CGFloat(st.margin) * s)
        ctx.scaleBy(x: s, y: -s)
        ctx.setFillColor(st.fg.cgColor)
        ctx.addPath(path(m, st.shape))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
        if let logo = st.logo, let cg = logo.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let plate = n * s * CGFloat(st.logoPct)
            let r = CGRect(x: (side - plate) / 2, y: (side - plate) / 2, width: plate, height: plate)
            ctx.setFillColor(st.bg.cgColor)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: plate * 0.12, cornerHeight: plate * 0.12, transform: nil))
            ctx.fillPath()
            let inner = r.insetBy(dx: plate * 0.08, dy: plate * 0.08)
            let ar = CGFloat(cg.width) / CGFloat(max(1, cg.height))
            var w = inner.width, h = inner.height
            if ar > 1 { h = w / ar } else { w = h * ar }
            ctx.draw(cg, in: CGRect(x: inner.midX - w / 2, y: inner.midY - h / 2, width: w, height: h))
        }
    }

    /// Картинка: размер подгоняется так, чтобы модуль занимал целое число пикселей (края без швов)
    static func image(matrix m: [[Bool]], style st: QRStyle, pixels: Int) -> CGImage? {
        let total = m.count + 2 * st.margin
        let side = max(1, pixels / total) * total
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        draw(into: ctx, side: CGFloat(side), matrix: m, style: st)
        return ctx.makeImage()
    }

    static func png(matrix m: [[Bool]], style st: QRStyle, pixels: Int) -> Data? {
        guard let cg = image(matrix: m, style: st, pixels: pixels) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    static func pdf(matrix m: [[Bool]], style st: QRStyle) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data) else { return nil }
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        draw(into: ctx, side: 300, matrix: m, style: st)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    private static func f(_ v: CGFloat) -> String {
        var s = String(format: "%.3f", Double(v))
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private static func hex(_ c: NSColor) -> String {
        let x = c.usingColorSpace(.sRGB) ?? c
        func b(_ v: CGFloat) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", b(x.redComponent), b(x.greenComponent), b(x.blueComponent))
    }

    static func svg(matrix m: [[Bool]], style st: QRStyle, pixels: Int) -> String {
        let n = CGFloat(m.count)
        let total = n + 2 * CGFloat(st.margin)
        var d = ""
        path(m, st.shape).applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: d += "M\(f(p[0].x)) \(f(p[0].y))"
            case .addLineToPoint: d += "L\(f(p[0].x)) \(f(p[0].y))"
            case .addQuadCurveToPoint: d += "Q\(f(p[0].x)) \(f(p[0].y)) \(f(p[1].x)) \(f(p[1].y))"
            case .addCurveToPoint: d += "C\(f(p[0].x)) \(f(p[0].y)) \(f(p[1].x)) \(f(p[1].y)) \(f(p[2].x)) \(f(p[2].y))"
            case .closeSubpath: d += "Z"
            @unknown default: break
            }
        }
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        s += "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" viewBox=\"0 0 \(f(total)) \(f(total))\" width=\"\(pixels)\" height=\"\(pixels)\">\n"
        s += "<rect width=\"\(f(total))\" height=\"\(f(total))\" fill=\"\(hex(st.bg))\"/>\n"
        let crisp = st.shape == .square ? " shape-rendering=\"crispEdges\"" : ""
        s += "<path transform=\"translate(\(st.margin) \(st.margin))\" fill=\"\(hex(st.fg))\" fill-rule=\"evenodd\"\(crisp) d=\"\(d)\"/>\n"
        if let logo = st.logo, let cg = logo.cgImage(forProposedRect: nil, context: nil, hints: nil), let pngData = smallPNG(cg, maxSide: 512) {
            let plate = n * CGFloat(st.logoPct)
            let x = (total - plate) / 2
            let inner = plate * 0.84
            let ix = x + plate * 0.08
            s += "<rect x=\"\(f(x))\" y=\"\(f(x))\" width=\"\(f(plate))\" height=\"\(f(plate))\" rx=\"\(f(plate * 0.12))\" fill=\"\(hex(st.bg))\"/>\n"
            s += "<image x=\"\(f(ix))\" y=\"\(f(ix))\" width=\"\(f(inner))\" height=\"\(f(inner))\" preserveAspectRatio=\"xMidYMid meet\" xlink:href=\"data:image/png;base64,\(pngData.base64EncodedString())\"/>\n"
        }
        s += "</svg>\n"
        return s
    }

    private static func smallPNG(_ cg: CGImage, maxSide: Int) -> Data? {
        let k = min(1.0, Double(maxSide) / Double(max(cg.width, cg.height)))
        let w = max(1, Int(Double(cg.width) * k)), h = max(1, Int(Double(cg.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])
    }

    /// Читает готовую картинку обратно (Vision) и сверяет с исходным текстом
    static func verify(_ cg: CGImage, expected: String, done: @escaping (QRStatus) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let req = VNDetectBarcodesRequest()
            let h = VNImageRequestHandler(cgImage: cg, options: [:])
            try? h.perform([req])
            let results: [VNBarcodeObservation] = req.results ?? []
            func norm(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
            let want = norm(expected)
            var st: QRStatus = results.isEmpty ? .unreadable : .differs
            for r in results {
                guard let p = r.payloadStringValue else { continue }
                if norm(p) == want { st = .ok; break }
                // байты UTF-8 могли быть прочитаны как Latin-1
                if let d = p.data(using: .isoLatin1), let s2 = String(data: d, encoding: .utf8), norm(s2) == want { st = .ok; break }
            }
            DispatchQueue.main.async { done(st) }
        }
    }

    static func luminance(_ c: NSColor) -> Double {
        let x = c.usingColorSpace(.sRGB) ?? c
        func lin(_ v: CGFloat) -> Double { let d = Double(v); return d <= 0.03928 ? d / 12.92 : pow((d + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(x.redComponent) + 0.7152 * lin(x.greenComponent) + 0.0722 * lin(x.blueComponent)
    }
}

// MARK: Форматы содержимого

enum QRPayload {
    static let q = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: q) ?? s }

    /// Строка со схемой, кириллица и пробелы в пути и параметрах кодируются; адрес сайта остаётся как введён
    static func normURL(_ raw: String) -> String? {
        let s0 = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s0.isEmpty { return nil }
        var s = s0
        if s.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) == nil { s = "https://" + s }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.formUnion(.urlPathAllowed)
        allowed.formUnion(.urlFragmentAllowed)
        allowed.insert(charactersIn: "%#?&=:/@+")
        if let r = s.range(of: "://") {
            let head = String(s[..<r.upperBound])
            let rest = String(s[r.upperBound...])
            let hostEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
            let host = String(rest[..<hostEnd]).replacingOccurrences(of: " ", with: "")
            let tail = String(rest[hostEnd...]).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(rest[hostEnd...])
            return head + host + tail
        }
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func addParams(_ url: String, _ params: [(String, String)]) -> String {
        let items = params.filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !items.isEmpty else { return url }
        var base = url, frag = ""
        if let h = url.firstIndex(of: "#") { base = String(url[..<h]); frag = String(url[h...]) }
        var sep = base.contains("?") ? "&" : "?"
        if base.hasSuffix("?") || base.hasSuffix("&") { sep = "" }
        let qs = items.map { "\($0.0)=\(enc($0.1.trimmingCharacters(in: .whitespaces)))" }.joined(separator: "&")
        return base + sep + qs + frag
    }

    static func wifiEsc(_ s: String) -> String {
        var o = s.replacingOccurrences(of: "\\", with: "\\\\")
        for ch in [";", ",", ":", "\""] { o = o.replacingOccurrences(of: ch, with: "\\" + ch) }
        return o
    }

    static func vEsc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\r\n", with: "\\n").replacingOccurrences(of: "\n", with: "\\n")
    }

    /// «+7 (999) 123-45-67», «8 999…», «999…» → «+79991234567»; иностранные номера остаются с «+»
    static func phone(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        let plus = t.hasPrefix("+")
        let d = t.filter { $0.isNumber && $0.isASCII }
        guard d.count >= 5 else { return nil }
        if plus { return "+" + d }
        if d.count == 11 && (d.hasPrefix("8") || d.hasPrefix("7")) { return "+7" + d.dropFirst() }
        if d.count == 10 && d.hasPrefix("9") { return "+7" + d }
        return d
    }

    static func number(_ raw: String) -> Double? {
        Double(raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

// MARK: Модель

final class QROutput: ObservableObject {
    @Published var matrix: [[Bool]]?
    @Published var preview: NSImage?
    @Published var status: QRStatus = .none
    @Published var hint = ""
    @Published var summary = ""
    @Published var warnings: [String] = []
    @Published var info = ""
    @Published var payload = ""
}

final class QRModel: ObservableObject {
    static let shared = QRModel()
    let out = QROutput()
    private var gen = 0
    private var bag: [Any] = []
    private let geocoder = CLGeocoder()

    @Published var kind: QRKind = .url
    // текст
    @Published var text = ""
    // ссылка
    @Published var url = ""
    @Published var utm = false
    @Published var utmSource = ""
    @Published var utmMedium = ""
    @Published var utmCampaign = ""
    @Published var utmTerm = ""
    @Published var utmContent = ""
    // Wi-Fi
    @Published var ssid = ""
    @Published var wifiPass = ""
    @Published var wifiSec = 0
    @Published var wifiHidden = false
    // контакт
    @Published var cFirst = ""
    @Published var cMiddle = ""
    @Published var cLast = ""
    @Published var cOrg = ""
    @Published var cTitle = ""
    @Published var cPhone = ""
    @Published var cPhone2 = ""
    @Published var cEmail = ""
    @Published var cEmail2 = ""
    @Published var cSite = ""
    @Published var cStreet = ""
    @Published var cCity = ""
    @Published var cZip = ""
    @Published var cCountry = ""
    @Published var cNote = ""
    // почта
    @Published var mTo = ""
    @Published var mCc = ""
    @Published var mBcc = ""
    @Published var mSubject = ""
    @Published var mBody = ""
    // телефон
    @Published var pMode = 0
    @Published var pNumber = ""
    @Published var pText = ""
    // событие
    @Published var eTitle = ""
    @Published var ePlace = ""
    @Published var eStart = Date(timeIntervalSinceNow: 3600)
    @Published var eEnd = Date(timeIntervalSinceNow: 7200)
    @Published var eAllDay = false
    @Published var eDesc = ""
    @Published var eURL = ""
    // геоточка
    @Published var gLat = ""
    @Published var gLon = ""
    @Published var gAddr = ""
    @Published var gMode = 0
    @Published var gStatus = ""
    // оформление
    @Published var ecc: QRECC = .m
    @Published var fg = Color.black
    @Published var bg = Color.white
    @Published var margin = 4
    @Published var pixels = 1024
    @Published var logo: NSImage?
    @Published var logoPct = 18.0

    init() {
        let c = objectWillChange.debounce(for: .milliseconds(180), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.rebuild() }
        bag.append(c)
        DispatchQueue.main.async { [weak self] in self?.rebuild() }
    }

    var effectiveECC: QRECC {
        guard logo != nil else { return ecc }
        let need: QRECC = logoPct > 20 ? .h : .q
        return ecc.rawValue >= need.rawValue ? ecc : need
    }

    var style: QRStyle {
        QRStyle(shape: .square, margin: margin, fg: NSColor(fg).usingColorSpace(.sRGB) ?? .black, bg: NSColor(bg).usingColorSpace(.sRGB) ?? .white,
                logo: logo, logoPct: logoPct / 100)
    }

    // MARK: содержимое

    func payload() -> (String?, String) {
        switch kind {
        case .text:
            return text.isEmpty ? (nil, T("Введите текст")) : (text, "")
        case .url:
            guard var u = QRPayload.normURL(url) else { return (nil, T("Введите адрес ссылки")) }
            if utm {
                u = QRPayload.addParams(u, [("utm_source", utmSource), ("utm_medium", utmMedium), ("utm_campaign", utmCampaign),
                                            ("utm_term", utmTerm), ("utm_content", utmContent)])
            }
            return (u, "")
        case .wifi:
            if ssid.isEmpty { return (nil, T("Введите название сети")) }
            let t = ["WPA", "WEP", "nopass"][min(max(wifiSec, 0), 2)]
            var s = "WIFI:T:\(t);S:\(QRPayload.wifiEsc(ssid));"
            if wifiSec != 2 { s += "P:\(QRPayload.wifiEsc(wifiPass));" }
            if wifiHidden { s += "H:true;" }
            return (s + ";", "")
        case .contact:
            let phones = [cPhone, cPhone2].compactMap { QRPayload.phone($0) }
            let hasName = !(cFirst + cMiddle + cLast + cOrg).trimmingCharacters(in: .whitespaces).isEmpty
            if !hasName && phones.isEmpty && cEmail.isEmpty && cEmail2.isEmpty { return (nil, T("Заполните имя, телефон или почту")) }
            var l = ["BEGIN:VCARD", "VERSION:3.0"]
            let full = [cFirst, cMiddle, cLast].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            l.append("N:\(QRPayload.vEsc(cLast));\(QRPayload.vEsc(cFirst));\(QRPayload.vEsc(cMiddle));;")
            l.append("FN:\(QRPayload.vEsc(full.isEmpty ? cOrg : full))")
            if !cOrg.isEmpty { l.append("ORG:\(QRPayload.vEsc(cOrg))") }
            if !cTitle.isEmpty { l.append("TITLE:\(QRPayload.vEsc(cTitle))") }
            if let p = QRPayload.phone(cPhone) { l.append("TEL;TYPE=CELL:\(p)") }
            if let p = QRPayload.phone(cPhone2) { l.append("TEL;TYPE=WORK,VOICE:\(p)") }
            if !cEmail.isEmpty { l.append("EMAIL;TYPE=WORK:\(cEmail.trimmingCharacters(in: .whitespaces))") }
            if !cEmail2.isEmpty { l.append("EMAIL;TYPE=HOME:\(cEmail2.trimmingCharacters(in: .whitespaces))") }
            if !cSite.isEmpty { l.append("URL:\(QRPayload.normURL(cSite) ?? cSite)") }
            if !(cStreet + cCity + cZip + cCountry).isEmpty {
                l.append("ADR;TYPE=WORK:;;\(QRPayload.vEsc(cStreet));\(QRPayload.vEsc(cCity));;\(QRPayload.vEsc(cZip));\(QRPayload.vEsc(cCountry))")
            }
            if !cNote.isEmpty { l.append("NOTE:\(QRPayload.vEsc(cNote))") }
            l.append("END:VCARD")
            return (l.joined(separator: "\n"), "")
        case .mail:
            let to = mTo.trimmingCharacters(in: .whitespaces)
            if !to.contains("@") { return (nil, T("Введите адрес получателя")) }
            var params: [String] = []
            if !mCc.isEmpty { params.append("cc=" + QRPayload.enc(mCc.trimmingCharacters(in: .whitespaces))) }
            if !mBcc.isEmpty { params.append("bcc=" + QRPayload.enc(mBcc.trimmingCharacters(in: .whitespaces))) }
            if !mSubject.isEmpty { params.append("subject=" + QRPayload.enc(mSubject)) }
            if !mBody.isEmpty { params.append("body=" + QRPayload.enc(mBody)) }
            return ("mailto:" + to + (params.isEmpty ? "" : "?" + params.joined(separator: "&")), "")
        case .phone:
            guard let n = QRPayload.phone(pNumber) else { return (nil, T("Введите номер телефона")) }
            if pMode == 0 { return ("tel:" + n, "") }
            return ("sms:" + n + (pText.isEmpty ? "" : "?&body=" + QRPayload.enc(pText)), "")
        case .calendar:
            if eTitle.trimmingCharacters(in: .whitespaces).isEmpty { return (nil, T("Введите название события")) }
            if eEnd < eStart { return (nil, T("Окончание раньше начала")) }
            let utc = DateFormatter()
            utc.locale = Locale(identifier: "en_US_POSIX"); utc.timeZone = TimeZone(identifier: "UTC"); utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyyMMdd"
            var l = ["BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "SUMMARY:\(QRPayload.vEsc(eTitle))"]
            if eAllDay {
                let endDay = Calendar.current.date(byAdding: .day, value: 1, to: eEnd) ?? eEnd
                l.append("DTSTART;VALUE=DATE:\(day.string(from: eStart))")
                l.append("DTEND;VALUE=DATE:\(day.string(from: endDay))")
            } else {
                l.append("DTSTART:\(utc.string(from: eStart))")
                l.append("DTEND:\(utc.string(from: eEnd))")
            }
            if !ePlace.isEmpty { l.append("LOCATION:\(QRPayload.vEsc(ePlace))") }
            if !eDesc.isEmpty { l.append("DESCRIPTION:\(QRPayload.vEsc(eDesc))") }
            if !eURL.isEmpty { l.append("URL:\(QRPayload.normURL(eURL) ?? eURL)") }
            l.append(contentsOf: ["END:VEVENT", "END:VCALENDAR"])
            return (l.joined(separator: "\n"), "")
        case .geo:
            guard let la = QRPayload.number(gLat), let lo = QRPayload.number(gLon) else { return (nil, T("Введите широту и долготу или найдите адрес")) }
            if abs(la) > 90 || abs(lo) > 180 { return (nil, T("Координаты вне допустимых пределов")) }
            let a = String(format: "%.6f", la), b = String(format: "%.6f", lo)
            return (gMode == 0 ? "https://maps.google.com/?q=\(a),\(b)" : "geo:\(a),\(b)", "")
        }
    }

    func summary(_ p: String) -> String {
        switch kind {
        case .text: return T("Телефон покажет этот текст")
        case .url: return String(format: T("Телефон предложит открыть: %@"), URL(string: p)?.host ?? p)
        case .wifi: return String(format: T("Телефон предложит подключиться к сети «%@»"), ssid)
        case .contact:
            let n = [cFirst, cMiddle, cLast].filter { !$0.isEmpty }.joined(separator: " ")
            return String(format: T("Телефон предложит добавить контакт: %@"), n.isEmpty ? (cOrg.isEmpty ? cPhone : cOrg) : n)
        case .mail: return String(format: T("Телефон откроет новое письмо для: %@"), mTo)
        case .phone: return pMode == 0 ? String(format: T("Телефон предложит позвонить: %@"), QRPayload.phone(pNumber) ?? pNumber) : String(format: T("Телефон подготовит SMS для: %@"), QRPayload.phone(pNumber) ?? pNumber)
        case .calendar: return String(format: T("Телефон предложит добавить событие «%@»"), eTitle)
        case .geo: return T("Телефон предложит открыть точку на карте")
        }
    }

    // MARK: пересборка

    func rebuild() {
        gen += 1
        let g = gen
        let (p, hint) = payload()
        guard let text = p else {
            out.matrix = nil; out.preview = nil; out.status = .none; out.hint = hint
            out.summary = ""; out.warnings = []; out.info = ""; out.payload = ""
            return
        }
        guard let mx = QREngine.matrix(text, ecc: effectiveECC) else {
            out.matrix = nil; out.preview = nil; out.status = .tooLong
            out.hint = T("Слишком много данных для одного QR-кода: сократите текст или понизьте коррекцию ошибок")
            out.summary = ""; out.warnings = []; out.info = ""; out.payload = text
            return
        }
        out.payload = text
        out.hint = ""
        out.matrix = mx
        out.summary = summary(text)
        let st = style
        let n = mx.count
        let version = (n - 17) / 4
        let bytes = text.utf8.count
        let minCm = max(2.0, Double(n) * 0.04)
        out.info = String(format: T("Версия %d · %d×%d модулей · %d байт. Печатайте не меньше %@ см"), version, n, n, bytes, String(format: "%.0f", ceil(minCm)))

        var w: [String] = []
        let lf = QREngine.luminance(st.fg), lb = QREngine.luminance(st.bg)
        if lf > lb { w.append(T("Светлый код на тёмном фоне читается не всеми сканерами")) }
        let ratio = (max(lf, lb) + 0.05) / (min(lf, lb) + 0.05)
        if ratio < 3 { w.append(T("Низкий контраст: код может не читаться")) }
        if margin < 4 { w.append(T("Поля меньше 4 модулей: часть сканеров не прочтёт код")) }
        if logo != nil && effectiveECC != ecc { w.append(String(format: T("Из-за логотипа коррекция ошибок повышена до %@"), effectiveECC.letter)) }
        if logo != nil && logoPct > 25 { w.append(T("Логотип больше четверти кода: чтение ненадёжно")) }
        if version >= 10 { w.append(T("Плотный код: печатайте крупнее и без лишних украшений")) }
        out.warnings = w

        let pxScale = max(8, 600 / (n + 2 * margin))
        guard let cg = QREngine.image(matrix: mx, style: st, pixels: pxScale * (n + 2 * margin)) else { return }
        out.preview = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        out.status = .checking
        QREngine.verify(cg, expected: text) { [weak self] s in
            guard let self = self, self.gen == g else { return }
            self.out.status = s
        }
    }

    // MARK: вывод

    func pickLogo() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        p.message = T("Выберите логотип для центра кода")
        if p.runModal() == .OK, let u = p.url, let img = NSImage(contentsOf: u) { logo = img }
    }

    enum Format { case png, svg, pdf }

    func data(_ f: Format) -> Data? {
        guard let mx = out.matrix else { return nil }
        switch f {
        case .png: return QREngine.png(matrix: mx, style: style, pixels: pixels)
        case .svg: return QREngine.svg(matrix: mx, style: style, pixels: pixels).data(using: .utf8)
        case .pdf: return QREngine.pdf(matrix: mx, style: style)
        }
    }

    func save(_ f: Format) {
        guard let d = data(f) else { return }
        let sp = NSSavePanel()
        switch f {
        case .png: sp.allowedContentTypes = [.png]; sp.nameFieldStringValue = "QR.png"
        case .svg: sp.allowedContentTypes = [.svg]; sp.nameFieldStringValue = "QR.svg"
        case .pdf: sp.allowedContentTypes = [.pdf]; sp.nameFieldStringValue = "QR.pdf"
        }
        if sp.runModal() == .OK, let u = sp.url { try? d.write(to: u) }
    }

    func copyImage() {
        guard let d = data(.png), let img = NSImage(data: d) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
    }

    func dragProvider() -> NSItemProvider {
        guard let d = data(.png) else { return NSItemProvider() }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("QR.png")
        try? d.write(to: u)
        return NSItemProvider(contentsOf: u) ?? NSItemProvider()
    }

    func findAddress() {
        let a = gAddr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return }
        gStatus = T("Ищу…")
        geocoder.geocodeAddressString(a) { [weak self] marks, err in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let c = marks?.first?.location?.coordinate {
                    self.gLat = String(format: "%.6f", c.latitude)
                    self.gLon = String(format: "%.6f", c.longitude)
                    self.gStatus = marks?.first?.name ?? ""
                } else {
                    self.gStatus = T("Адрес не найден")
                }
            }
        }
    }
}

// MARK: Интерфейс

struct QRPanel: View {
    @ObservedObject var m: QRModel
    @ObservedObject var out: QROutput

    init(model: QRModel) {
        _m = ObservedObject(wrappedValue: model)
        _out = ObservedObject(wrappedValue: model.out)
    }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "qrcode", title: T("QR-коды"),
                           subtitle: T("Код из текста, ссылки, Wi-Fi, контакта, письма, события и точки на карте: с проверкой чтением, сохранением в PNG, SVG и PDF"))
            HStack(alignment: .top, spacing: 8) {
                sidebar.frame(width: 150)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        form
                        Divider()
                        look
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .mZone()
                result.frame(width: 330)
            }
            MButtonPanel(status: out.summary) {
                mPanelButton(T("Сохранить PNG")) { m.save(.png) }.disabled(out.matrix == nil)
                mPanelButton(T("Сохранить SVG")) { m.save(.svg) }.disabled(out.matrix == nil)
                mPanelButton(T("Сохранить PDF")) { m.save(.pdf) }.disabled(out.matrix == nil)
                mPanelButton(T("Копировать")) { m.copyImage() }.disabled(out.matrix == nil)
            }
        }
        .padding(10)
        .frame(minWidth: 960, minHeight: 640)
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: категории

    private var sidebar: some View {
        VStack(spacing: 2) {
            ForEach(QRKind.allCases) { k in
                let on = m.kind == k
                Button { m.kind = k } label: {
                    HStack(spacing: 8) {
                        Image(systemName: k.symbol).frame(width: 18)
                        Text(k.title).font(.system(size: 12.5, weight: on ? .semibold : .regular)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(on ? .primary : .secondary)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(Group {
                        if on {
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(LinearGradient(colors: [MTheme.raisedTop, MTheme.raisedBottom], startPoint: .top, endPoint: .bottom))
                                .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75))
                                .shadow(color: MTheme.shadow, radius: 1, x: 0, y: 0.8)
                        }
                    })
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .mHover(6.5)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxHeight: .infinity, alignment: .top)
        .mZone()
    }

    // MARK: форма

    private func lab<V: View>(_ t: String, @ViewBuilder _ c: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(T(t)).font(.caption).foregroundColor(.secondary)
            c()
        }
    }

    private func field(_ t: String, _ b: Binding<String>, _ ph: String = "") -> some View {
        lab(t) { TextField(ph, text: b) }
    }

    private func area(_ t: String, _ b: Binding<String>, _ h: CGFloat = 90) -> some View {
        lab(t) {
            TextEditor(text: b)
                .font(.system(size: 13))
                .frame(height: h)
                .mInset()
        }
    }

    @ViewBuilder private var form: some View {
        switch m.kind {
        case .text:
            area("Текст", $m.text, 170)
        case .url:
            field("Адрес", $m.url, "example.com/page")
            Toggle(T("Добавить метки UTM для аналитики"), isOn: $m.utm)
            if m.utm {
                HStack(spacing: 8) {
                    field("Источник (utm_source)", $m.utmSource, "telegram")
                    field("Канал (utm_medium)", $m.utmMedium, "qr")
                }
                HStack(spacing: 8) {
                    field("Кампания (utm_campaign)", $m.utmCampaign, "spring_sale")
                    field("Слово (utm_term)", $m.utmTerm)
                }
                field("Вариант (utm_content)", $m.utmContent)
            }
            Text(T("Код со ссылкой статический: после печати адрес уже не поменять. Чем короче адрес, тем проще и надёжнее код."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        case .wifi:
            field("Название сети", $m.ssid)
            lab("Защита") {
                Picker("", selection: $m.wifiSec) {
                    Text("WPA / WPA2 / WPA3").tag(0)
                    Text("WEP").tag(1)
                    Text(T("Без пароля")).tag(2)
                }.labelsHidden().pickerStyle(.segmented)
            }
            if m.wifiSec != 2 { field("Пароль", $m.wifiPass) }
            Toggle(T("Скрытая сеть"), isOn: $m.wifiHidden)
        case .contact:
            HStack(spacing: 8) { field("Имя", $m.cFirst); field("Отчество", $m.cMiddle); field("Фамилия", $m.cLast) }
            HStack(spacing: 8) { field("Компания", $m.cOrg); field("Должность", $m.cTitle) }
            HStack(spacing: 8) { field("Телефон мобильный", $m.cPhone, "+7 999 123-45-67"); field("Телефон рабочий", $m.cPhone2) }
            HStack(spacing: 8) { field("Почта рабочая", $m.cEmail); field("Почта личная", $m.cEmail2) }
            field("Сайт", $m.cSite)
            HStack(spacing: 8) { field("Улица, дом", $m.cStreet); field("Город", $m.cCity) }
            HStack(spacing: 8) { field("Индекс", $m.cZip); field("Страна", $m.cCountry) }
            area("Заметка", $m.cNote, 52)
            Text(T("Чем больше полей, тем плотнее код. Фото в код не кладут: вместо него можно поставить логотип в центр."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        case .mail:
            field("Кому", $m.mTo, "name@example.com")
            HStack(spacing: 8) { field("Копия", $m.mCc); field("Скрытая копия", $m.mBcc) }
            field("Тема", $m.mSubject)
            area("Текст письма", $m.mBody, 110)
        case .phone:
            lab("Действие") {
                Picker("", selection: $m.pMode) {
                    Text(T("Позвонить")).tag(0)
                    Text(T("Отправить SMS")).tag(1)
                }.labelsHidden().pickerStyle(.segmented)
            }
            field("Номер", $m.pNumber, "+7 999 123-45-67")
            if m.pMode == 1 { area("Текст сообщения", $m.pText, 90) }
            Text(T("Номер приводится к международному виду: 8 999… и 999… превращаются в +7 999…"))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        case .calendar:
            field("Название", $m.eTitle)
            field("Место", $m.ePlace)
            Toggle(T("Весь день"), isOn: $m.eAllDay)
            HStack(spacing: 8) {
                lab("Начало") { DatePicker("", selection: $m.eStart, displayedComponents: m.eAllDay ? [.date] : [.date, .hourAndMinute]).labelsHidden() }
                lab("Конец") { DatePicker("", selection: $m.eEnd, displayedComponents: m.eAllDay ? [.date] : [.date, .hourAndMinute]).labelsHidden() }
            }
            field("Ссылка", $m.eURL)
            area("Описание", $m.eDesc, 70)
            Text(T("Время записывается в UTC, поэтому на телефонах в других часовых поясах событие встанет в правильное время."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        case .geo:
            lab("Адрес") {
                HStack(spacing: 6) {
                    TextField("", text: $m.gAddr).onSubmit { m.findAddress() }
                    Button(T("Найти")) { m.findAddress() }
                }
            }
            if !m.gStatus.isEmpty { Text(m.gStatus).font(.caption).foregroundColor(.secondary) }
            HStack(spacing: 8) { field("Широта", $m.gLat, "55.751244"); field("Долгота", $m.gLon, "37.618423") }
            lab("Вид записи") {
                Picker("", selection: $m.gMode) {
                    Text(T("Ссылка на карты")).tag(0)
                    Text("geo:").tag(1)
                }.labelsHidden().pickerStyle(.segmented)
            }
            Text(T("Ссылка на карты открывается везде. Запись geo: сразу открывает приложение карт, но не все сканеры её понимают."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: оформление

    private var look: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("Оформление")).font(.system(size: 12, weight: .semibold))
            HStack(spacing: 16) {
                HStack(spacing: 6) { Text(T("Код")).font(.caption).foregroundColor(.secondary); ColorPicker("", selection: $m.fg).labelsHidden() }
                HStack(spacing: 6) { Text(T("Фон")).font(.caption).foregroundColor(.secondary); ColorPicker("", selection: $m.bg).labelsHidden() }
                Button(T("Чёрный на белом")) { m.fg = .black; m.bg = .white }
            }
            HStack(spacing: 16) {
                lab("Коррекция ошибок") {
                    Picker("", selection: $m.ecc) {
                        ForEach(QRECC.allCases, id: \.rawValue) { Text($0.label).tag($0) }
                    }.labelsHidden().frame(width: 110)
                }
                lab("Поля, модулей") {
                    Stepper(value: $m.margin, in: 0...10) { Text("\(m.margin)").mNum(12) }
                }
                lab("Размер, px") {
                    Picker("", selection: $m.pixels) {
                        ForEach([256, 512, 1024, 2048, 4096], id: \.self) { Text("\($0)").tag($0) }
                    }.labelsHidden().frame(width: 90)
                }
            }
            lab("Логотип в центре") {
                HStack(spacing: 8) {
                    if let l = m.logo {
                        Image(nsImage: l).resizable().scaledToFit().frame(width: 28, height: 28)
                        Slider(value: $m.logoPct, in: 10...25).frame(width: 120)
                        Text("\(Int(m.logoPct)) %").mNum(11)
                        Button(T("Убрать")) { m.logo = nil }
                    }
                    Button(m.logo == nil ? T("Выбрать картинку…") : T("Заменить…")) { m.pickLogo() }
                }
            }
        }
    }

    // MARK: результат

    private var result: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white)
                if let img = out.preview {
                    Image(nsImage: img).resizable().interpolation(.none).aspectRatio(1, contentMode: .fit).padding(4)
                        .onDrag { m.dragProvider() }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "qrcode").font(.system(size: 40)).foregroundColor(.gray.opacity(0.5))
                        Text(out.hint.isEmpty ? T("Заполните поля слева") : out.hint)
                            .font(.caption).foregroundColor(.gray).multilineTextAlignment(.center).padding(.horizontal, 16)
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MTheme.hairline, lineWidth: 0.75))

            statusLine

            if !out.info.isEmpty {
                Text(out.info).font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(out.warnings, id: \.self) { w in
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange).font(.caption)
                    Text(w).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .mZone()
    }

    @ViewBuilder private var statusLine: some View {
        switch out.status {
        case .ok:
            Label(T("Проверено: код читается верно"), systemImage: "checkmark.seal.fill").font(.caption).foregroundColor(.green)
        case .checking:
            Label(T("Проверяю чтением…"), systemImage: "eye").font(.caption).foregroundColor(.secondary)
        case .differs:
            Label(T("Код читается, но текст отличается от исходного"), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.orange)
        case .unreadable:
            Label(T("Код не прочитался: измените цвета, поля или логотип"), systemImage: "xmark.octagon.fill").font(.caption).foregroundColor(.red)
        case .tooLong:
            Label(T("Слишком много данных"), systemImage: "xmark.octagon.fill").font(.caption).foregroundColor(.red)
        case .none:
            EmptyView()
        }
    }
}

struct QRWindowRoot: View {
    @ObservedObject var store: Store
    var body: some View { QRPanel(model: QRModel.shared).id(store.language) }
}

final class QRWindowController: NSObject, NSWindowDelegate {
    static let shared = QRWindowController()
    private var window: NSWindow?

    func show(store: Store) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = T("QR-коды")
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 960, height: 640)
            w.contentView = NSHostingView(rootView: QRWindowRoot(store: store).mToolStyle())
            w.delegate = self
            if !w.setFrameUsingName("QRWindow") { w.center() }
            w.setFrameAutosaveName("QRWindow")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    @objc private func languageChanged() { window?.title = T("QR-коды") }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let w = window
        window = nil
        unloadClosedWindow(w)
    }
}
