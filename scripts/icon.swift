import AppKit
// swift scripts/icon.swift <iconset folder>
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func c(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let n = pt * scale, s = CGFloat(n)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let tile = NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: c(0x0F131C), ending: c(0x263149))!.draw(in: tile, angle: 90)
    // Three load bars inside a ring that isn't quite closed.
    let mid = NSPoint(x: s / 2, y: s / 2)
    let track = NSBezierPath(); track.appendArc(withCenter: mid, radius: s * 0.27, startAngle: 0, endAngle: 360); track.lineWidth = s * 0.06; c(0x2B364F).setStroke(); track.stroke()
    let segs = 60
    for i in 0..<segs {
        let t = CGFloat(i) / CGFloat(segs), a = 90 - t * 265
        let p = NSBezierPath(); p.appendArc(withCenter: mid, radius: s * 0.27, startAngle: a, endAngle: a - 265 / CGFloat(segs) - 0.6, clockwise: true)
        p.lineWidth = s * 0.06; c(0x5B9BFF).blended(withFraction: t, of: c(0x3ED9C0))!.setStroke(); p.stroke()
    }
    for (i, (h, col)) in [(0.12, 0x3ED9C0), (0.2, 0x5B9BFF), (0.26, 0xFF9F45)].enumerated() {
        c(col).setFill()
        NSBezierPath(roundedRect: NSRect(x: s * (0.385 + 0.085 * CGFloat(i)), y: s * 0.38, width: s * 0.06, height: s * CGFloat(h)), xRadius: s * 0.02, yRadius: s * 0.02).fill()
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
}
