import AppKit
import CoreGraphics
import Foundation

// swift scripts/draw-icon.swift build/Stickits.iconset
// iconutil -c icns build/Stickits.iconset -o Stickits/Stickits.icns
private func pigment(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

private func wash(_ context: CGContext, in path: CGPath, from: CGPoint, to: CGPoint, colors: [UInt32]) {
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors.map { pigment($0) } as CFArray, locations: nil)!
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient, start: from, end: to,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

private func render(pixels: Int) -> NSBitmapImageRep {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 256
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func fill(_ path: CGPath, _ color: CGColor) {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }

    let pad = CGPath(roundedRect: CGRect(x: 21, y: 20, width: 214, height: 214),
                     cornerWidth: 45, cornerHeight: 45, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -3 * scale), blur: 5 * scale,
                      color: pigment(0x33220D, alpha: 0.26))
    fill(pad, pigment(0xDC951D))
    context.restoreGState()
    wash(context, in: pad, from: point(118, 120), to: point(149, 235),
         colors: [0xFFD65E, 0xFFCE48, 0xEDAD26])

    // The lifted page exposes the yellow pad along its lower and right edges.
    let page = CGMutablePath()
    page.move(to: point(65, 20))
    page.addLine(to: point(191, 20))
    page.addQuadCurve(to: point(235, 65), control: point(235, 20))
    page.addLine(to: point(235, 131))
    page.addCurve(to: point(222, 164), control1: point(235, 146), control2: point(232, 155))
    page.addCurve(to: point(162, 212), control1: point(204, 181), control2: point(188, 206))
    page.addCurve(to: point(78, 221), control1: point(138, 219), control2: point(107, 221))
    page.addCurve(to: point(21, 179), control1: point(40, 221), control2: point(21, 211))
    page.addLine(to: point(21, 65))
    page.addQuadCurve(to: point(65, 20), control: point(21, 20))
    page.closeSubpath()
    context.saveGState()
    context.addPath(pad)
    context.clip()
    context.setShadow(offset: CGSize(width: 1 * scale, height: -3 * scale), blur: 4 * scale,
                      color: pigment(0x744301, alpha: 0.45))
    fill(page, pigment(0xF8F7F2))
    context.restoreGState()
    wash(context, in: page, from: point(80, 46), to: point(145, 219),
         colors: [0xFFFDF6, 0xFAF9F4, 0xE7E5DC])

    let curl = CGMutablePath()
    curl.move(to: point(162, 212))
    curl.addCurve(to: point(222, 164), control1: point(188, 206), control2: point(204, 181))
    curl.addCurve(to: point(162, 212), control1: point(192, 179), control2: point(172, 171))
    curl.closeSubpath()
    wash(context, in: curl, from: point(187, 177), to: point(198, 195),
         colors: [0xC6C5BD, 0xFFFFFC, 0xDEDCD1])

    // A single open wire, with extra weight in the smallest Finder representation.
    context.saveGState()
    context.translateBy(x: 123, y: 116)
    context.rotate(by: 0.56)
    if pixels <= 32 { context.scaleBy(x: 1.16, y: 1.16) }
    let clip = CGMutablePath()
    clip.move(to: point(6, 12))
    clip.addLine(to: point(6, -34))
    clip.addQuadCurve(to: point(-13, -34), control: point(-3.5, -54))
    clip.addLine(to: point(-13, 29))
    clip.addCurve(to: point(23, 29), control1: point(-13, 54), control2: point(23, 54))
    clip.addLine(to: point(23, -32))
    clip.addCurve(to: point(-29, -32), control1: point(23, -69), control2: point(-29, -69))
    clip.addLine(to: point(-29, 22))
    context.addPath(clip)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(pixels <= 32 ? 10 : 8)
    context.setStrokeColor(pigment(0x344DAB))
    context.strokePath()
    context.restoreGState()
    return NSBitmapImageRep(cgImage: context.makeImage()!)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let image = render(pixels: size * scale)
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
