import AppKit

let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1).setFill()
    plate.fill()
    let drop = NSBezierPath()
    drop.move(to: NSPoint(x: 512, y: 810))
    drop.curve(to: NSPoint(x: 732, y: 430), controlPoint1: NSPoint(x: 560, y: 700), controlPoint2: NSPoint(x: 732, y: 570))
    drop.curve(to: NSPoint(x: 512, y: 210), controlPoint1: NSPoint(x: 732, y: 308), controlPoint2: NSPoint(x: 634, y: 210))
    drop.curve(to: NSPoint(x: 292, y: 430), controlPoint1: NSPoint(x: 390, y: 210), controlPoint2: NSPoint(x: 292, y: 308))
    drop.curve(to: NSPoint(x: 512, y: 810), controlPoint1: NSPoint(x: 292, y: 570), controlPoint2: NSPoint(x: 464, y: 700))
    NSColor(srgbRed: 0.86, green: 0.15, blue: 0.15, alpha: 1).setFill()
    drop.fill()
    NSColor.white.setFill()
    for (i, h) in [70.0, 150, 230, 150, 70].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 512 - 17 + Double(i - 2) * 62, y: 420 - h / 2, width: 34, height: h), xRadius: 17, yRadius: 17).fill()
    }
    return true
}
let set = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = pt * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
    }
}
