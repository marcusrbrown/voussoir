// Draws the app icon, the README's picture of it and GitHub's social image. Usage: swift scripts/draw-icon.swift
//
// The mark is an arch of five stones with the keystone picked out. Its measures are on a square of 512, from the middle of
// the top edge down.
import AppKit
import SwiftUI

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let chalk = color(0xF3EAD6), slate = color(0x2B3537), oxide = color(0x7D4433)

/// A drawing in pixels, with the origin at the top left.
func draw(_ width: Int, _ height: Int, _ body: (CGContext) -> Void) -> NSBitmapImageRep {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    context.interpolationQuality = .high
    body(context)
    return NSBitmapImageRep(cgImage: context.makeImage()!)
}

/// The same faint tooth every time, as of ink on paper.
let grain: CGImage = {
    var state: UInt64 = 7
    let pixels = (0..<(512 * 512)).map { _ -> UInt8 in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return UInt8(96 + (state >> 40) % 64)
    }
    return CGImage(
        width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 512, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: [], provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}()

/// The full square, before it is cut to an icon's shape. `size` is how large it will be seen, in pixels.
func drawMark(_ context: CGContext, in square: CGRect, size: CGFloat) {
    context.saveGState()
    context.clip(to: square)
    context.setFillColor(chalk)
    context.fill(square)
    context.translateBy(x: square.midX, y: square.minY)
    context.scaleBy(x: square.width / 512, y: square.width / 512)
    // Joints as thin as the drawing's would close up in a menu or the Dock.
    let joint: CGFloat = size <= 32 ? 21 : size <= 64 ? 17 : 14
    let foot: CGFloat = 430, crown: CGFloat = 84

    let outline = CGMutablePath()
    outline.addLines(between: [
        CGPoint(x: -197, y: foot), CGPoint(x: -197, y: 234), CGPoint(x: -98, y: crown), CGPoint(x: 98, y: crown),
        CGPoint(x: 197, y: 234), CGPoint(x: 197, y: foot),
    ])
    outline.closeSubpath()
    let opening = CGMutablePath()
    opening.move(to: CGPoint(x: -65, y: foot + 2))
    opening.addLine(to: CGPoint(x: -65, y: 372))
    opening.addCurve(to: CGPoint(x: 0, y: 246), control1: CGPoint(x: -65, y: 318), control2: CGPoint(x: -42, y: 278))
    opening.addCurve(to: CGPoint(x: 65, y: 372), control1: CGPoint(x: 42, y: 278), control2: CGPoint(x: 65, y: 318))
    opening.addLine(to: CGPoint(x: 65, y: foot + 2))
    opening.closeSubpath()

    context.setFillColor(slate)
    context.addPath(outline)
    context.fillPath()
    context.setFillColor(oxide)
    context.addLines(between: [CGPoint(x: -98, y: crown), CGPoint(x: 98, y: crown), CGPoint(x: 0, y: 252)])
    context.fillPath()
    context.setFillColor(chalk)
    context.addPath(opening)
    context.fillPath()
    context.setStrokeColor(chalk)
    context.setLineWidth(joint)
    for side in [-1.0, 1.0] {
        context.strokeLineSegments(between: [
            CGPoint(x: side * 105, y: crown - 12), CGPoint(x: 0, y: 252), CGPoint(x: side * 210, y: 227), CGPoint(x: side * 40, y: 320),
        ])
    }
    if size >= 128 {
        context.setBlendMode(.softLight)
        context.setAlpha(0.6)
        context.draw(grain, in: CGRect(x: -256, y: 0, width: 512, height: 512))
    }
    context.restoreGState()
}

/// macOS's icon shape fills 824 of 1024 pixels, over a soft shadow.
func drawIcon(_ context: CGContext, size: CGFloat) {
    let tile = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * 100 / 1024, dy: size * 100 / 1024)
    let shape = RoundedRectangle(cornerRadius: tile.width * 0.2247, style: .continuous).path(in: tile).cgPath
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size * 0.01), blur: size * 0.02, color: CGColor(gray: 0, alpha: 0.3))
    context.setFillColor(chalk)
    context.addPath(shape)
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(shape)
    context.clip()
    drawMark(context, in: tile, size: size)
    context.restoreGState()
}

func save(_ image: NSBitmapImageRep, _ path: String) throws {
    try image.representation(using: .png, properties: [:])!.write(to: URL(filePath: path))
}

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
FileManager.default.changeCurrentDirectoryPath(root.path)
let iconset = FileManager.default.temporaryDirectory.appending(path: "Voussoir.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale
        try save(draw(size, size) { drawIcon($0, size: CGFloat(size)) },
                 iconset.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png").path)
    }
}
let iconutil = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset.path, "-o", "resources/Voussoir.icns"])
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
try FileManager.default.removeItem(at: iconset)
try save(draw(256, 256) { drawIcon($0, size: 256) }, "docs/images/icon.png")

try save(draw(1280, 640) { context in
    context.setFillColor(color(0x192B31))
    context.fill(CGRect(x: 0, y: 0, width: 1280, height: 640))
    let tile = CGRect(x: 64, y: 148, width: 344, height: 344)
    context.saveGState()
    context.addPath(RoundedRectangle(cornerRadius: tile.width * 0.2247, style: .continuous).path(in: tile).cgPath)
    context.clip()
    drawMark(context, in: tile, size: tile.width)
    context.restoreGState()
    /// Its visible left edge is at `x` and its baseline at `y`.
    func write(_ text: String, _ font: String, _ size: CGFloat, _ hex: Int, x: CGFloat, y: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: text, attributes: [.font: NSFont(name: font, size: size)!, .init(kCTForegroundColorAttributeName as String): color(hex)]))
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = .zero
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: x - bounds.minX, y: y)
        CTLineDraw(line, context)
    }
    write("Voussoir", "Georgia", 180, 0xF6ECD8, x: 464, y: 348)
    write("A small, open-source, Mac-native browser", "HelveticaNeue", 40, 0xE5D5B9, x: 466, y: 421)
}, "docs/images/social.png")
