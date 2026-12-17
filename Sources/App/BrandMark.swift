import AppKit

/// Devtop's mark in the menu bar: the port in braces from the icon, `{ : }`. The mug isn't used there, because
/// apps that keep a Mac awake show a cup.
enum BrandMark {
    static let menuBar: NSImage = {
        let i = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.set()
            for side in [CGFloat(1), -1] {
                let x = { (v: CGFloat) in 9 + side * (v - 9) }
                let p = NSBezierPath(); p.lineWidth = 1.7; p.lineCapStyle = .round; p.lineJoinStyle = .round
                p.move(to: NSPoint(x: x(5.6), y: 14))
                p.curve(to: NSPoint(x: x(3.6), y: 11), controlPoint1: NSPoint(x: x(4), y: 14), controlPoint2: NSPoint(x: x(3.6), y: 13))
                p.curve(to: NSPoint(x: x(1.8), y: 8), controlPoint1: NSPoint(x: x(3.6), y: 9.2), controlPoint2: NSPoint(x: x(3.2), y: 8.2))
                p.curve(to: NSPoint(x: x(3.6), y: 5), controlPoint1: NSPoint(x: x(3.2), y: 7.8), controlPoint2: NSPoint(x: x(3.6), y: 6.8))
                p.curve(to: NSPoint(x: x(5.6), y: 2), controlPoint1: NSPoint(x: x(3.6), y: 3), controlPoint2: NSPoint(x: x(4), y: 2))
                p.stroke()
            }
            for y in [CGFloat(5.2), 10.8] { NSBezierPath(ovalIn: NSRect(x: 7.6, y: y - 1.4, width: 2.8, height: 2.8)).fill() }
            return true
        }
        i.isTemplate = true; i.accessibilityDescription = "Devtop"
        return i
    }()
}
