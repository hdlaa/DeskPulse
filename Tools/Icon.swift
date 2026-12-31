import AppKit

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift Tools/Icon.swift /path/to/AppIcon.iconset")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func bitmap(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}
func gradient(_ colors: CGColor...) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
}

let canvas = bitmap(1024)
let tile = CGMutablePath()
// Draw four identical continuous corners around the 824-point macOS icon grid.
tile.move(to: CGPoint(x: 360, y: 100))
for step in 0..<4 {
    let turn = CGAffineTransform(translationX: 512, y: 512)
        .rotated(by: CGFloat(step) * .pi / 2).translatedBy(x: -512, y: -512)
    tile.addLine(to: CGPoint(x: 664, y: 100), transform: turn)
    tile.addCurve(to: CGPoint(x: 924, y: 360), control1: CGPoint(x: 868, y: 100),
                  control2: CGPoint(x: 924, y: 156), transform: turn)
}
tile.closeSubpath()
canvas.saveGState()
canvas.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0, 0, 0, 0.24))
canvas.addPath(tile)
canvas.fillPath()
canvas.restoreGState()
canvas.addPath(tile)
canvas.clip()
canvas.drawLinearGradient(
    gradient(color(0.03, 0.29, 0.46), color(0.045, 0.14, 0.32), color(0.24, 0.21, 0.68)),
    start: CGPoint(x: 170, y: 854), end: CGPoint(x: 854, y: 170),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
canvas.drawRadialGradient(
    gradient(color(0.47, 1, 0.98, 0.32), color(0.47, 1, 0.98, 0)),
    startCenter: CGPoint(x: 330, y: 950), startRadius: 0,
    endCenter: CGPoint(x: 330, y: 950), endRadius: 590, options: [])
canvas.setStrokeColor(color(1, 1, 1, 0.18))
canvas.setLineWidth(8)
canvas.addPath(tile)
canvas.strokePath()

let pulse = CGMutablePath()
pulse.addLines(between: [CGPoint(x: 217, y: 497), CGPoint(x: 349, y: 497),
                         CGPoint(x: 442, y: 712), CGPoint(x: 570, y: 312),
                         CGPoint(x: 656, y: 497), CGPoint(x: 807, y: 497)])
let mark = pulse.copy(strokingWithWidth: 61, lineCap: .round, lineJoin: .round, miterLimit: 1)
canvas.saveGState()
canvas.setShadow(offset: .zero, blur: 44, color: color(0.13, 1, 0.88, 0.48))
canvas.addPath(mark)
canvas.fillPath()
canvas.restoreGState()
canvas.addPath(mark)
canvas.clip()
canvas.drawLinearGradient(
    gradient(color(1, 1, 1), color(0.69, 1, 0.94), color(0.18, 1, 0.76)),
    start: CGPoint(x: 215, y: 605), end: CGPoint(x: 805, y: 420),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

let master = canvas.makeImage()!
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = size * scale
        let image = bitmap(pixels)
        image.interpolationQuality = .high
        image.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let rep = NSBitmapImageRep(cgImage: image.makeImage()!)
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    }
}
