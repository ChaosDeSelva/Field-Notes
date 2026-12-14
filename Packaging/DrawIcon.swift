import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
}

func drawIcon(pixels: Int, name: String) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 128)
    transform.concat()

    let base = NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 114, height: 114), xRadius: 25, yRadius: 25)
    NSGradient(starting: color(0.28, 0.44, 0.33), ending: color(0.12, 0.25, 0.20))!.draw(in: base, angle: -65)
    let gold = color(0.82, 0.72, 0.49)
    let cream = color(0.98, 0.95, 0.85)
    let outline = NSBezierPath()
    outline.move(to: NSPoint(x: 28, y: 34))
    outline.line(to: NSPoint(x: 28, y: 88))
    outline.curve(to: NSPoint(x: 63, y: 85), controlPoint1: NSPoint(x: 38, y: 93), controlPoint2: NSPoint(x: 52, y: 92))
    outline.line(to: NSPoint(x: 63, y: 31))
    outline.curve(to: NSPoint(x: 28, y: 34), controlPoint1: NSPoint(x: 51, y: 39), controlPoint2: NSPoint(x: 39, y: 40))
    outline.close()
    cream.setFill()
    outline.fill()
    let right = NSBezierPath()
    right.move(to: NSPoint(x: 67, y: 31))
    right.line(to: NSPoint(x: 67, y: 85))
    right.curve(to: NSPoint(x: 100, y: 91), controlPoint1: NSPoint(x: 77, y: 93), controlPoint2: NSPoint(x: 89, y: 94))
    right.line(to: NSPoint(x: 100, y: 37))
    right.curve(to: NSPoint(x: 67, y: 31), controlPoint1: NSPoint(x: 88, y: 40), controlPoint2: NSPoint(x: 77, y: 39))
    right.close()
    color(0.88, 0.89, 0.76).setFill()
    right.fill()

    for offset in [0, 8, 16] {
        let y = CGFloat(73 - offset)
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 35, y: y))
        line.curve(to: NSPoint(x: 55, y: y - 2), controlPoint1: NSPoint(x: 41, y: y + 2), controlPoint2: NSPoint(x: 49, y: y + 1))
        color(0.60, 0.66, 0.53).setStroke()
        line.lineWidth = 1.7
        line.stroke()
    }
    let ribbon = NSBezierPath()
    ribbon.move(to: NSPoint(x: 82, y: 95)); ribbon.line(to: NSPoint(x: 91, y: 96))
    ribbon.line(to: NSPoint(x: 91, y: 68)); ribbon.line(to: NSPoint(x: 87, y: 72))
    ribbon.line(to: NSPoint(x: 82, y: 66)); ribbon.close()
    gold.setFill(); ribbon.fill()

    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name))
}

for points in [16, 32, 128, 256, 512] {
    try drawIcon(pixels: points, name: "icon_\(points)x\(points).png")
    try drawIcon(pixels: points * 2, name: "icon_\(points)x\(points)@2x.png")
}
