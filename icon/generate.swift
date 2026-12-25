import AppKit
let set = "icon.iconset"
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
    NSGradient(starting: NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1),
               ending: NSColor(srgbRed: 0.18, green: 0.19, blue: 0.22, alpha: 1))!.draw(in: box(100, 100, 824, 824, 185), angle: 90)
    NSColor.white.set(); box(236, 306, 552, 412, 68).fill()
    NSColor(srgbRed: 1, green: 0.57, blue: 0.19, alpha: 1).set(); box(427, 354, 170, 36, 18).fill()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/icon_\(pt)x\(pt)\(x == 2 ? "@2x" : "").png"))
}
