// Draws the disk image's window background at 1x and 2x.
//   swift scripts/make-dmg-background.swift   → Resources/dmg-background.png, Resources/dmg-background@2x.png
// The window is 660×420 points; scripts/dmg-settings.py places the icons at (170, 205) and (490, 205).
// Finder draws icon labels white in dark mode and black in light mode, so the icons sit on a mid-tone
// panel (#6d7688) where both stay readable: 4.6:1 for white and black text.
import AppKit

let W: CGFloat = 660, H: CGFloat = 420

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func draw(scale: CGFloat, to path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H) // points, so 2x gets 144 dpi
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    // Flip so y runs down, like Finder's icon positions.
    ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)

    // Background: the website's dark blue, with a soft glow behind the title.
    NSGradient(colors: [color(0x0d1a44), color(0x0a1233)])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 90)
    NSGradient(colors: [color(0x1d4dff, 0.22), color(0x1d4dff, 0)])!.draw(fromCenter: NSPoint(x: W / 2, y: 40), radius: 0, toCenter: NSPoint(x: W / 2, y: 40), radius: 260, options: [])

    // Text is drawn unflipped.
    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color c: NSColor, y: CGFloat) {
        let p = NSMutableParagraphStyle(); p.alignment = .center
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: p]
        ctx.saveGState(); ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)
        NSAttributedString(string: s, attributes: a).draw(in: NSRect(x: 20, y: H - y - size * 1.4, width: W - 40, height: size * 1.6))
        ctx.restoreGState()
    }
    text("Drag Devtop to Applications", size: 20, weight: .semibold, color: color(0xe9edf5), y: 34)
    text("Press Start, and your whole project runs", size: 12.5, weight: .regular, color: color(0x9aa4b8), y: 66)

    // The panel the icons and their labels sit on.
    let panel = NSBezierPath(roundedRect: NSRect(x: 50, y: 112, width: W - 100, height: 210), xRadius: 22, yRadius: 22)
    color(0x6d7688).setFill(); panel.fill()
    color(0xffffff, 0.10).setStroke(); panel.lineWidth = 1; panel.stroke()

    // Arrow from the app to Applications: centred on the icons (y 205) and evenly spaced between them.
    let cy: CGFloat = 205, x0: CGFloat = 262, x1: CGFloat = 398, head: CGFloat = 30, half: CGFloat = 17, shaft: CGFloat = 5
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: x0 + shaft, y: cy - shaft))
    arrow.line(to: NSPoint(x: x1 - head, y: cy - shaft))
    arrow.line(to: NSPoint(x: x1 - head, y: cy - half))
    arrow.line(to: NSPoint(x: x1, y: cy))
    arrow.line(to: NSPoint(x: x1 - head, y: cy + half))
    arrow.line(to: NSPoint(x: x1 - head, y: cy + shaft))
    arrow.line(to: NSPoint(x: x0 + shaft, y: cy + shaft))
    arrow.appendArc(withCenter: NSPoint(x: x0 + shaft, y: cy), radius: shaft, startAngle: 90, endAngle: 270)
    arrow.close()
    arrow.lineJoinStyle = .round
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: NSColor(white: 0, alpha: 0.28).cgColor)
    color(0xffffff).setFill(); arrow.fill()
    ctx.restoreGState()
    // Round off the head's corners a little.
    color(0xffffff).setStroke(); arrow.lineWidth = 3; arrow.stroke()

    // First-launch help, since the app isn't notarised yet.
    text("First launch: if macOS stops Devtop, click Done, then System Settings › Privacy & Security › Open Anyway.",
         size: 11, weight: .regular, color: color(0x9aa4b8), y: 352)
    text("After that, Devtop offers each update and installs it when you say so.", size: 11, weight: .regular, color: color(0x9aa4b8), y: 370)

    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

draw(scale: 1, to: "Resources/dmg-background.png")
draw(scale: 2, to: "Resources/dmg-background@2x.png")
print("Resources/dmg-background.png and @2x")
