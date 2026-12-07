// Рисует три иконки и собирает AppIcon.iconset («Пуск»: четыре плитки) и MontageIcon.iconset («Монтаж»: рамка кадра, «воспроизвести» и ножницы)
// Использование: make_icon <папка-вывода>
import Cocoa

func renderStart(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: k, y: k)

    // белая плашка
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(white: 0.93, alpha: 1),
                        NSColor(white: 1.0, alpha: 1)])!
        .draw(in: body, angle: 90)

    // четыре плитки «Пуск» с синим градиентом
    let tile: CGFloat = 218, gap: CGFloat = 24
    let total = tile * 2 + gap
    let x0 = (1024 - total) / 2, y0 = (1024 - total) / 2
    for i in 0..<2 {
        for j in 0..<2 {
            let r = NSRect(x: x0 + CGFloat(i) * (tile + gap), y: y0 + CGFloat(j) * (tile + gap),
                           width: tile, height: tile)
            let path = NSBezierPath(roundedRect: r, xRadius: 16, yRadius: 16)
            NSGradient(colors: [NSColor(red: 0.00, green: 0.47, blue: 0.83, alpha: 1),
                                NSColor(red: 0.30, green: 0.76, blue: 1.00, alpha: 1)])!
                .draw(in: path, angle: 90)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}


/// Иконка «Монтажа»: белая плашка, синий контурный значок — рамка кадра, «воспроизвести» и ножницы
func renderMontage(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: k, y: k)

    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(white: 0.93, alpha: 1), NSColor(white: 1.0, alpha: 1)])!.draw(in: body, angle: 90)

    // контурный значок: рамка кадра с разрывом справа внизу, «воспроизвести» и ножницы; всё линией одной толщины с синим градиентом
    let cg = NSGraphicsContext.current!.cgContext
    let path = CGMutablePath()
    let r: CGFloat = 105
    // рамка: от низа слева вокруг и вниз по правой стороне
    path.move(to: CGPoint(x: 410, y: 330))
    path.addLine(to: CGPoint(x: 220 + r, y: 330))
    path.addArc(tangent1End: CGPoint(x: 220, y: 330), tangent2End: CGPoint(x: 220, y: 330 + r), radius: r)
    path.addLine(to: CGPoint(x: 220, y: 800 - r))
    path.addArc(tangent1End: CGPoint(x: 220, y: 800), tangent2End: CGPoint(x: 220 + r, y: 800), radius: r)
    path.addLine(to: CGPoint(x: 800 - r, y: 800))
    path.addArc(tangent1End: CGPoint(x: 800, y: 800), tangent2End: CGPoint(x: 800, y: 800 - r), radius: r)
    path.addLine(to: CGPoint(x: 800, y: 590))
    // «воспроизвести»
    path.move(to: CGPoint(x: 455, y: 655)); path.addLine(to: CGPoint(x: 455, y: 480))
    path.addLine(to: CGPoint(x: 610, y: 567)); path.closeSubpath()
    // ножницы: два лезвия крест-накрест и два кольца
    path.move(to: CGPoint(x: 510, y: 405)); path.addLine(to: CGPoint(x: 744, y: 320))
    path.move(to: CGPoint(x: 510, y: 265)); path.addLine(to: CGPoint(x: 745, y: 411))
    path.addEllipse(in: CGRect(x: 742, y: 252, width: 96, height: 96))
    path.addEllipse(in: CGRect(x: 742, y: 392, width: 96, height: 96))

    cg.saveGState()
    cg.setLineWidth(46); cg.setLineCap(.round); cg.setLineJoin(.round)
    cg.addPath(path)
    cg.replacePathWithStrokedPath()
    cg.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [CGColor(red: 0.00, green: 0.47, blue: 0.83, alpha: 1),
                                   CGColor(red: 0.30, green: 0.76, blue: 1.00, alpha: 1)] as CFArray,
                          locations: [0, 1])!
    cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 240), end: CGPoint(x: 0, y: 830), options: [])
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// Иконка «Рисунка»: белая плашка, тёплый контурный значок — карандаш и волнистая линия
func renderDrawing(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: k, y: k)

    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(white: 0.93, alpha: 1), NSColor(white: 1.0, alpha: 1)])!.draw(in: body, angle: 90)

    let cg = NSGraphicsContext.current!.cgContext
    let path = CGMutablePath()
    // карандаш: остриё внизу слева, ластик вверху справа
    let d = CGPoint(x: 0.7071, y: 0.7071), n = CGPoint(x: -0.7071, y: 0.7071)
    func pt(_ base: CGPoint, _ along: CGFloat, _ side: CGFloat) -> CGPoint {
        CGPoint(x: base.x + d.x * along + n.x * side, y: base.y + d.y * along + n.y * side)
    }
    let tip = CGPoint(x: 290, y: 330)
    path.move(to: tip)
    path.addLine(to: pt(tip, 120, 68))
    path.addLine(to: pt(tip, 560, 68))
    path.addLine(to: pt(tip, 560, -68))
    path.addLine(to: pt(tip, 120, -68))
    path.closeSubpath()
    path.move(to: pt(tip, 120, 68)); path.addLine(to: pt(tip, 120, -68))
    path.move(to: pt(tip, 470, 68)); path.addLine(to: pt(tip, 470, -68))
    // волнистая линия под карандашом
    path.move(to: CGPoint(x: 450, y: 255))
    path.addCurve(to: CGPoint(x: 625, y: 255), control1: CGPoint(x: 495, y: 345), control2: CGPoint(x: 580, y: 165))
    path.addCurve(to: CGPoint(x: 800, y: 255), control1: CGPoint(x: 670, y: 345), control2: CGPoint(x: 755, y: 165))

    cg.saveGState()
    cg.setLineWidth(46); cg.setLineCap(.round); cg.setLineJoin(.round)
    cg.addPath(path)
    cg.replacePathWithStrokedPath()
    cg.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [CGColor(red: 0.93, green: 0.22, blue: 0.40, alpha: 1),
                                   CGColor(red: 1.00, green: 0.72, blue: 0.22, alpha: 1)] as CFArray,
                          locations: [0, 1])!
    cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 200), end: CGPoint(x: 0, y: 830), options: [])
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// Иконка «Загрузки и конвертации»: белая плашка, зелёно-синий значок — стрелка вниз в лоток
func renderConvert(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: k, y: k)

    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(white: 0.93, alpha: 1), NSColor(white: 1.0, alpha: 1)])!.draw(in: body, angle: 90)

    let cg = NSGraphicsContext.current!.cgContext
    let path = CGMutablePath()
    // стрелка вниз
    path.move(to: CGPoint(x: 512, y: 800)); path.addLine(to: CGPoint(x: 512, y: 440))
    path.move(to: CGPoint(x: 350, y: 600)); path.addLine(to: CGPoint(x: 512, y: 440)); path.addLine(to: CGPoint(x: 674, y: 600))
    // лоток
    path.move(to: CGPoint(x: 270, y: 380)); path.addLine(to: CGPoint(x: 270, y: 270))
    path.addLine(to: CGPoint(x: 754, y: 270)); path.addLine(to: CGPoint(x: 754, y: 380))

    cg.saveGState()
    cg.setLineWidth(46); cg.setLineCap(.round); cg.setLineJoin(.round)
    cg.addPath(path)
    cg.replacePathWithStrokedPath()
    cg.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [CGColor(red: 0.10, green: 0.68, blue: 0.42, alpha: 1),
                                   CGColor(red: 0.00, green: 0.55, blue: 0.90, alpha: 1)] as CFArray,
                          locations: [0, 1])!
    cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 250), end: CGPoint(x: 0, y: 830), options: [])
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let files: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)]
for (folder, draw) in [("AppIcon.iconset", renderStart), ("MontageIcon.iconset", renderMontage), ("DrawingIcon.iconset", renderDrawing), ("ConvertIcon.iconset", renderConvert)] {
    let set = out.appendingPathComponent(folder)
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for (name, px) in files {
        try draw(px).write(to: set.appendingPathComponent(name + ".png"))
    }
}
