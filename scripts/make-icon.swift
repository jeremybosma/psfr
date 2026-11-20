import AppKit

// Draws the app icon: two real frames with a generated one between them, on a dark rounded square.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size)
    let body = NSBezierPath(roundedRect: NSRect(x: s * 0.08, y: s * 0.08, width: s * 0.84, height: s * 0.84), xRadius: s * 0.19, yRadius: s * 0.19)
    NSGradient(colors: [NSColor(red: 0.07, green: 0.09, blue: 0.20, alpha: 1), NSColor(red: 0.02, green: 0.03, blue: 0.08, alpha: 1)])!.draw(in: body, angle: -90)
    let w = s * 0.40, h = s * 0.25
    let frames: [(CGFloat, CGFloat, NSColor)] = [
        (0.20, 0.50, NSColor(red: 0.25, green: 0.45, blue: 1.0, alpha: 0.95)),
        (0.30, 0.375, NSColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 0.95)),
        (0.40, 0.25, NSColor(red: 0.25, green: 0.45, blue: 1.0, alpha: 0.95)),
    ]
    for (i, f) in frames.enumerated() {
        let r = NSRect(x: s * f.0, y: s * f.1, width: w, height: h)
        let p = NSBezierPath(roundedRect: r, xRadius: s * 0.035, yRadius: s * 0.035)
        if i == 1 {
            // The generated frame is drawn as an outline with a glow.
            NSColor(red: 0.05, green: 0.08, blue: 0.18, alpha: 1).setFill(); p.fill()
            f.2.setStroke(); p.lineWidth = s * 0.022; p.setLineDash([s * 0.04, s * 0.025], count: 2, phase: 0); p.stroke()
        } else {
            f.2.setFill(); p.fill()
        }
    }
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

for (name, size) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    try draw(size).write(to: out.appendingPathComponent(name + ".png"))
}
