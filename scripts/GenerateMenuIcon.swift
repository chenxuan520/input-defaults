import AppKit

// Approved candidate A: overlapping keycaps on a 24-unit canvas, displayed at 18 pt.
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for scale in [1, 2] {
    let pixels = 18 * scale
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: CGFloat(pixels) / 24, y: -CGFloat(pixels) / 24)
    context.setStrokeColor(NSColor.black.cgColor)
    context.setLineWidth(1.625)
    context.addPath(CGPath(roundedRect: CGRect(x: 3.8125, y: 3.8125, width: 11.875, height: 11.875),
                          cornerWidth: 2.7875, cornerHeight: 2.7875, transform: nil))
    context.strokePath()
    // Remove the rear outline beneath the front key, preserving a transparent template.
    context.setBlendMode(.clear)
    context.addPath(CGPath(roundedRect: CGRect(x: 7.5, y: 7.5, width: 13.5, height: 13.5),
                          cornerWidth: 3.6, cornerHeight: 3.6, transform: nil))
    context.fillPath()
    context.setBlendMode(.normal)
    context.addPath(CGPath(roundedRect: CGRect(x: 8.3125, y: 8.3125, width: 11.875, height: 11.875),
                          cornerWidth: 2.7875, cornerHeight: 2.7875, transform: nil))
    context.strokePath()
    context.setLineCap(.round)
    context.move(to: CGPoint(x: 11.3, y: 17.3))
    context.addLine(to: CGPoint(x: 17.1, y: 17.3))
    context.strokePath()
    let name = "MenuIconTemplate\(scale == 2 ? "@2x" : "").png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name))
}
