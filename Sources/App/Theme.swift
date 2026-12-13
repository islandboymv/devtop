import AppKit
import SwiftUI

/// One colour per metric, used everywhere that metric appears.
enum Theme {
    static func dyn(_ light: UInt32, _ dark: UInt32) -> NSColor {
        func c(_ h: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c(dark) : c(light) }
    }
    static let background = dyn(0xF3F5F9, 0x12151E)
    static let sidebar = dyn(0xE9ECF3, 0x161A24)
    static let card = dyn(0xFFFFFF, 0x171B25)
    /// The fine line around cards and controls.
    static let border = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.09) }
    /// The outline of buttons, fields and dropdowns: a touch stronger than a card's, so controls read as controls.
    static let controlBorder = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.13) : NSColor.black.withAlphaComponent(0.14) }
    /// The line under the screen header and between rows in a card.
    static let divider = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.08) }
    static let cpu = dyn(0x2F6FE4, 0x5B9BFF), cpu2 = dyn(0x0E9F8E, 0x3ED9C0)
    static let memory = dyn(0xD97A0B, 0xFF9F45), memory2 = dyn(0xC79A00, 0xFFD75E)
    static let network = dyn(0x7C4DE0, 0xA98BFF), network2 = dyn(0xC43D8E, 0xF48AC6)
    static let disk = dyn(0x15935A, 0x4ADE95), disk2 = dyn(0x6A9A10, 0xB6E35A)
    static let critical = dyn(0xD1352B, 0xFF6B61)
}

/// Ring with a conic gradient. Core Animation only, so a tick costs one path change.
struct Gauge: NSViewRepresentable {
    let value: Double // 0...1
    let from: NSColor, to: NSColor
    func makeNSView(context: Context) -> GaugeView { GaugeView() }
    func updateNSView(_ v: GaugeView, context: Context) { v.set(value, from, to) }
}

final class GaugeView: NSView {
    private let track = CAShapeLayer(), gradient = CAGradientLayer(), ring = CAShapeLayer()
    private var value = -1.0, from = NSColor.gray, to = NSColor.gray
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for l in [track, ring] { l.fillColor = nil; l.lineCap = .round }
        ring.strokeColor = NSColor.black.cgColor
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5); // Seam sits just before 12 o'clock so the rounded start cap keeps the first colour.
        gradient.endPoint = CGPoint(x: 0.5 - 0.5 * sin(0.2), y: 0.5 + 0.5 * cos(0.2))
        gradient.mask = ring
        layer?.addSublayer(track); layer?.addSublayer(gradient)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    func set(_ v: Double, _ f: NSColor, _ t: NSColor) {
        let v = (min(1, max(0, v)) * 200).rounded() / 200
        let recolor = f !== from || t !== to
        guard v != value || recolor else { return }
        value = v; from = f; to = t
        if recolor { paint() }
        let from = ring.presentation()?.strokeEnd ?? ring.strokeEnd
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.strokeEnd = v; ring.isHidden = v == 0
        CATransaction.commit()
        // The ring sweeps to its new value rather than jumping.
        if window != nil, !Motion.reduced, abs(from - v) > 0.004 {
            let a = CABasicAnimation(keyPath: "strokeEnd")
            a.fromValue = from; a.toValue = v; a.duration = 0.45; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(a, forKey: "sweep")
        }
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let w = min(bounds.width, bounds.height), line = max(6, w * 0.105), c = CGPoint(x: bounds.midX, y: bounds.midY)
        let p = CGMutablePath()
        p.addArc(center: c, radius: w / 2 - line / 2 - 1, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for l in [track, ring] { l.frame = bounds; l.path = p; l.lineWidth = line }
        gradient.frame = bounds
        CATransaction.commit()
    }
    override func viewDidChangeEffectiveAppearance() { paint() }
    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = from.withAlphaComponent(0.16).cgColor
            // The sweep runs anticlockwise on macOS, so the clockwise ring reads the colours in reverse.
            gradient.colors = [to.cgColor, from.cgColor]
        }
    }
}

/// One bar per core: efficiency cores, a gap, then performance cores.
struct CoreBars: NSViewRepresentable {
    let values: [Double], efficiency: Int
    func makeNSView(context: Context) -> CoreBarsView { CoreBarsView() }
    func updateNSView(_ v: CoreBarsView, context: Context) { v.set(values, efficiency) }
}

final class CoreBarsView: NSView {
    private var bars: [(CALayer, CALayer)] = [], values: [Double] = [], efficiency = 0
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { nil }
    func set(_ v: [Double], _ e: Int) {
        guard v != values || e != efficiency else { return }
        let grow = v.count == values.count && e == efficiency
        values = v; efficiency = e; redraw(animated: grow)
    }
    override func layout() { super.layout(); redraw() }
    override func viewDidChangeEffectiveAppearance() { redraw() }
    /// New readings ease the bars to their height; a resize or a new layout snaps.
    private func redraw(animated: Bool = false) {
        let animate = animated && window != nil && !Motion.reduced
        CATransaction.begin(); CATransaction.setDisableActions(!animate)
        if animate { CATransaction.setAnimationDuration(0.4); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut)) }
        defer { CATransaction.commit() }
        while bars.count < values.count {
            let t = CALayer(), f = CALayer()
            for l in [t, f] { l.cornerRadius = 3; layer?.addSublayer(l) }
            bars.append((t, f))
        }
        guard !values.isEmpty else { return }
        let gap: CGFloat = 4, split: CGFloat = efficiency > 0 && efficiency < values.count ? 8 : 0
        let w = max(2, (bounds.width - gap * CGFloat(values.count - 1) - split) / CGFloat(values.count))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (i, v) in values.enumerated() {
                let x = CGFloat(i) * (w + gap) + (i >= efficiency ? split : 0)
                let c = i < efficiency ? Theme.cpu2 : Theme.cpu
                bars[i].0.frame = NSRect(x: x, y: 0, width: w, height: bounds.height)
                bars[i].0.backgroundColor = c.withAlphaComponent(0.14).cgColor
                bars[i].1.frame = NSRect(x: x, y: 0, width: w, height: max(2, bounds.height * CGFloat(v / 100)))
                bars[i].1.backgroundColor = c.cgColor
            }
        }
    }
}

struct MemoryBar: View {
    let parts: [(String, UInt64, NSColor)]
    var body: some View {
        let total = Double(max(1, parts.reduce(0) { $0 + $1.1 }))
        let gaps = CGFloat(2 * (parts.count - 1))
        GeometryReader { g in
            let room: CGFloat = max(0, g.size.width - gaps)
            HStack(spacing: 2) {
                ForEach(parts, id: \.0) { p in
                    let share = CGFloat(Double(p.1) / total)
                    RoundedRectangle(cornerRadius: 2.5).fill(Color(nsColor: p.2))
                        .frame(width: room * share)
                        .animation(Motion.value, value: share)
                        .help("\(p.0): \(Format.memory(p.1))")
                }
            }
        }
        .frame(height: 9).clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.map { "\($0.0) \(Format.memory($0.1))" }.joined(separator: ", "))
    }
}

/// A grid that uses the whole width: never more columns than items, so cards grow instead of leaving a gap.
struct FillGrid<Content: View>: View {
    let count: Int, minimum: CGFloat
    var maximum: CGFloat = .infinity
    @ViewBuilder var content: Content
    @State private var width: CGFloat = 0
    var body: some View {
        let n = max(1, min(max(1, count), Int((width + Metrics.gap) / (minimum + Metrics.gap))))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0, maximum: maximum), spacing: Metrics.gap, alignment: .top), count: n), alignment: .leading, spacing: Metrics.gap) { content }
            .frame(maxWidth: maximum == .infinity ? .infinity : maximum * CGFloat(n) + Metrics.gap * CGFloat(n - 1), alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

struct MetricCard<C: View>: View {
    let title: String, icon: String, tint: NSColor
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(Color(nsColor: tint))
                Text(title).fontWeight(.semibold)
            }
            content
        }.frame(height: 262, alignment: .top).card(tint, fill: true)
    }
}

struct GaugeBlock: View {
    let value: Double, text: String, caption: String, from: NSColor, to: NSColor
    var size: CGFloat = 88
    var body: some View {
        Gauge(value: value, from: from, to: to).frame(width: size, height: size)
            .overlay {
                // Kept inside the ring with a clear margin: long values ("684 MB") shrink a little instead of touching it.
                // The inner circle is the size less two strokes (about 10.5% each); the text uses about 80% of that.
                VStack(spacing: 0) {
                    Text(text).font(.system(size: size * 0.2, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText()).animation(Motion.value, value: text)
                    Text(caption).font(.system(size: max(9, size * 0.115))).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .frame(maxWidth: size * 0.62)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(caption) \(text)")
    }
}

struct Stat: View {
    let name: String, value: String
    var color: NSColor? = nil
    var body: some View {
        HStack(spacing: 5) {
            if let color { Circle().fill(Color(nsColor: color)).frame(width: 7, height: 7) }
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).fontWeight(.medium).monospacedDigit()
        }.font(.caption).lineLimit(1)
    }
}
