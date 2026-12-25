// Заготовки разметки PresentationML. Порядок элементов — строго по схеме, иначе PowerPoint предложит «восстановить» файл.
import Foundation

enum Snip {
    static let ns = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    static let treeHead = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"

    static let slide = "<p:sld \(ns)><p:cSld><p:spTree>\(treeHead)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>"

    static let notes = "<p:notes \(ns)><p:cSld><p:spTree>\(treeHead)<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Slide Image Placeholder 1\"/><p:cNvSpPr><a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"sldImg\"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp><p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Notes Placeholder 2\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"body\" idx=\"1\"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p/></p:txBody></p:sp></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>"

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func placeholder(id: Int, name: String, ph: XNode) -> XNode {
        let n = XNode.make("<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(esc(name))\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr/></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang=\"ru-RU\"/></a:p></p:txBody></p:sp>")
        ph["hasCustomPrompt"] = nil
        ph.kids = []
        n.at("nvSpPr/nvPr")!.kids = [ph]
        return n
    }

    static func xfrm(_ f: Frame, tag: String = "a:xfrm") -> String {
        "<\(tag)\(f.attrs)><a:off x=\"\(emu(f.x))\" y=\"\(emu(f.y))\"/><a:ext cx=\"\(emu(f.w))\" cy=\"\(emu(f.h))\"/></\(tag)>"
    }

    static func shape(id: Int, name: String, prst: String, _ f: Frame) -> XNode {
        XNode.make("<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(esc(name))\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(xfrm(f))<a:prstGeom prst=\"\(prst)\"><a:avLst/></a:prstGeom></p:spPr><p:style><a:lnRef idx=\"2\"><a:schemeClr val=\"accent1\"><a:shade val=\"50000\"/></a:schemeClr></a:lnRef><a:fillRef idx=\"1\"><a:schemeClr val=\"accent1\"/></a:fillRef><a:effectRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:effectRef><a:fontRef idx=\"minor\"><a:schemeClr val=\"lt1\"/></a:fontRef></p:style><p:txBody><a:bodyPr rtlCol=\"0\" anchor=\"ctr\"/><a:lstStyle/><a:p><a:pPr algn=\"ctr\"/><a:endParaRPr lang=\"ru-RU\"/></a:p></p:txBody></p:sp>")
    }

    static func line(id: Int, name: String, arrow: Bool, _ f: Frame) -> XNode {
        XNode.make("<p:cxnSp><p:nvCxnSpPr><p:cNvPr id=\"\(id)\" name=\"\(esc(name))\"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr>\(xfrm(f))<a:prstGeom prst=\"\(arrow ? "straightConnector1" : "line")\"><a:avLst/></a:prstGeom><a:ln w=\"19050\">\(arrow ? "<a:tailEnd type=\"triangle\"/>" : "")</a:ln></p:spPr><p:style><a:lnRef idx=\"1\"><a:schemeClr val=\"accent1\"/></a:lnRef><a:fillRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:fillRef><a:effectRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:effectRef><a:fontRef idx=\"minor\"><a:schemeClr val=\"tx1\"/></a:fontRef></p:style></p:cxnSp>")
    }

    static func textBox(id: Int, name: String, wrap: Bool, _ f: Frame) -> XNode {
        XNode.make("<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(esc(name))\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr>\(xfrm(f))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap=\"\(wrap ? "square" : "none")\" rtlCol=\"0\"><a:spAutoFit/></a:bodyPr><a:lstStyle/><a:p><a:endParaRPr lang=\"ru-RU\"/></a:p></p:txBody></p:sp>")
    }

    static func picture(id: Int, name: String, rid: String, _ f: Frame) -> XNode {
        XNode.make("<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"\(esc(name))\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\(rid)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(xfrm(f))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>")
    }

    static func video(id: Int, name: String, video: String, media: String, poster: String, _ f: Frame) -> XNode {
        XNode.make("<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"><a:hlinkClick r:id=\"\" action=\"ppaction://media\"/></p:cNvPr><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr><a:videoFile r:link=\"\(video)\"/><p:extLst><p:ext uri=\"{DAA4B4D4-6D71-4841-9C94-3DE7FCFB9230}\"><p14:media xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" r:embed=\"\(media)\"/></p:ext></p:extLst></p:nvPr></p:nvPicPr><p:blipFill><a:blip r:embed=\"\(poster)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(xfrm(f))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>")
    }
    static let timing = "<p:timing><p:tnLst><p:par><p:cTn id=\"1\" dur=\"indefinite\" restart=\"never\" nodeType=\"tmRoot\"><p:childTnLst/></p:cTn></p:par></p:tnLst></p:timing>"
    static func videoNode(id: Int, shape: Int) -> String {
        "<p:video><p:cMediaNode vol=\"80000\"><p:cTn id=\"\(id)\" fill=\"hold\" display=\"0\"><p:stCondLst><p:cond delay=\"indefinite\"/></p:stCondLst></p:cTn><p:tgtEl><p:spTgt spid=\"\(shape)\"/></p:tgtEl></p:cMediaNode></p:video>"
    }

    static func table(id: Int, name: String, rows: Int, cols: Int, _ f: Frame) -> XNode {
        let cw = emu(f.w) / cols, rh = emu(f.h) / rows
        let cell = "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang=\"ru-RU\"/></a:p></a:txBody><a:tcPr/></a:tc>"
        let row = "<a:tr h=\"\(rh)\">" + String(repeating: cell, count: cols) + "</a:tr>"
        let grid = String(repeating: "<a:gridCol w=\"\(cw)\"/>", count: cols)
        return XNode.make("<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"\(id)\" name=\"\(esc(name))\"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp=\"1\"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>\(xfrm(f, tag: "p:xfrm"))<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\"><a:tbl><a:tblPr firstRow=\"1\" bandRow=\"1\"><a:tableStyleId>{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}</a:tableStyleId></a:tblPr><a:tblGrid>\(grid)</a:tblGrid>" + String(repeating: row, count: rows) + "</a:tbl></a:graphicData></a:graphic></p:graphicFrame>")
    }

    static func solid(_ c: ColorSpec) -> XNode { XNode("a:solidFill", [], [c.node]) }
}

func emu(_ v: Double) -> Int { Int((v * 12700).rounded()) }

/// Положение объекта на слайде в пунктах
struct Frame: Equatable {
    var x = 0.0, y = 0.0, w = 0.0, h = 0.0, rot = 0.0
    var flipH = false, flipV = false
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    var center: CGPoint { CGPoint(x: x + w / 2, y: y + h / 2) }

    init(x: Double, y: Double, w: Double, h: Double, rot: Double = 0, flipH: Bool = false, flipV: Bool = false) {
        self.x = x; self.y = y; self.w = w; self.h = h; self.rot = rot; self.flipH = flipH; self.flipV = flipV
    }
    init?(_ n: XNode?) {
        guard let n = n, let o = n.first("off"), let e = n.first("ext") else { return nil }
        self.init(x: (o.dbl("x") ?? 0) / 12700, y: (o.dbl("y") ?? 0) / 12700, w: (e.dbl("cx") ?? 0) / 12700, h: (e.dbl("cy") ?? 0) / 12700,
                  rot: (n.dbl("rot") ?? 0) / 60000, flipH: n.flag("flipH") ?? false, flipV: n.flag("flipV") ?? false)
    }
    var attrs: String {
        var r = rot.truncatingRemainder(dividingBy: 360)
        if r < 0 { r += 360 }
        return (r != 0 ? " rot=\"\(Int((r * 60000).rounded()))\"" : "") + (flipH ? " flipH=\"1\"" : "") + (flipV ? " flipV=\"1\"" : "")
    }
    /// Поворот и отражение вокруг центра
    func transform(flip: Bool) -> CGAffineTransform {
        var t = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: rot * .pi / 180)
        if flip { t = t.scaledBy(x: flipH ? -1 : 1, y: flipV ? -1 : 1) }
        return t.translatedBy(x: -center.x, y: -center.y)
    }
}

/// Цвет, который пользователь выбрал: из темы (меняется вместе с ней) или точный
enum ColorSpec: Equatable {
    case theme(String, mod: Int, off: Int)
    case rgb(String)
    var node: XNode {
        switch self {
        case .rgb(let h): return XNode("a:srgbClr", [(k: "val", v: h)])
        case .theme(let n, let mod, let off):
            let c = XNode("a:schemeClr", [(k: "val", v: n)])
            if mod != 100 { c.kids.append(XNode("a:lumMod", [(k: "val", v: String(mod * 1000))])) }
            if off != 0 { c.kids.append(XNode("a:lumOff", [(k: "val", v: String(off * 1000))])) }
            return c
        }
    }
}
