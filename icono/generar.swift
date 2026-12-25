import AppKit
let set = "icono.iconset"
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (pt, x) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let n = pt * x
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(n) / 1024); t.concat()
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.45, blue: 0.95, alpha: 1),
               ending: NSColor(srgbRed: 0.35, green: 0.70, blue: 1, alpha: 1))!.draw(in: box(100, 100, 824, 824, 185), angle: 90)
    NSColor(white: 0.62, alpha: 1).set(); box(222, 285, 580, 440, 60).fill()
    NSGradient(starting: NSColor(white: 0.90, alpha: 1), ending: .white)!.draw(in: box(222, 330, 580, 420, 60), angle: 90)
    NSColor.systemOrange.set(); box(432, 298, 160, 20, 10).fill()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/icon_\(pt)x\(pt)\(x == 2 ? "@2x" : "").png"))
}
