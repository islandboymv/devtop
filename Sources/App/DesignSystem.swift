import Engine
import SwiftUI

// The app's building blocks. Screens use these instead of styling things themselves,
// so the same kind of thing always looks and behaves the same way.
//
// Liquid Glass (macOS 26+) is the app's one surface: cards, controls, panels, toolbar and sidebar.

enum Metrics {
    static let page: CGFloat = 20      // screen edge padding
    static let section: CGFloat = 20   // between sections of a screen
    static let gap: CGFloat = 12       // between cards in a grid
    static let inner: CGFloat = 10     // between rows inside a card
    static let cardPadding: CGFloat = 14
    static let radius: CGFloat = 14
    static let icon: CGFloat = 18      // app and runtime icons in rows
}

// MARK: Surfaces
//
// One look everywhere: on macOS 26 and later every card, control and panel is Liquid Glass over a soft backdrop;
// on 14 and 15 the same components fall back to materials. Screens never style surfaces or controls themselves;
// they use `card()`, `primaryAction()`, `secondaryAction()`, `GlassField`, `GlassMenu` and `IconButton`.
// The `compiler` checks let the project build with Xcode 16, whose SDK has no glass APIs.

enum LiquidGlass {
    static var available: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }
}

extension View {
    /// A content card: glass on macOS 26. `tint` marks the card's state (running, warning…); `fill` stretches it to match grid neighbours.
    func card(_ tint: NSColor? = nil, fill: Bool = false) -> some View {
        padding(Metrics.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
            .glassPanel(cornerRadius: Metrics.radius, tint: tint)
    }

    /// The glass behind a card or panel, with a faint state tint.
    @ViewBuilder func glassPanel(cornerRadius: CGFloat, tint: NSColor? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(tint.map { Color(nsColor: $0).opacity(0.4) } ?? .clear))
        } else { solidPanel(shape, tint) }
        #else
        solidPanel(shape, tint)
        #endif
    }
    private func solidPanel(_ shape: RoundedRectangle, _ tint: NSColor?) -> some View {
        background(Color(nsColor: Theme.card), in: shape)
            .overlay(shape.strokeBorder(tint.map { Color(nsColor: $0).opacity(0.32) } ?? Color.primary.opacity(0.08)))
    }

    /// A floating surface (palette, segmented control): Liquid Glass on macOS 26, a material before that.
    @ViewBuilder func glassSurface(cornerRadius: CGFloat = 18, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else { materialSurface(cornerRadius) }
        #else
        materialSurface(cornerRadius)
        #endif
    }
    fileprivate func materialSurface(_ r: CGFloat) -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    /// The glass capsule look for any TextField (GlassField uses it; number fields apply it directly).
    func glassField() -> some View {
        textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 28).glassCapsule()
    }

    /// A recessed area inside a card for text that scrolls: logs, command output.
    func well() -> some View {
        background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// The main action of a card or sheet: an accent glass capsule.
    func primaryAction() -> some View { buttonStyle(ActionStyle(kind: .primary)) }
    /// Every other text button in a card, sheet or screen bar: a clear glass capsule of the same size.
    func secondaryAction() -> some View { buttonStyle(ActionStyle(kind: .secondary)) }
}

/// The one shape for text buttons: a capsule of fixed height at every control size, so a row of actions always lines up.
struct ActionStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    let kind: Kind
    func makeBody(configuration: Configuration) -> some View { ActionLabel(configuration: configuration, kind: kind) }
    private struct ActionLabel: View {
        let configuration: Configuration, kind: Kind
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size
        var body: some View {
            let small = size == .small || size == .mini
            configuration.label
                .font(small ? .callout.weight(.medium) : .body.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(kind == .primary ? Color.white : Color.primary)
                .padding(.horizontal, small ? 11 : 14)
                .frame(height: small ? 24 : 30)
                .glassCapsule(prominent: kind == .primary, pressed: configuration.isPressed)
                .contentShape(Capsule())
                .opacity(enabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }
    }
}

extension View {
    /// Puts the view in a glass capsule, accent-tinted for the main action. The glass is applied to the view itself
    /// (not drawn behind it), so inside a GlassEffectContainer its label stays above the glass.
    @ViewBuilder func glassCapsule(prominent: Bool = false, pressed: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(prominent ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: Capsule())
        } else { capsuleFallback(prominent, pressed) }
        #else
        capsuleFallback(prominent, pressed)
        #endif
    }
    fileprivate func capsuleFallback(_ prominent: Bool, _ pressed: Bool) -> some View {
        background(prominent ? AnyShapeStyle(Color.accentColor.opacity(pressed ? 0.8 : 1)) : AnyShapeStyle(.regularMaterial), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(prominent ? 0 : 0.12)))
    }
}

/// The one text field: a glass capsule like the toolbar's search.
struct GlassField: View {
    let prompt: String
    @Binding var text: String
    var monospaced = false
    var onSubmit: () -> Void = {}
    init(_ prompt: String, text: Binding<String>, monospaced: Bool = false, onSubmit: @escaping () -> Void = {}) {
        self.prompt = prompt; _text = text; self.monospaced = monospaced; self.onSubmit = onSubmit
    }
    var body: some View {
        TextField(prompt, text: $text)
            .font(monospaced ? .body.monospaced() : .body)
            .onSubmit(onSubmit)
            .glassField()
    }
}

/// The one menu picker: the current choice in a glass capsule, with the choices in a menu.
struct GlassMenu<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    var label: (T) -> String
    var body: some View {
        Menu {
            Picker("", selection: $selection) { ForEach(options, id: \.self) { Text(label($0)).tag($0) } }
                .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(label(selection)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .padding(.horizontal, 12).frame(height: 28)
        .glassCapsule()
    }
}

/// A soft wash of the app's colours behind every screen, so glass has something to refract.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let o = scheme == .dark ? 0.16 : 0.10
        ZStack {
            Color(nsColor: Theme.background)
            RadialGradient(colors: [Color(nsColor: Theme.cpu).opacity(o), .clear], center: UnitPoint(x: 0.12, y: 0.05), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color(nsColor: Theme.network).opacity(o), .clear], center: UnitPoint(x: 0.95, y: 0.35), startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Color(nsColor: Theme.cpu2).opacity(o * 0.7), .clear], center: UnitPoint(x: 0.4, y: 1.0), startRadius: 0, endRadius: 620)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A row of options on a glass capsule, like the toolbar's controls. The selection slides between options.
struct GlassSegments<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    var label: (T) -> String
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { withAnimation(.snappy(duration: 0.3)) { selection = o } } label: {
                    Text(label(o)).font(.callout.weight(.medium)).monospacedDigit()
                        .foregroundStyle(on ? Color.white : Color.secondary)
                        .padding(.horizontal, 13).frame(height: 26)
                        .background { if on { Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "selection", in: ns) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .glassSurface(cornerRadius: 16)
    }
}

// MARK: Layout

/// Every scrolling screen: same edge padding, same space between sections.
struct Screen<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            GlassGroup {
                VStack(alignment: .leading, spacing: Metrics.section) { content }
                    .padding(Metrics.page)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .softTopEdge()
        .defaultScrollAnchor(Tour.scene == "sessions" ? .bottom : nil) // the tour's session-chart scene starts at the bottom
    }
}

extension View {
    /// Content scrolling under the toolbar fades softly instead of meeting a hard edge (macOS 26).
    @ViewBuilder func softTopEdge() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
        #else
        self
        #endif
    }
}

/// Puts the glass on a screen in one container: it renders faster, and cards side by side refract the same backdrop.
/// Spacing 0 keeps cards separate; they never melt into each other.
struct GlassGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { GlassEffectContainer(spacing: 0) { content } } else { content }
        #else
        content
        #endif
    }
}

/// One line under a screen's toolbar explaining what it shows, or a summary of it.
struct ScreenNote: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// A section title, optionally with a count and a link to the full screen.
struct Heading: View {
    let title: String
    var count: Int? = nil
    var link: String? = nil
    var go: () -> Void = {}
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.title3.weight(.semibold))
            if let count { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
            Spacer()
            if let link { Button(link, action: go).buttonStyle(.link) }
        }
    }
}

/// Title row of a card: name, optional detail, and a status pill on the right.
struct CardHeader<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var icon: NSImage? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 8) {
            if let icon { Image(nsImage: icon).frame(width: Metrics.icon, height: Metrics.icon) }
            Text(title).fontWeight(.semibold).lineLimit(1)
            if let detail { Text(detail).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
            Spacer(minLength: 8)
            trailing
        }
    }
}
extension CardHeader where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, icon: NSImage? = nil) { self.init(title: title, detail: detail, icon: icon) { EmptyView() } }
}

/// The bottom row of a card: icon buttons on the left, text actions on the right, all the same size.
struct CardActions<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 10) { leading }.buttonStyle(.borderless)
            Spacer(minLength: 8)
            trailing
        }
        .controlSize(.small)
        .padding(.top, 2)
    }
}

/// Wraps any content in a card.
struct Card<C: View>: View {
    @ViewBuilder var content: C
    var body: some View { content.card() }
}

/// A grid of cards that fills the width. Same spacing everywhere.
typealias CardGrid = FillGrid

// MARK: Small parts

enum Tone {
    case good, neutral, info, warning, critical
    var color: NSColor {
        switch self {
        case .good: Theme.disk
        case .neutral: .secondaryLabelColor
        case .info: Theme.cpu
        case .warning: Theme.memory
        case .critical: Theme.critical
        }
    }
}

/// Status in a capsule: Running, Stopped, Working, PHP 8.4…
struct Pill: View {
    let text: String, color: NSColor
    init(text: String, color: NSColor) { self.text = text; self.color = color }
    init(_ text: String, _ tone: Tone) { self.text = text; color = tone.color }
    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(Color(nsColor: color)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 2.5).background(Color(nsColor: color).opacity(0.15), in: Capsule())
    }
}

/// A small coloured dot for state in a list row.
struct Dot: View {
    let tone: Tone
    var body: some View { Circle().fill(Color(nsColor: tone.color)).frame(width: 7, height: 7).accessibilityHidden(true) }
}

/// An icon-only action. The help text is also its accessibility label.
struct IconButton: View {
    let symbol: String, help: String
    var tint: NSColor? = nil
    let action: () -> Void
    init(_ symbol: String, _ help: String, tint: NSColor? = nil, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.tint = tint; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 18, height: 18).contentShape(Rectangle())
                .foregroundStyle(tint.map { Color(nsColor: $0) } ?? Color.secondary)
        }
        .buttonStyle(.borderless).help(help).accessibilityLabel(help)
    }
}

/// A label over a value: "CPU / 26.3%". Used for headline numbers inside cards.
struct KeyValue: View {
    let key: String, value: String
    var tint: NSColor? = nil
    init(_ key: String, _ value: String, tint: NSColor? = nil) { self.key = key; self.value = value; self.tint = tint }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(key).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(tint.map { Color(nsColor: $0) } ?? .primary)
        }
    }
}

/// A message row inside a card: icon, title and explanation. Used for insights, problems and findings.
struct Notice<Actions: View>: View {
    let symbol: String, tone: Tone, title: String, text: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Color(nsColor: tone.color)).frame(width: Metrics.icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                actions.controlSize(.small).secondaryAction().padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
    }
}
extension Notice where Actions == EmptyView {
    init(symbol: String, tone: Tone, title: String, text: String) { self.init(symbol: symbol, tone: tone, title: title, text: text) { EmptyView() } }
}

/// "Nothing here" for a whole screen or a section.
struct Empty: View {
    let title: String, icon: String, text: String
    var body: some View { ContentUnavailableView(title, systemImage: icon, description: Text(text)).frame(maxWidth: .infinity, maxHeight: .infinity) }
}

/// A titled section: heading, then its content, with the same spacing everywhere.
struct Block<Content: View>: View {
    let title: String
    var count: Int? = nil
    var link: String? = nil
    var go: () -> Void = {}
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inner) {
            Heading(title: title, count: count, link: link, go: go)
            content
        }
    }
}

/// One line in a list card: state dot or icon, title, and a value on the right.
struct InfoRow: View {
    var tone: Tone? = nil
    var symbol: String? = nil
    var icon: NSImage? = nil
    let title: String
    var value: String = ""
    var body: some View {
        HStack(spacing: 8) {
            if let icon { Image(nsImage: icon).frame(width: Metrics.icon, height: Metrics.icon) }
            else if let symbol { Image(systemName: symbol).foregroundStyle(Color(nsColor: (tone ?? .neutral).color)).frame(width: Metrics.icon) }
            else if let tone { Dot(tone: tone) }
            Text(title).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
        .font(.callout).contentShape(Rectangle())
    }
}

extension Insight.Kind {
    var symbol: String {
        switch self {
        case .conflict: "exclamationmark.triangle"
        case .unregistered: "tag"
        case .cpu: "flame"
        case .memory: "chart.line.uptrend.xyaxis"
        case .orphan: "questionmark.circle"
        case .duplicate: "square.on.square"
        case .exposed: "wifi"
        case .runaway: "flame.fill"
        case .leak: "drop.triangle"
        case .leftover: "person.crop.circle.badge.questionmark"
        case .wrongPort: "key.slash"
        case .tunnel: "globe"
        }
    }
    var tone: Tone {
        switch self {
        case .conflict, .cpu, .runaway, .leak, .wrongPort: .critical
        case .memory, .orphan, .exposed, .leftover, .tunnel: .warning
        case .duplicate: .info
        case .unregistered: .neutral
        }
    }
}

/// Every sheet: title on top, content, then actions on the right. Sheets get the system's glass background.
struct SheetFrame<Content: View, Footer: View>: View {
    let title: String
    var symbol: String? = nil
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                if let symbol { Label(title, systemImage: symbol).font(.title3.weight(.semibold)) } else { Text(title).font(.title3.weight(.semibold)) }
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            content
            HStack(spacing: 8) { footer }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Metrics.page)
    }
}

extension Finding.Severity {
    var tone: Tone { switch self { case .critical: .critical; case .warning: .warning; case .info: .info } }
    var symbol: String { switch self { case .critical: "exclamationmark.octagon.fill"; case .warning: "exclamationmark.triangle.fill"; case .info: "info.circle" } }
}

/// One process in a list: its icon, name, an optional detail (command, ports) and a value on the right.
struct ProcessLine: View {
    let proc: Proc
    var detail: String? = nil
    var value: String = ""
    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: Icons.icon(proc)).frame(width: Metrics.icon, height: Metrics.icon)
            Text(proc.label).lineLimit(1)
            if let detail { Text(detail).font(.system(.caption, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.tail) }
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
        }
        .font(.callout).contentShape(Rectangle())
    }
}

/// Controls at the top of a screen: summary or pickers on the left, actions on the right.
struct ScreenBar<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 10) {
            leading
            Spacer(minLength: 10)
            trailing
        }
    }
}

/// Top of an inspector panel: icon, name and a line about it.
struct InspectorHeader: View {
    var icon: NSImage? = nil
    var symbol: String? = nil
    let title: String, subtitle: String
    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(nsImage: icon).frame(width: Metrics.icon, height: Metrics.icon) }
            else if let symbol { Image(systemName: symbol).foregroundStyle(.secondary).frame(width: Metrics.icon) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            }
        }
    }
}

/// A titled group inside an inspector panel.
struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
    }
}
