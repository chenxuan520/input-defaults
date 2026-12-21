import AppKit

// Reproducible, original artwork. Coordinates use a 1024-point canvas.
func drawIcon() {
    let background = NSBezierPath(roundedRect: NSRect(x: 70, y: 70, width: 884, height: 884), xRadius: 202, yRadius: 202)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
    shadow.shadowBlurRadius = 25
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor(calibratedRed: 0.18, green: 0.23, blue: 0.63, alpha: 1).setFill()
    background.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [
        NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.56, alpha: 1),
        NSColor(calibratedRed: 0.34, green: 0.36, blue: 0.91, alpha: 1),
        NSColor(calibratedRed: 0.52, green: 0.61, blue: 1, alpha: 1)
    ])!.draw(in: background, angle: 62)

    func key(_ rect: NSRect, text: String, color: NSColor, ink: NSColor, size: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.23)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -16)
        shadow.set()
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 66, yRadius: 66).fill()
        NSGraphicsContext.restoreGraphicsState()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: ink
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let measured = string.size()
        string.draw(at: NSPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2 + 5))
    }
    key(NSRect(x: 179, y: 363, width: 348, height: 390), text: "A",
        color: NSColor(calibratedRed: 0.98, green: 0.99, blue: 1, alpha: 1),
        ink: NSColor(calibratedRed: 0.25, green: 0.29, blue: 0.69, alpha: 1), size: 222)
    key(NSRect(x: 521, y: 265, width: 326, height: 364), text: "文",
        color: NSColor(calibratedRed: 0.68, green: 0.91, blue: 1, alpha: 1),
        ink: NSColor(calibratedRed: 0.12, green: 0.28, blue: 0.49, alpha: 1), size: 185)

    let arrow = NSBezierPath()
    arrow.lineWidth = 23
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 268, y: 263))
    arrow.curve(to: NSPoint(x: 448, y: 246), controlPoint1: NSPoint(x: 319, y: 211), controlPoint2: NSPoint(x: 390, y: 216))
    arrow.move(to: NSPoint(x: 408, y: 259))
    arrow.line(to: NSPoint(x: 448, y: 246))
    arrow.line(to: NSPoint(x: 434, y: 206))
    NSColor.white.withAlphaComponent(0.95).setStroke()
    arrow.stroke()
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        drawIcon()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
