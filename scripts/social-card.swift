// Draws site/og.png (1280×640): the social preview card used for link previews and the GitHub repo.
//   swift scripts/social-card.swift
import AppKit

let W: CGFloat = 1280, H: CGFloat = 640
let image = NSImage(size: NSSize(width: W, height: H))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Navy background with a soft blue/violet glow.
NSColor(srgbRed: 0.059, green: 0.071, blue: 0.102, alpha: 1).setFill()
ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
let glow = NSGradient(colors: [NSColor(srgbRed: 0.36, green: 0.61, blue: 1, alpha: 0.35), .clear])!
glow.draw(fromCenter: NSPoint(x: 300, y: 470), radius: 0, toCenter: NSPoint(x: 300, y: 470), radius: 520, options: [])
let glow2 = NSGradient(colors: [NSColor(srgbRed: 0.66, green: 0.55, blue: 1, alpha: 0.25), .clear])!
glow2.draw(fromCenter: NSPoint(x: 1100, y: 120), radius: 0, toCenter: NSPoint(x: 1100, y: 120), radius: 520, options: [])

// Screenshot on the right, tilted out of frame like a product shot.
if let shot = NSImage(contentsOfFile: "docs/images/overview-dark.png") {
    let w: CGFloat = 820, h = w * shot.size.height / shot.size.width
    let r = NSRect(x: 560, y: H - h - 70, width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowBlurRadius = 40; shadow.shadowColor = NSColor.black.withAlphaComponent(0.6); shadow.shadowOffset = NSSize(width: 0, height: -12); shadow.set()
    NSBezierPath(roundedRect: r, xRadius: 18, yRadius: 18).addClip()
    shot.draw(in: r)
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.withAlphaComponent(0.12).setStroke()
    let border = NSBezierPath(roundedRect: r, xRadius: 18, yRadius: 18); border.lineWidth = 1.5; border.stroke()
}

// Icon, name and tagline on the left. Positions are line baselines from the bottom of the card.
if let icon = NSImage(contentsOfFile: "Resources/icon-256.png") { icon.draw(in: NSRect(x: 64, y: 448, width: 112, height: 112)) }
func line(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, x: CGFloat = 70, y: CGFloat) {
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]).draw(at: NSPoint(x: x, y: y))
}
let teal = NSColor(srgbRed: 0.24, green: 0.85, blue: 0.75, alpha: 1)
line("Devtop", 80, .heavy, .white, x: 64, y: 340)
line("htop for developers,", 34, .semibold, teal, y: 290)
line("as a native Mac app.", 34, .semibold, teal, y: 248)
line("Every dev server, port, project, container", 21, .regular, NSColor(white: 0.78, alpha: 1), y: 186)
line("and database on your Mac, in one place.", 21, .regular, NSColor(white: 0.78, alpha: 1), y: 158)
line("Free & open source · macOS 14+", 19, .medium, NSColor(white: 0.55, alpha: 1), y: 64)

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
let scaled = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: scaled)
rep.draw(in: NSRect(x: 0, y: 0, width: W, height: H)); NSGraphicsContext.restoreGraphicsState()
try! scaled.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "site/og.png"))
print("Wrote site/og.png")
