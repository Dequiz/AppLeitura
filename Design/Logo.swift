// Execute "swift Design/Logo.swift" na raiz do projeto para gerar os dois tamanhos.
import AppKit

func draw(_ size: Int, _ path: String) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(size))
    c.scaleBy(x: CGFloat(size)/1024, y: -CGFloat(size)/1024)
    func color(_ n: Int) -> CGColor {
        CGColor(colorSpace: space, components: [CGFloat(n >> 16)/255, CGFloat(n >> 8 & 255)/255, CGFloat(n & 255)/255, 1])!
    }
    let bg = CGGradient(colorsSpace: space, colors: [color(0x136965), color(0x062D38)] as CFArray, locations: nil)!
    c.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 930, y: 1024), options: [.drawsAfterEndLocation])
    c.setFillColor(color(0xFF936B))
    c.fillEllipse(in: CGRect(x: 388, y: 191, width: 248, height: 248))
    for right in [false, true] {
        c.saveGState()
        if right { c.translateBy(x: 1024, y: 0); c.scaleBy(x: -1, y: 1) }
        c.setFillColor(color(right ? 0xFFD9AE : 0xFFF4DC))
        c.move(to: CGPoint(x: 215, y: 334))
        c.addCurve(to: CGPoint(x: 494, y: 516), control1: CGPoint(x: 338, y: 342), control2: CGPoint(x: 451, y: 417))
        c.addLine(to: CGPoint(x: 494, y: 713))
        c.addCurve(to: CGPoint(x: 230, y: 571), control1: CGPoint(x: 417, y: 616), control2: CGPoint(x: 336, y: 579))
        c.addQuadCurve(to: CGPoint(x: 200, y: 540), control: CGPoint(x: 200, y: 569))
        c.addLine(to: CGPoint(x: 200, y: 349))
        c.addQuadCurve(to: CGPoint(x: 215, y: 334), control: CGPoint(x: 200, y: 332))
        c.fillPath()
        c.setLineCap(.round)
        c.setLineWidth(42)
        c.setStrokeColor(color(0x70D3BB))
        c.move(to: CGPoint(x: 182, y: 633))
        c.addCurve(to: CGPoint(x: 486, y: 796), control1: CGPoint(x: 306, y: 647), control2: CGPoint(x: 400, y: 695))
        c.strokePath()
        c.restoreGState()
    }
    let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: "AppLeitura/Assets.xcassets/" + path))
}
try draw(1024, "AppIcon.appiconset/Icon.png")
try draw(384, "LeituraMark.imageset/Mark.png")
