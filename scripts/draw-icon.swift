import AppKit
import CoreGraphics
import Foundation

// Render each icon at its native pixel size so the check stays sharp in Finder.
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        func rounded(_ box: CGRect, _ radius: CGFloat, _ fill: CGColor) {
            context.setFillColor(fill); context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)); context.fillPath()
        }
        let box = CGRect(x: 91,y: 83,width: 842,height: 850)
        rounded(box, 180, color(0.22,0.26,0.21))
        context.saveGState()
        context.translateBy(x: 515, y: 502); context.rotate(by: -0.10)
        rounded(CGRect(x: -266,y: -286,width: 536,height: 558), 38, color(0.65,0.69,0.52))
        context.restoreGState()
        let sheet = CGRect(x: 239,y: 252,width: 535,height: 552)
        rounded(sheet, 36, color(0.96,0.90,0.66))
        context.saveGState()
        context.addPath(CGPath(roundedRect: sheet, cornerWidth: 36, cornerHeight: 36, transform: nil)); context.clip()
        context.setFillColor(color(0.88,0.80,0.52)); context.fill(CGRect(x: 239,y: 704,width: 535,height: 100))
        context.restoreGState()
        context.setStrokeColor(color(0.23,0.27,0.21)); context.setLineWidth(39); context.setLineCap(.round); context.setLineJoin(.round)
        context.move(to: CGPoint(x: 359,y: 478)); context.addLine(to: CGPoint(x: 461,y: 387)); context.addLine(to: CGPoint(x: 651,y: 599)); context.strokePath()
        let image = NSBitmapImageRep(cgImage: context.makeImage()!)
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}

