import Engine
import SwiftUI

// The app's building blocks. Screens use these instead of styling things themselves,
// so the same kind of thing always looks and behaves the same way.
//
// One solid surface for everything Devtop draws (cards, segments, menus, floating panels) on one flat window colour.
// No Liquid Glass: macOS still draws its own chrome (toolbar, menus), and nothing of Devtop's is translucent.

enum Metrics {
    /// View › Compact: tighter cards and rows, for more on screen. The window rebuilds its content when it changes.
    static var compact: Bool { UserDefaults.standard.bool(forKey: "compactLayout") }
    static let page: CGFloat = 24      // screen edge padding (the same when compact: the toolbar title lines up with it)
    static var section: CGFloat { compact ? 18 : 24 }   // between sections of a screen
    static var gap: CGFloat { compact ? 10 : 12 }       // between cards in a grid
    static var inner: CGFloat { compact ? 8 : 10 }      // between rows inside a card
    static var cardPadding: CGFloat { compact ? 12 : 16 }
    /// A table row's padding above and below its content.
    static var rowPadding: CGFloat { compact ? 6 : 9 }
    static let radius: CGFloat = 14
    static let icon: CGFloat = 18      // app and runtime icons in rows
    static let titleInset: CGFloat = 20 // the toolbar title's extra lead, so it starts where the screen's content does
    static let actionsInset: CGFloat = 20 // the toolbar's last control's extra trail, so it ends where the screen's content does
    static let figureInset: CGFloat = 10 // around each figure of a strip, inside the card's own padding
    static let control: CGFloat = 30   // buttons, fields, dropdowns and segments
    static let smallControl: CGFloat = 24
    /// Width of a table row's actions on the right (two small square buttons), shared by the rows and their column header.
    static let rowActions: CGFloat = 66
    static let controlRadius: CGFloat = 7
    static let box: CGFloat = 10       // corners of boxes inside a card
    static let tag: CGFloat = 20       // status, port and fact tags, so any two on a line match
}

// MARK: Surfaces
//
// Screens never style surfaces or controls themselves; they use `card()`, `well()`, `floatingSurface()`,
// `primaryAction()`, `secondaryAction()`, `TextInput`, `MenuPicker`, `Segments`, `IconButton` and the parts below.

extension View {
    /// A content card: the solid surface. Every card looks the same; state shows in its pills and
    /// icons, not its outline. `tint` is accepted for older call sites and ignored. `fill` stretches it to match grid neighbours.
    func card(_ tint: NSColor? = nil, fill: Bool = false) -> some View {
        padding(Metrics.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
            .contentPanel(cornerRadius: Metrics.radius)
    }

    /// A card's surface: solid, one step up from the window, with a fine border (and a soft shadow in light mode).
    @ViewBuilder func contentPanel(cornerRadius: CGFloat) -> some View {
        modifier(Surface(radius: cornerRadius))
    }

    /// Something that floats over the window (the ⌘K palette, the sidebar's stats): the card surface with a shadow.
    func floatingSurface(cornerRadius: CGFloat = 18) -> some View {
        modifier(Surface(radius: cornerRadius, floating: true))
    }

    /// A recessed area inside a card for text that scrolls: logs, command output.
    func well() -> some View {
        background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// The main action of a card or sheet: filled with the accent colour.
    func primaryAction() -> some View { buttonStyle(DevtopButtonStyle(role: .primary)) }
    /// Every other text button: outlined, with its icon beside its name.
    func secondaryAction() -> some View { buttonStyle(DevtopButtonStyle(role: .normal)) }
    /// Stopping or removing something: a red outline and red text, so it reads as the action with consequences.
    func destructiveAction() -> some View { buttonStyle(DevtopButtonStyle(role: .destructive)) }
    /// Starting something: filled green.
    func startAction() -> some View { buttonStyle(DevtopButtonStyle(role: .start)) }
    /// A dropdown: an outlined box the same height as the buttons and fields beside it.
    func menuButton() -> some View { modifier(MenuButtonBox()) }

    /// The one text field look: an outlined box (see `ControlBox`).
    func inputField() -> some View {
        modifier(InputBox())
    }
    /// A bare field, for one that is a heading or sits in a box of its own (the toolbar's search, the palette).
    func plainField() -> some View { textFieldStyle(.plain) }
    /// The one big field of a sheet, for the name of the thing being made.
    func titleField() -> some View {
        plainField().font(.title3.weight(.semibold)).padding(.horizontal, 12).frame(height: 42).controlBox()
    }
    /// The outline of a control, for one the shared set doesn't have (a group's chip).
    func controlBox(small: Bool = false) -> some View { modifier(ControlBox(radius: small ? 6 : Metrics.controlRadius)) }
    /// A text link: the accent colour, no outline. The one look for links inside and beside text.
    func linkAction() -> some View { buttonStyle(LinkStyle()) }
}

/// How big a screen's controls are. Containers decide, so neighbours always match: a table row (`HoverRow`), a card's
/// header (`SectionCard`) and a note make everything in them small, and a hand-built row says `smallControls()` once, on
/// the row. Never put it on one control among others. `DesignRulesTests` fails when a screen sets sizes itself.
extension View {
    func smallControls() -> some View { controlSize(.small) }
    /// An on/off switch in a row or a card header.
    func smallSwitch() -> some View { toggleStyle(.switch).controlSize(.mini) }

    /// Anything to pick from a few: outlined, with the accent when it's the chosen one.
    func choiceBox(_ on: Bool, hovering: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.box, style: .continuous)
        return background(on ? Color.accentColor.opacity(0.10) : Color.primary.opacity(hovering ? 0.035 : 0), in: shape)
            .overlay(shape.strokeBorder(on ? Color.accentColor : Color(nsColor: Theme.controlBorder), lineWidth: on ? 2 : 1).allowsHitTesting(false))
            .contentShape(shape)
    }
    /// A message inside a card, tinted by what it means: a crash, a port that's taken.
    func tonedBox(_ tone: Tone) -> some View {
        background(Color(nsColor: tone.color).opacity(0.08), in: RoundedRectangle(cornerRadius: Metrics.box, style: .continuous))
    }
    /// A plain outlined area inside a card: code, a list, an explanation.
    func outlinedBox(fill: Color = Color.primary.opacity(0.04)) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.box, style: .continuous)
        return background(fill, in: shape).overlay(shape.strokeBorder(Color(nsColor: Theme.controlBorder), lineWidth: 1).allowsHitTesting(false))
    }
    /// A coloured edge on a card that needs noticing: something to resume, an error, a launch.
    func tonedEdge(_ color: NSColor, radius: CGFloat = Metrics.radius) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color(nsColor: color).opacity(0.5)).allowsHitTesting(false))
    }
}

/// The one spinner beside a line of text; `.mini` in a table row.
struct Spinner: View {
    var size: ControlSize = .small
    init(_ size: ControlSize = .small) { self.size = size }
    var body: some View { ProgressView().controlSize(size) }
}

/// A short bar for one item's share of the largest, beside its figure.
struct ShareBar: View {
    let fraction: Double
    var body: some View {
        FillBar(fraction: min(1, max(0, fraction)), color: Theme.memory).frame(width: 60, height: 4)
    }
}

/// A symbol in a small square, for an item without a logo.
struct SymbolMark: View {
    let symbol: String
    init(_ symbol: String) { self.symbol = symbol }
    var body: some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            .frame(width: 30, height: 30).outlinedBox()
    }
}

/// A key on the keyboard, beside what it does.
struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder)))
    }
}

/// A text field's box: as tall as the buttons beside it, shorter at the small control size, taller for several lines.
struct InputBox: ViewModifier {
    @Environment(\.controlSize) private var size
    func body(content: Content) -> some View {
        let small = size == .small || size == .mini
        content.textFieldStyle(.plain)
            .padding(.horizontal, small ? 7 : 9).padding(.vertical, 3)
            .frame(minHeight: small ? Metrics.smallControl : Metrics.control)
            .modifier(ControlBox(radius: small ? 6 : Metrics.controlRadius))
            .measured("field")
    }
}

/// Links drawn by Devtop, so every one is the same blue (the system's link style has its own).
struct LinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(Color.accentColor).opacity(!enabled ? 0.45 : c.isPressed ? 0.6 : 1).contentShape(Rectangle())
    }
}

/// The ⌄ menu's box: as tall as the buttons beside it, shorter at the small control size.
struct MenuButtonBox: ViewModifier {
    @Environment(\.controlSize) private var size
    func body(content: Content) -> some View {
        let small = size == .small || size == .mini
        // Its own label style: the system draws a menu's text smaller and bolder than the buttons beside it.
        content.menuStyle(.button).buttonStyle(MenuLabel(small: small)).menuIndicator(.hidden)
            .frame(height: small ? Metrics.smallControl : Metrics.control)
            .modifier(ControlBox(radius: small ? 6 : Metrics.controlRadius))
            .measured("menu")
            .fixedSize()
            // A menu doesn't pass on where its text sits; without it a form's label lines up with the box's edge.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + (small ? 4.3 : 4.7) }
    }
}

/// A dropdown's text and ⌄, in the buttons' font. The whole box opens the menu.
private struct MenuLabel: ButtonStyle {
    let small: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        HStack(spacing: 5) {
            c.label.labelStyle(.titleAndIcon).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: small ? 8 : 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        .font(small ? .callout.weight(.medium) : .body.weight(.medium))
        .foregroundStyle(Color.primary)
        .padding(.horizontal, small ? 8 : 10).frame(height: small ? Metrics.smallControl : Metrics.control)
        .contentShape(Rectangle())
        .opacity(enabled ? (c.isPressed ? 0.7 : 1) : 0.45)
    }
}

/// Every text button: a rounded rectangle with a fine outline, the icon beside the name. Primary is filled with the
/// accent colour; start and destructive take green or red for their text and outline. Small control size is shorter.
struct DevtopButtonStyle: ButtonStyle {
    var role: ActionRole = .normal
    func makeBody(configuration c: Configuration) -> some View { DevtopButton(role: role, label: c.label, pressed: c.isPressed) }
}
private struct DevtopButton<L: View>: View {
    let role: ActionRole, label: L, pressed: Bool
    @Environment(\.controlSize) private var size
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    var body: some View {
        let small = size == .small || size == .mini
        let shape = RoundedRectangle(cornerRadius: small ? 6 : Metrics.controlRadius, style: .continuous)
        let tint: Color? = switch role {
        case .start: Color(nsColor: Tone.good.color)
        case .destructive: Color(nsColor: Tone.critical.color)
        default: nil
        }
        let lift = enabled ? (pressed ? 0.08 : hovering ? 0.04 : 0) : 0
        let fill: Color = switch role {
        case .primary: Color.accentColor.opacity(pressed ? 0.8 : hovering ? 0.9 : 1)
        case .start: (tint ?? .primary).opacity(pressed ? 0.8 : hovering ? 0.9 : 1)
        case .destructive: (tint ?? .primary).opacity(0.16 + lift * 1.5)
        case .normal: Color.primary.opacity((scheme == .dark ? 0.05 : 0.03) + lift)
        }
        let line: Color = switch role {
        case .primary, .start: .clear
        case .destructive: (tint ?? .primary).opacity(0.7)
        case .normal: Color(nsColor: Theme.controlBorder)
        }
        label
            .labelStyle(.titleAndIcon)
            .font(small ? .callout.weight(.medium) : .body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(role == .primary || role == .start ? Color.white : tint ?? Color.primary)
            .padding(.horizontal, small ? 8 : 12)
            .frame(minHeight: small ? Metrics.smallControl : Metrics.control)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(line, lineWidth: 1))
            .measured("button")
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }
            .animation(Motion.content, value: hovering)
    }
}

/// The outline every field, dropdown and segmented control shares: a slightly recessed fill and a fine border.
struct ControlBox: ViewModifier {
    var radius: CGFloat = Metrics.controlRadius
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.primary.opacity(scheme == .dark ? 0.04 : 0.02), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: Theme.controlBorder), lineWidth: 1))
    }
}

/// Devtop's one surface: a solid fill one step up from the window, a fine border, and in light mode a soft shadow so a
/// white card still separates from the light window. Floating surfaces get a stronger shadow.
struct Surface: ViewModifier {
    let radius: CGFloat
    var floating = false
    var capsule = false
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: capsule ? 999 : radius, style: .continuous)
        content
            .background {
                shape.fill(Color(nsColor: Theme.card))
                    .shadow(color: .black.opacity(floating ? (dark ? 0.45 : 0.14) : (dark ? 0 : 0.05)), radius: floating ? 18 : 3, y: floating ? 8 : 1)
            }
            .overlay(shape.strokeBorder(Color(nsColor: Theme.border), lineWidth: 1))
    }
}

/// The one text field: the system's standard field, so it matches macOS everywhere.
struct TextInput: View {
    let prompt: String
    @Binding var text: String
    var monospaced = false
    var onSubmit: () -> Void = {}
    init(_ prompt: String, text: Binding<String>, monospaced: Bool = false, onSubmit: @escaping () -> Void = {}) {
        self.prompt = prompt; _text = text; self.monospaced = monospaced; self.onSubmit = onSubmit
    }
    var body: some View {
        TextField(prompt, text: $text).font(monospaced ? .body.monospaced() : .body).onSubmit(onSubmit).inputField()
    }
}

/// `TextInput` for passwords and passphrases: the same box, the text hidden.
struct SecureInput: View {
    let prompt: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    init(_ prompt: String, text: Binding<String>, onSubmit: @escaping () -> Void = {}) { self.prompt = prompt; _text = text; self.onSubmit = onSubmit }
    var body: some View { SecureField(prompt, text: $text).onSubmit(onSubmit).inputField() }
}

/// The one menu picker: a pull-down with the choices checked inside, sized to its content.
struct MenuPicker<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    var label: (T) -> String
    var body: some View {
        Menu {
            Picker("", selection: $selection) { ForEach(options, id: \.self) { Text(label($0)).tag($0) } }
                .pickerStyle(.inline).labelsHidden()
        } label: { Text(label(selection)).lineLimit(1) }
            .menuButton()
    }
}

/// The window's background: one flat colour behind everything, sidebar included.
struct Backdrop: View {
    var body: some View { BackdropFill().ignoresSafeArea().accessibilityHidden(true) }
}

/// The background colour, filling whatever frame it's given.
struct BackdropFill: View {
    var body: some View { Color(nsColor: Theme.background) }
}

/// The window's size, for drawing pieces of the one backdrop in place (see `WindowAlignedBackdrop`).
private struct WindowSizeKey: EnvironmentKey { static let defaultValue: CGSize = .zero }
extension EnvironmentValues {
    var windowSize: CGSize {
        get { self[WindowSizeKey.self] }
        set { self[WindowSizeKey.self] = newValue }
    }
}

/// The window's backdrop, drawn as the piece that falls behind this view: laid out at the window's full size and
/// shifted by where this view sits in the window. Every surface that draws it (the sidebar, the content area, the
/// window's own background) shows one continuous background, so the window reads as a single surface rather than a
/// sidebar beside a separate content pane.
struct WindowAlignedBackdrop: View {
    @Environment(\.windowSize) private var window
    var body: some View {
        GeometryReader { p in
            let f = p.frame(in: .global)
            BackdropFill()
                .frame(width: max(window.width, f.maxX), height: max(window.height, f.maxY))
                .offset(x: -f.minX, y: -f.minY)
                .frame(width: p.size.width, height: p.size.height, alignment: .topLeading)
                .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Measures the window once at the root, so `WindowAlignedBackdrop` can line its piece up with the rest.
    func measuresWindow() -> some View {
        modifier(MeasuresWindow())
    }
}
private struct MeasuresWindow: ViewModifier {
    @State private var size: CGSize = .zero
    func body(content: Content) -> some View {
        content
            .environment(\.windowSize, size)
            .background { GeometryReader { p in Color.clear.onAppear { size = p.size }.onChange(of: p.size) { size = $1 } }.ignoresSafeArea() }
    }
}

extension View {
    /// Full screen keeps the toolbar showing (macOS 15). The toolbar keeps its system background: hiding it
    /// (`toolbarBackground(.hidden, for: .windowToolbar)`) turned the corner over the sidebar dark in full screen, and the
    /// window background below shows through the toolbar, in a window and in full screen.
    @ViewBuilder func toolbarInFullScreen() -> some View {
        if #available(macOS 15, *) {
            // The toolbar draws no background of its own, so the one window backdrop shows through it on every screen.
            // macOS otherwise fills it solid grey once the inspector has been collapsed. (The dark corner this used to
            // leave over the sidebar is gone now the sidebar draws the backdrop right up to the top.)
            windowToolbarFullScreenVisibility(.visible).toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else { self }
    }

    /// The backdrop as the window's own background (macOS 15's window container background): it fills the whole
    /// window, title bar and toolbar area included, in a window and in full screen. macOS 14 draws it behind the content.
    @ViewBuilder func windowBackdrop() -> some View {
        Group { if #available(macOS 15, *) { containerBackground(for: .window) { BackdropFill() } } else { background { Backdrop() } } }
            .background { WindowColour() }
    }
}

/// Gives the window the backdrop's colour as soon as its content is attached: macOS shows a new window in its own grey
/// until the first frame of SwiftUI's background is ready.
private struct WindowColour: NSViewRepresentable {
    final class Probe: NSView {
        override func viewWillMove(toWindow w: NSWindow?) { super.viewWillMove(toWindow: w); w?.backgroundColor = Theme.background }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) {}
}

/// Sheets: macOS draws a grey material behind every sheet, which clashes with the app's backdrop and with the cards on
/// it. This swaps the material for the backdrop colour on every sheet the app shows (SwiftUI and AppKit alike), so a
/// sheet looks like a piece of the main window.
@MainActor enum SheetBackdrop {
    static func install() {
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: nil) { n in
            MainActor.assumeIsolated {
                guard let parent = n.object as? NSWindow else { return }
                // `attachedSheet` isn't set yet, but the sheet is made and knows its parent: changed now, before it is
                // drawn, it never shows macOS's grey.
                for w in NSApp.windows where w.sheetParent === parent { apply(w) }
                // Once more when it is attached, for material added late.
                for delay in [0.0, 0.05] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { if let s = parent.attachedSheet { apply(s) } } } }
            }
        }
    }
    static func apply(_ w: NSWindow) {
        guard !(w is NSPanel) else { return } // alerts and open/save panels keep the system look
        w.backgroundColor = Theme.background
        guard let frame = w.contentView?.superview else { return }
        for v in frame.subviews where v is NSVisualEffectView && v !== w.contentView { v.isHidden = true }
    }
}

/// In full screen macOS moves the toolbar into a window of its own, which draws a background view (solid grey) per
/// toolbar section. `toolbarBackgroundVisibility(.hidden, for: .windowToolbar)` hides them, but once the inspector has
/// been collapsed macOS shows the one over the sidebar again, leaving a grey block in the top-left corner. This keeps
/// those background views transparent, so the window's backdrop shows through the toolbar as it does in a window.
@MainActor enum FullScreenToolbar {
    static func keepClear() {
        let c = NotificationCenter.default
        // Entering full screen builds the toolbar window; sweep a few times while it settles.
        c.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { burst() }
        }
        c.addObserver(forName: NSWindow.willExitFullScreenNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { restore() }
        }
        // Revealing the menu bar slides the toolbar window and rebuilds parts of it; sweep while that settles.
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification] {
            c.addObserver(forName: name, object: nil, queue: .main) { n in
                MainActor.assumeIsolated {
                    if let w = n.object as? NSWindow, isToolbarWindow(w) || w.styleMask.contains(.fullScreen) { burst() }
                }
            }
        }
        // Collapsing the inspector or switching screens can bring a background back. The toolbar window itself posts
        // no updates, so the main window's (one per event) drive it, and only while a window is in full screen.
        c.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { n in
            MainActor.assumeIsolated {
                if let w = n.object as? NSWindow, w.styleMask.contains(.fullScreen) { sweep() }
            }
        }
    }
    private static func isToolbarWindow(_ w: NSWindow) -> Bool { String(describing: type(of: w)).contains("ToolbarFullScreen") }
    private static func burst() {
        for delay in [0.0, 0.1, 0.3, 0.6, 1.0] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { sweep() } } }
    }
    static func sweep() {
        CATransaction.begin(); CATransaction.setDisableActions(true) // no fade: the grey must never show, even briefly
        defer { CATransaction.commit() }
        for w in NSApp.windows where isToolbarWindow(w) {
            if let frame = w.contentView?.superview { clear(frame) }
            // Over the sidebar it also adds bare layers (no view of their own) filled solid grey, and a material view
            // it shows when the menu bar is revealed; clear those, leaving the toolbar items' own layers alone.
            if let content = w.contentView {
                for v in content.subviews where v is NSVisualEffectView { keepHidden(v) }
                if let l = content.layer { clearFills(l) }
            }
        }
        // The main window keeps a blur under the toolbar at the top of each column. In full screen the toolbar lives in
        // its own window, so that blur samples nothing and paints a flat grey band; hide it while in full screen.
        for w in NSApp.windows where w.styleMask.contains(.fullScreen) {
            if let frame = w.contentView?.superview { hideTopBlur(frame, windowHeight: frame.bounds.height) }
        }
    }
    private static func clear(_ v: NSView) {
        if String(describing: type(of: v)) == "NSTitlebarBackgroundView" {
            keepHidden(v)
            // Its solid fill is mirrored elsewhere even while the view is hidden, so clear the fill itself.
            if let l = v.layer { keepClear(l) }
            return
        }
        for c in v.subviews { clear(c) }
    }
    private static func clearFills(_ l: CALayer) {
        if let d = l.delegate, String(describing: type(of: d)) == "NSToolbarView" { return }
        if l.backgroundColor?.alpha ?? 0 > 0 { keepClear(l) }
        for s in l.sublayers ?? [] { clearFills(s) }
    }

    // AppKit puts these back on its own schedule (the menu bar reveal animates them back in with no event to sweep on),
    // so each one is watched and undone the moment it changes, until full screen ends.
    private static var watching: [ObjectIdentifier: [NSKeyValueObservation]] = [:]
    private static func keepClear(_ l: CALayer) {
        if l.backgroundColor?.alpha ?? 0 > 0 { l.backgroundColor = .clear }
        let id = ObjectIdentifier(l)
        guard watching[id] == nil else { return }
        watching[id] = [l.observe(\.backgroundColor) { layer, _ in
            guard layer.backgroundColor?.alpha ?? 0 > 0 else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true); layer.backgroundColor = .clear; CATransaction.commit()
        }]
    }
    private static func keepHidden(_ v: NSView) {
        if v.alphaValue != 0 { v.alphaValue = 0 }
        if !v.isHidden { v.isHidden = true }
        let id = ObjectIdentifier(v)
        guard watching[id] == nil else { return }
        watching[id] = [
            v.observe(\.alphaValue) { view, _ in if view.alphaValue != 0 { view.alphaValue = 0 } },
            v.observe(\.isHidden) { view, _ in if !view.isHidden { view.isHidden = true } },
        ]
    }

    private static var hidden: [Weak] = []
    private struct Weak { weak var view: NSView? }
    private static func hideTopBlur(_ v: NSView, windowHeight: CGFloat) {
        let r = v.convert(v.bounds, to: nil)
        guard r.maxY >= windowHeight - 100 else { return } // only the band under the toolbar
        let name = String(describing: type(of: v))
        if (name == "BackdropView" || name == "NSScrollPocket"), r.width >= 150, r.height > 20, r.height <= 100, r.maxY >= windowHeight - 1 {
            if v.alphaValue != 0 { v.alphaValue = 0; hidden.append(Weak(view: v)) }
            return
        }
        for c in v.subviews { hideTopBlur(c, windowHeight: windowHeight) }
    }
    /// Leaving full screen gives the blur back, so content still fades softly under the toolbar in a window.
    static func restore() {
        watching.removeAll() // the toolbar window is torn down; stop watching its parts
        for h in hidden { h.view?.alphaValue = 1 }
        hidden.removeAll()
    }
}

extension View {
    /// The screen's name in the toolbar, lined up with the screen's content (`Metrics.page` from the column's edge)
    /// rather than where macOS puts the window title, a few points further left. `navigationTitle` still names the
    /// window for the Window menu, Mission Control and VoiceOver.
    func screenTitle(_ title: String) -> some View {
        modifier(ScreenTitleModifier(title: title))
    }
}
private struct ScreenTitleModifier: ViewModifier {
    let title: String
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.toolbar(removing: .title).toolbar {
                // A new item whenever the title or the appearance changes: the toolbar kept drawing the first one, so
                // after switching to Light at launch the title stayed white (invisible).
                ToolbarItem(id: "title-\(title)-\(scheme == .dark ? "d" : "l")", placement: .navigation) {
                    ScreenTitle(title: title)
                }.sharedBackgroundVisibility(.hidden)
            }
        } else { content }
        #else
        content
        #endif
    }
}
private struct ScreenTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.title3.weight(.semibold)).lineLimit(1).fixedSize()
            .padding(.leading, Metrics.titleInset)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The toolbar's last control ends in line with the cards below it (macOS 26; earlier systems space items themselves).
    @ViewBuilder func toolbarTrailing() -> some View {
        if #available(macOS 26, *) { padding(.trailing, Metrics.actionsInset) } else { self }
    }
}

extension ToolbarContent {
    /// A toolbar item that draws its own controls, without the shared background macOS 26 puts behind toolbar items.
    @ToolbarContentBuilder func plainToolbarItem() -> some ToolbarContent {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { sharedBackgroundVisibility(.hidden) } else { self }
        #else
        self
        #endif
    }
}

enum ToolbarGap { case flexible, fixed }
/// A gap between toolbar items (macOS 26). Earlier systems keep the system title, which already spaces them.
@ToolbarContentBuilder func toolbarGap(_ kind: ToolbarGap) -> some ToolbarContent {
    #if compiler(>=6.2)
    if #available(macOS 26, *) {
        if kind == .flexible { ToolbarSpacer(.flexible, placement: .primaryAction) } else { ToolbarSpacer(.fixed, placement: .primaryAction) }
    }
    #endif
}

// MARK: Layout

/// Runs small pieces of work one at a time, each in a frame of its own, so a page with a lot on it never holds up a click.
@MainActor enum Frames {
    private static var waiting: [() -> Void] = [], running = false
    /// Placeholders on screen now. One left behind means a page stopped partway.
    fileprivate static var placeholders = 0
    #if DEBUG
    /// The screens in the window now. While one fades into the next, and until the main thread gets to it, the old one is here.
    static var screens: [Section] = []
    #endif
    /// Nothing left to build: the page is complete.
    static var idle: Bool { waiting.isEmpty && !running && placeholders == 0 }
    /// For a failed check: what is still to do.
    static var state: String { "\(waiting.count) waiting, \(running ? "running" : "stopped"), \(placeholders) placeholders" }
    static func next(_ work: @escaping () -> Void) {
        waiting.append(work)
        guard !running else { return }
        running = true; step()
    }
    /// Raises a count a step per frame until it covers `total`, and then for good: what is added later shows at once.
    /// It carries on by itself, because a placeholder that moves down the page only reports appearing the first time.
    static func grow(_ count: Binding<Int>, by step: Int, to total: Int) {
        next {
            // Another one may have got there first: a page that gains sections while it is being built asks again.
            let now = count.wrappedValue
            guard now < total else { if now != .max { count.wrappedValue = .max }; return }
            let n = now + step
            count.wrappedValue = n < total ? n : .max
            if n < total { grow(count, by: step, to: total) }
        }
    }
    private static func step() {
        // Covered or closed, there is no frame to keep free, and macOS slows an app it lets nap: a page would stay half
        // built for seconds. All of it at once, then.
        guard NSApp?.windows.contains(where: { $0.canBecomeMain && $0.occlusionState.contains(.visible) }) ?? false else {
            DispatchQueue.main.async { while !waiting.isEmpty { waiting.removeFirst()() }; running = false }
            return
        }
        // Once the main thread has finished the frame before and is about to rest. A timer alone can come due while
        // that frame is still being drawn, and then both pieces end up in one long one.
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.004) {
                guard !waiting.isEmpty else { running = false; return }
                waiting.removeFirst()(); step()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        CFRunLoopWakeUp(CFRunLoopGetMain()) // it may already be going to sleep, and nothing else might wake it for seconds
    }
}

/// Holds the place of what a page builds next, and asks for it.
private struct StillToCome: View {
    let build: () -> Void
    init(_ build: @escaping () -> Void) { self.build = build }
    var body: some View { Color.clear.frame(height: 1).onAppear { Frames.placeholders += 1; build() }.onDisappear { Frames.placeholders -= 1 } }
}

/// The part of a page below what you look at first, built a frame or so after the rest: the page appears at once
/// instead of waiting for everything on it.
struct Later<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var shown = false
    var body: some View {
        if shown { content } else { StillToCome { Frames.next { shown = true } } }
    }
}

/// A page's sections: the first two in the first frame, then one more per frame, so every screen shows as soon as its
/// top is ready. Before macOS 15 they all come at once.
struct Sections<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var count = 2
    var body: some View {
        if #available(macOS 15, *) {
            Group(subviews: content) { all in
                ForEach(all.prefix(count)) { $0 }
                if count < all.count { StillToCome { Frames.grow($count, by: 1, to: all.count) } }
            }
        } else { content }
    }
}

/// A list's rows, the first screenful at once and the rest a few per frame.
struct InSteps<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var first = 4, step = 3
    @ViewBuilder let row: (Item) -> Row
    @State private var count = 0
    var body: some View {
        let shown = max(first, count)
        ForEach(items.prefix(shown)) { row($0) }
        if shown < items.count { StillToCome { count = shown; Frames.grow($count, by: step, to: items.count) } }
    }
}

/// The width a layout had when it last showed, by name: a page opens in its final shape instead of being laid out
/// for an unknown width first and then again.
@MainActor enum LastWidth { static var of: [String: CGFloat] = [:] }

/// Every scrolling screen: same edge padding, same space between sections.
struct Screen<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.section) { Sections { content } }
                .padding(Metrics.page)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .headerEdge()
        .defaultScrollAnchor(Tour.scene == "sessions" ? .bottom : nil) // the tour's session-chart scene starts at the bottom
    }
}

extension View {
    /// The screen header's edge: content scrolling up stops at a solid band with a fine line under the title, instead of
    /// running under it (macOS 26).
    @ViewBuilder func headerEdge() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.hard, for: .top) } else { self }
        #else
        self
        #endif
    }
    /// Content scrolling under the toolbar fades softly instead of meeting a hard edge (macOS 26).
    @ViewBuilder func softTopEdge() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
        #else
        self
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
        HStack(spacing: 8) {
            Text(title).font(.headline)
            if let count { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
            Spacer()
            if let link {
                Button(action: go) { HStack(spacing: 3) { Text(link); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) } }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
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

/// What a status means, and its colour. Green is healthy, blue is information, orange needs a look, red is critical,
/// grey is idle. Deep, saturated shades on white and bright ones on dark, so no state ever reads washed out.
enum Tone {
    case good, neutral, info, warning, critical
    /// One object each, made once: they are asked for hundreds of times a second, and caches can be keyed by them.
    private static let goodColor = Theme.dyn(0x13823A, 0x34D17A),
        infoColor = Theme.dyn(0x1D5FD6, 0x5B9BFF),
        warningColor = Theme.dyn(0xC24A06, 0xFF9F40),
        criticalColor = Theme.dyn(0xC9241B, 0xFF5F57)
    var color: NSColor {
        switch self {
        case .good: Self.goodColor
        case .neutral: .secondaryLabelColor
        case .info: Self.infoColor
        case .warning: Self.warningColor
        case .critical: Self.criticalColor
        }
    }
    /// The fill behind a tag in this tone.
    var fill: Color { self == .neutral ? Color.primary.opacity(0.08) : Color(nsColor: color).opacity(0.18) }
    /// The outline of a tag in this tone.
    var line: Color { self == .neutral ? Color(nsColor: Theme.controlBorder) : Color(nsColor: color).opacity(0.6) }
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
/// Every animation in the app, in one place, so screens all move the same way: quietly. Nothing bounces or slides
/// for show; changes ease in just enough not to be a hard cut. Use these instead of writing a new animation.
enum Motion {
    /// Changing screens: a short crossfade, under the threshold of feeling like a wait.
    static let screen = Animation.easeOut(duration: 0.15)
    /// Content arriving: loaded data replacing a placeholder, a chart for a new range.
    static let content = Animation.easeOut(duration: 0.2)
    /// Changing a chart's time range: long enough to follow the zoom, never bouncy.
    static let zoom = Animation.smooth(duration: 0.45)
    /// Opening or folding a group: rows slide out from under their heading.
    static let reveal = Animation.smooth(duration: 0.35)
    /// A live figure moving to its new value (bars, rings): eases, never bounces. Off under Reduce Motion.
    static var value: Animation? { reduced ? nil : .easeOut(duration: 0.4) }
    /// The system's Reduce Motion setting, for the layer-drawn charts that SwiftUI's environment doesn't reach.
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Something following your hand, such as the sidebar highlight; no bounce when Reduce Motion is on.
    static func follow(reduced: Bool) -> Animation { reduced ? .easeOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0.15) }
    /// How long a wait lasts before a loading indicator shows, so quick loads never flash one.
    static let loadingDelay: Duration = .milliseconds(350)
}

/// The one loading state: a small spinner and a line saying what is being read. It appears only if the wait is long
/// enough to notice, and fades in like everything else.
struct Loading: View {
    let text: String
    @State private var shown = false
    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(shown ? 1 : 0)
        .task {
            try? await Task.sleep(for: Motion.loadingDelay)
            withAnimation(Motion.content) { shown = true }
        }
    }
}

extension View {
    /// Fades between a screen's states (loading, empty, content) when `phase` changes.
    func fadesBetweenStates<V: Equatable>(_ phase: V) -> some View { animation(Motion.content, value: phase) }
}

/// A choice between a few options: a track with the selected segment highlighted in the accent colour, like the
/// sidebar's current item. The highlight slides to a new choice, and can be dragged from one segment to another and let
/// go on the one wanted. Every segment is the same width, so the highlight lands exactly on it.
struct Segments<T: Hashable, Item: View>: View {
    let options: [T]
    @Binding var selection: T
    var width: CGFloat = 64     // one segment
    var tall: CGFloat? = nil    // one segment's height, when it holds more than a line
    var help: (T) -> String = { _ in "" }
    @ViewBuilder var item: (T, Bool) -> Item
    @State private var dragX: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var size
    var body: some View {
        let height = tall ?? (size == .small || size == .mini ? Metrics.smallControl : Metrics.control) - 6
        let index = options.firstIndex(of: selection) ?? 0
        let maxX = width * CGFloat(max(0, options.count - 1))
        let x = dragX.map { min(max($0, 0), maxX) } ?? width * CGFloat(index)
        ZStack(alignment: .leading) {
            SelectionHighlight(lifted: dragX != nil)
                .frame(width: width, height: height)
                .scaleEffect(dragX != nil ? 1.04 : 1)
                .offset(x: x)
                .animation(Motion.follow(reduced: reduceMotion), value: x)
                .animation(Motion.follow(reduced: reduceMotion), value: dragX != nil)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(options, id: \.self) { o in
                    Button { selection = o } label: {
                        item(o, o == selection).frame(width: width, height: height).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(help(o))
                    .accessibilityAddTraits(o == selection ? .isSelected : [])
                }
            }
        }
        .padding(3)
        .modifier(ControlBox(radius: Metrics.controlRadius + 1))
        .measured("segments")
        // High priority: the segments are buttons, which would otherwise take the press and the drag never starts.
        // A click without movement still reaches the button.
        .highPriorityGesture(DragGesture(minimumDistance: 3)
            .onChanged { v in dragX = v.location.x - 3 - width / 2 }
            .onEnded { v in
                let i = Int(((v.location.x - 3) / width).rounded(.down))
                selection = options[min(max(i, 0), options.count - 1)]
                dragX = nil
            })
    }
}

extension Segments where Item == AnyView {
    /// Text segments, such as time ranges.
    init(_ options: [T], selection: Binding<T>, width: CGFloat = 64, title: @escaping (T) -> String) {
        self.init(options: options, selection: selection, width: width) { o, on in
            AnyView(Text(title(o)).font(.callout.weight(on ? .semibold : .regular)).foregroundStyle(on ? Color.primary : .secondary))
        }
    }
}

/// One figure in a screen's summary strip: a coloured label, the number, and a line under it.
struct SummaryFigure: View {
    let icon: String, title: String, value: String, detail: String, color: NSColor
    @Environment(\.figureInset) private var inset
    init(icon: String, title: String, value: String, detail: String, color: NSColor) {
        self.icon = icon; self.title = title; self.value = value; self.detail = detail; self.color = color
    }
    init(icon: String, title: String, value: String, _ detail: String, _ color: NSColor) {
        self.init(icon: icon, title: title, value: value, detail: detail, color: color)
    }
    /// Colour means state, not category: a figure is tinted only when it is a warning or worse.
    private var alarm: Bool { [Tone.critical.color, Tone.warning.color, Theme.critical].contains(color) }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) { Image(systemName: icon).frame(width: 16, alignment: .leading); Text(title) }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(alarm ? Color(nsColor: color) : .primary)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(inset)
    }
}

/// A screen's figures side by side in one card. A figure that filters the page is a button filling its own column, and
/// the box around the chosen one slides from column to column. Every strip has the same columns, so nothing shifts
/// between screens.
struct FigureStrip<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 4) { content }
            .environment(\.figureInset, Metrics.figureInset)
            .backgroundPreferenceValue(ChosenFigure.self) { chosen in
                GeometryReader { g in
                    if let chosen {
                        let r = g[chosen.frame], shape = RoundedRectangle(cornerRadius: Metrics.radius - 4, style: .continuous)
                        shape.fill(Color.accentColor.opacity(0.10)).overlay(shape.strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
                            .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                            .transition(.opacity)
                    }
                }
                // By which figure, not where it is: the box must not trail behind while the window is resized.
                .animation(Motion.follow(reduced: reduceMotion), value: chosen?.title)
                .accessibilityHidden(true)
            }
            .padding(Metrics.cardPadding - Metrics.figureInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentPanel(cornerRadius: Metrics.radius)
    }
}
/// The figure whose filter is on, and where it is in its strip.
private struct ChosenFigure: PreferenceKey {
    struct Choice { let title: String, frame: Anchor<CGRect> }
    static let defaultValue: Choice? = nil
    static func reduce(value: inout Choice?, nextValue: () -> Choice?) { value = value ?? nextValue() }
}
private struct FigureInset: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    /// The room around each figure in a strip, where its box goes; none for a figure outside one.
    fileprivate var figureInset: CGFloat { get { self[FigureInset.self] } set { self[FigureInset.self] = newValue } }
}

extension SummaryFigure {
    /// Click the figure to show only what it counts (the search field gets the filter); click again for everything.
    /// An empty filter is the "everything" figure.
    func filters(_ query: String, model: Model, what: String) -> some View {
        QueryFigure(figure: self, query: query, model: model, what: what)
    }
    /// The same for a screen with a filter of its own.
    func choice(on: Bool, help: String, action: @escaping () -> Void) -> some View {
        FigureButton(figure: self, on: on, help: help, action: action)
    }
}
private struct QueryFigure: View {
    let figure: SummaryFigure, query: String
    @ObservedObject var model: Model
    let what: String
    var body: some View {
        let on = !query.isEmpty && model.query.trimmingCharacters(in: .whitespaces) == query
        FigureButton(figure: figure, on: on, help: query.isEmpty ? "Show all \(what)" : on ? "Showing only \(what); click to show all" : "Show only \(what) (search \(query))") {
            model.query = on ? "" : query
        }
    }
}
private struct FigureButton: View {
    let figure: SummaryFigure, on: Bool, help: String, action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            figure
                .background(Color.primary.opacity(hovering && !on ? 0.05 : 0), in: RoundedRectangle(cornerRadius: Metrics.radius - 4, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: ChosenFigure.self, value: .bounds) { on ? ChosenFigure.Choice(title: figure.title, frame: $0) : nil }
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A thin bar for how much of the largest one this is, as wide as the room it's given.
struct FillBar: View {
    let fraction: Double, color: NSColor
    var body: some View { FillBarLayer(fraction: fraction, color: color).frame(height: 4).accessibilityHidden(true) }
}
/// Drawn with layers, so the bar easing to its new length costs the app nothing: SwiftUI would lay out and draw the
/// whole screen again for each frame of it.
private struct FillBarLayer: NSViewRepresentable {
    let fraction: Double, color: NSColor
    func makeNSView(context: Context) -> FillBarView { FillBarView() }
    func updateNSView(_ v: FillBarView, context: Context) { v.set(fraction, color) }
}
final class FillBarView: NSView {
    private let track = CALayer(), fill = CALayer()
    private var fraction = 0.0, color = NSColor.controlAccentColor
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fill.anchorPoint = .zero
        layer?.addSublayer(track); layer?.addSublayer(fill)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ p: NSPoint) -> NSView? { nil } // a row's click goes to the row
    func set(_ f: Double, _ c: NSColor) {
        let f = f.isFinite ? min(1, max(0, f)) : 0
        if c != color { color = c; paint() }
        guard f != fraction else { return }
        fraction = f
        let from = fill.presentation()?.bounds.width ?? fill.bounds.width
        place()
        guard window != nil, !Motion.reduced, abs(from - fill.bounds.width) > 0.5 else { return }
        let a = CABasicAnimation(keyPath: "bounds.size.width")
        a.fromValue = from; a.duration = 0.4; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fill.add(a, forKey: "length")
    }
    override func layout() { super.layout(); place() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); paint() }
    override func viewDidChangeEffectiveAppearance() { paint() }
    private func place() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        track.frame = bounds; track.cornerRadius = bounds.height / 2
        fill.position = .zero
        fill.bounds = CGRect(x: 0, y: 0, width: min(bounds.width, max(3, bounds.width * fraction)), height: bounds.height)
        fill.cornerRadius = min(fill.bounds.width, bounds.height) / 2
    }
    private func paint() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
            fill.backgroundColor = color.cgColor
        }
    }
}

/// Nothing to show yet: what would be here, why it isn't, and (optionally) the button that gets it there.
struct Empty<Actions: View>: View {
    let title: String, icon: String, text: String
    @ViewBuilder var actions: Actions
    var body: some View {
        ContentUnavailableView {
            // Explicit styles: the default vibrant ones wash out over the solid backdrop in dark mode.
            Label(title, systemImage: icon).foregroundStyle(.primary)
        } description: {
            Text(text).foregroundStyle(.secondary).frame(maxWidth: 460)
        } actions: {
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension Empty where Actions == EmptyView {
    init(title: String, icon: String, text: String) { self.init(title: title, icon: icon, text: text) { EmptyView() } }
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
        case .memory, .orphan, .exposed, .leftover: .warning
        case .tunnel: .critical
        case .duplicate: .info
        case .unregistered: .neutral
        }
    }
}

/// Every sheet: title on top, content, then actions on the right, on the system's sheet background.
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

extension View {
    /// A Settings tab: its grouped form on the window's background, like the main window.
    func settingsPage() -> some View {
        scrollContentBackground(.hidden)   // the window's backdrop shows through
            .buttonStyle(DevtopButtonStyle(role: .normal)) // Devtop's outlined buttons, not the system's, so Settings matches the app
            .controlSize(.small)
    }
    /// Settings' title bar draws nothing of its own, so the backdrop runs up behind it like the main window's.
    @ViewBuilder func settingsTitleBar() -> some View {
        if #available(macOS 15, *) { toolbarBackgroundVisibility(.hidden, for: .windowToolbar) } else { self }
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
        // The icon as tall as the title and subtitle together, like an app's icon beside its name.
        HStack(spacing: 10) {
            if let icon { Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 32, height: 32) }
            else if let symbol { Image(systemName: symbol).font(.title2).foregroundStyle(.secondary).frame(width: 32, height: 32) }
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

// MARK: Tags, actions and page parts

/// A small capsule with an icon: one fact (HTTPS, a port, "Any subdomain"). Neutral ones are grey; a tone colours it.
struct Chip: View {
    let symbol: String, text: String, tone: Tone
    var help = ""
    init(_ symbol: String, _ text: String, _ tone: Tone, help: String = "") { self.symbol = symbol; self.text = text; self.tone = tone; self.help = help }
    var body: some View {
        Group { if symbol.isEmpty { Text(text) } else { Label(text, systemImage: symbol) } }.font(.caption.weight(.medium)).lineLimit(1)
            .foregroundStyle(tone == .neutral ? Color.secondary : Color(nsColor: tone.color))
            .padding(.horizontal, 7).frame(height: Metrics.tag)
            .background(tone.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(tone.line, lineWidth: 1))
            .measured("tag pill \(text)")
            .help(help)
    }
}

/// Marks a `ChipRow` subview as the "+n" chip shown when n chips are left out.
struct ChipOverflow: LayoutValueKey { static let defaultValue: Int? = nil }

/// Chips on one line, at their natural widths, in order. When the line runs out, the next chip is shortened if at
/// least `minimum` is left and the rest are left out, with the "+n" subview for how many (see `ChipOverflow`), so
/// chips never squash into unreadable slivers and nothing goes missing without a sign.
struct ChipRow: Layout {
    var spacing: CGFloat = 8
    var minimum: CGFloat = 64
    private struct Plan { var widths: [CGFloat]; var more: Int? }
    private func plan(_ width: CGFloat, _ subviews: Subviews) -> Plan {
        let chips = subviews.filter { $0[ChipOverflow.self] == nil }
        var more: [Int: CGFloat] = [:]
        for v in subviews { if let k = v[ChipOverflow.self] { more[k] = v.sizeThatFits(.unspecified).width } }
        let ideals = chips.map { $0.sizeThatFits(.unspecified).width }, n = chips.count
        func tail(_ hidden: Int) -> CGFloat { hidden > 0 ? spacing + (more[hidden] ?? 0) : 0 }
        for k in stride(from: n, through: 0, by: -1) {
            let hidden = n - k
            let base = ideals.prefix(k).reduce(0, +) + spacing * CGFloat(max(0, k - 1))
            guard base + tail(hidden) - (k == 0 && hidden > 0 ? spacing : 0) <= width else { continue }
            if hidden > 0 { // room to show the next one shortened?
                let room = width - base - (k > 0 ? spacing : 0) - tail(hidden - 1)
                if room >= minimum {
                    let w = Array(ideals.prefix(k)) + [min(room, ideals[k])] + Array(repeating: 0, count: hidden - 1)
                    return Plan(widths: w, more: hidden > 1 ? hidden - 1 : nil)
                }
            }
            return Plan(widths: Array(ideals.prefix(k)) + Array(repeating: 0, count: hidden), more: hidden > 0 ? hidden : nil)
        }
        return Plan(widths: Array(repeating: 0, count: n), more: nil)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let h = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        if width.isFinite { return CGSize(width: width, height: h) }
        let p = plan(width, subviews)
        return CGSize(width: p.widths.reduce(0, +) + spacing * CGFloat(max(0, p.widths.filter { $0 > 0 }.count - 1)), height: h)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = plan(b.width, subviews)
        var x = b.minX, i = 0
        let hide = CGPoint(x: -10_000, y: b.midY)
        for v in subviews where v[ChipOverflow.self] == nil {
            let w = p.widths[i]; i += 1
            if w == 0 { v.place(at: hide, anchor: .leading, proposal: .zero); continue }
            v.place(at: CGPoint(x: x, y: b.midY), anchor: .leading, proposal: ProposedViewSize(width: w, height: nil))
            x += w + spacing
        }
        for v in subviews {
            guard let k = v[ChipOverflow.self] else { continue }
            if k == p.more { v.place(at: CGPoint(x: x, y: b.midY), anchor: .leading, proposal: .unspecified) }
            else { v.place(at: hide, anchor: .leading, proposal: .zero) }
        }
    }
}

/// Chips that wrap onto more lines when there isn't room.
struct FlowChips<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { FlowLayout(spacing: 6) { content } }
}
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > w { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing; row = max(row, s.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, w), height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > b.minX, x + s.width > b.maxX { x = b.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

/// A small card for one thing to do: an icon, a name, a line about it, and its action pinned to the bottom, so tiles
/// side by side line their buttons up.
struct ActionTile<Action: View>: View {
    let icon: NSImage?, name: String, detail: String
    @ViewBuilder var action: Action
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let icon { Image(nsImage: icon) }
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                action
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }
}

/// A status in a capsule with a dot: "● Running", "● Stopped". A `Chip` is for facts; this is for state.
struct StatusTag: View {
    let text: String, tone: Tone
    init(_ text: String, _ tone: Tone) { self.text = text; self.tone = tone }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color(nsColor: tone.color)).frame(width: 6, height: 6)
            Text(text)
        }
        .font(.caption.weight(.medium)).lineLimit(1)
        .foregroundStyle(tone == .neutral ? Color.secondary : Color(nsColor: tone.color))
        .padding(.horizontal, 8).frame(height: Metrics.tag)
        .background(tone.fill, in: Capsule())
        .overlay(Capsule().strokeBorder(tone.line, lineWidth: 1))
        .measured("tag status \(text)")
        .accessibilityElement(children: .combine)
    }
}

/// A port in a small outlined box, monospaced: "4000", with a lock for HTTPS. `label` names what it is ("SMTP").
struct PortTag: View {
    let port: UInt16
    var secure = false
    var label: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if secure { Image(systemName: "lock.shield").font(.system(size: 10, weight: .medium)) }
            if let label { Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
            Text(verbatim: "\(port)").font(.caption.monospaced().weight(.medium))
        }
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 6).frame(height: Metrics.tag)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder)))
        .measured("tag port \(port)")
        .fixedSize()
        .help(secure ? "Port \(port), HTTPS" : "Port \(port)")
    }
}

/// What an action does to things, and so how it looks.
enum ActionRole { case normal, primary, start, destructive }

/// An action with its name next to its icon: "Open", "Logs", "Editor". The everyday button on cards and page headers;
/// a bare `IconButton` is only for rows where the icon alone is obvious.
struct ActionButton: View {
    let title: String, symbol: String
    var role: ActionRole = .normal
    let action: () -> Void
    init(_ title: String, symbol: String, role: ActionRole = .normal, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.role = role; self.action = action
    }
    @Environment(\.compactActions) private var compact
    var body: some View {
        let b = Button(action: action) {
            if compact { Image(systemName: symbol).frame(minWidth: 16) } else { Label(title, systemImage: symbol).lineLimit(1).fixedSize() }
        }
        .help(compact ? title : "")
        .accessibilityLabel(title)
        return Group { switch role {
        case .normal: b.secondaryAction()
        case .primary: b.primaryAction()
        case .start: b.startAction()
        case .destructive: b.destructiveAction()
        } }
    }
}

private struct CompactActionsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Set when a row of `ActionButton`s has no room for their labels: they show only their icons, named in help.
    var compactActions: Bool {
        get { self[CompactActionsKey.self] }
        set { self[CompactActionsKey.self] = newValue }
    }
}

/// "…": the rest of an item's actions, so a card shows only its main two or three.
struct MoreMenu<Items: View>: View {
    var help = "More"
    @Environment(\.controlSize) private var size
    @ViewBuilder var items: Items
    var body: some View {
        let small = size == .small || size == .mini
        let side = small ? Metrics.smallControl : Metrics.control
        Menu { items } label: { Image(systemName: "ellipsis").font(.callout.weight(.semibold)).foregroundStyle(.secondary) }
            .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden)
            .frame(width: side, height: side)
            .modifier(ControlBox(radius: small ? 6 : Metrics.controlRadius))
            .measured("more")
            .contentShape(Rectangle())
            .help(help).accessibilityLabel(help)
    }
}

/// An icon-only action in a square outlined box, for the end of a table row: stop, restart, open. The help text is
/// its accessibility label.
struct SquareIconButton: View {
    let symbol: String, help: String
    var tone: Tone? = nil
    let action: () -> Void
    init(_ symbol: String, _ help: String, tone: Tone? = nil, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.tone = tone; self.action = action
    }
    @Environment(\.controlSize) private var size
    @State private var hovering = false
    var body: some View {
        let small = size == .small || size == .mini
        let side = small ? Metrics.smallControl : Metrics.control
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: small ? 11 : 13, weight: .medium))
                .foregroundStyle(tone.map { Color(nsColor: $0.color) } ?? (hovering ? Color.primary : Color.secondary))
                .frame(width: side, height: side)
                .background(Color.primary.opacity(hovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: small ? 6 : Metrics.controlRadius))
                .modifier(ControlBox(radius: small ? 6 : Metrics.controlRadius))
                .measured("icon \(symbol)")
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help(help).accessibilityLabel(help)
    }
}

/// A search box inside a screen (the toolbar's is for the whole app): magnifier, text, and a clear button.
struct SearchInput: View {
    let prompt: String
    @Binding var text: String
    init(_ prompt: String, text: Binding<String>) { self.prompt = prompt; _text = text }
    @Environment(\.controlSize) private var size
    var body: some View {
        let small = size == .small || size == .mini
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).help("Clear").accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, small ? 7 : 9).frame(height: small ? Metrics.smallControl : Metrics.control)
        .modifier(ControlBox(radius: small ? 6 : Metrics.controlRadius))
        .measured("search")
        .frame(maxWidth: 260)
    }
}

/// The top of an item's own page: its icon, name and state, a line of facts as tags, and its actions in a row below.
struct DetailHeader<Facts: View, Actions: View>: View {
    var icon: NSImage? = nil
    /// A second, smaller logo on the icon's corner: the other framework of a two-part project.
    var badge: NSImage? = nil
    var symbol: String? = nil
    let title: String
    var status: (String, Tone)? = nil
    @ViewBuilder var facts: Facts
    @ViewBuilder var actions: Actions
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                if let icon { LogoStack(main: icon, badge: badge, side: 48) }
                else if let symbol { Image(nsImage: Icons.symbolTile(symbol, side: 48, color: Tone.info.color)) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text(title).font(.title2.weight(.semibold)).lineLimit(1)
                        if let status { StatusTag(status.0, status.1) }
                    }
                    FlowChips { facts }
                }
                Spacer(minLength: 0)
            }
            Divider()
            // Labels when they fit; on a narrow window, the same buttons as icons rather than cut-off words.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }
                HStack(spacing: 8) { actions }.environment(\.compactActions, true)
            }
        }
        .card()
    }
}

/// One line of an "At a glance" list: an icon, what it is, its value, and a chevron when it opens something.
struct GlanceRow: View {
    static func middle(_ s: String, _ max: Int) -> String {
        guard s.count > max else { return s }
        // Keep the end (" · 2 changed") whole and shorten what comes before it.
        if let r = s.range(of: " · ", options: .backwards) {
            let tail = String(s[r.lowerBound...]), head = String(s[..<r.lowerBound])
            let room = max - tail.count - 1
            if room > 6, head.count > room { return head.prefix(room / 2) + "…" + head.suffix(room - room / 2) + tail }
        }
        return s.prefix(max / 2) + "…" + s.suffix(max - max / 2 - 1)
    }
    let symbol: String, title: String
    var value: String? = nil
    var tone: Tone? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        let row = HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            Text(title)
            Spacer(minLength: 8)
            if let value {
                // One value per line when there are several; one long value loses its middle, never breaks mid-word.
                // A long branch name loses its middle, so the count after it stays readable.
                if let tone { StatusTag(Self.middle(value, 34), tone).help(value) } else {
                    Text(value).foregroundStyle(.secondary).monospacedDigit().multilineTextAlignment(.trailing)
                        .lineLimit(value.contains("\n") ? 4 : 1).truncationMode(.middle)
                }
            }
            if action != nil { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .font(.callout).frame(minHeight: Metrics.tag).padding(.vertical, 7).contentShape(Rectangle())
        if let action { Button(action: action) { row }.buttonStyle(.plain) } else { row }
    }
}

/// A list beside the details of its selected item: the list takes the room, the details a fixed column on the right.
struct ListDetail<List: View, Detail: View>: View {
    var detailWidth: CGFloat = 320
    @ViewBuilder var list: List
    @ViewBuilder var detail: Detail
    var body: some View {
        // Side by side when both fit; on a narrow window the details go under the list.
        SideColumn(side: detailWidth, minMain: 440) {
            list.frame(maxWidth: .infinity, alignment: .topLeading)
            detail.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// A card with a header row: its title, a grey count or detail, and a link on the right ("Manage services ›"), then a
/// line and the content. Rows inside are separated with `RowDivider`.
struct SectionCard<Content: View, Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var link: String? = nil
    var go: () -> Void = {}
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Centred, not on the text's baseline: links, buttons and menus beside the title all sit level with it.
            HStack(spacing: 8) {
                Text(title).font(.headline)
                if let detail { Text(detail).foregroundStyle(.secondary).monospacedDigit() }
                Spacer(minLength: 8)
                trailing.controlSize(.small) // one size for a card's own controls
                if let link {
                    Button(action: go) { HStack(spacing: 3) { Text(link); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) } }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: Metrics.smallControl) // the same height with and without controls, so cards side by side line up
            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 10)
            RowDivider()
            content.frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentPanel(cornerRadius: Metrics.radius)
    }
}
extension SectionCard where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, link: String? = nil, go: @escaping () -> Void = {}, @ViewBuilder content: () -> Content) {
        self.title = title; self.detail = detail; self.link = link; self.go = go; trailing = EmptyView(); self.content = content()
    }
}

/// The fine line between rows in a card and under the screen header.
struct RowDivider: View {
    var body: some View { Rectangle().fill(Color(nsColor: Theme.divider)).frame(height: 1) }
}

/// One column heading in a `ColumnHeader`: its title and the width it takes (nil fills the room left).
struct ColumnSpec: Identifiable {
    let title: String
    var width: CGFloat? = nil
    var alignment: Alignment = .leading
    var id: String { title }
}

/// The heading row of a list laid out as a table: small grey column titles over a line.
struct ColumnHeader: View {
    let columns: [ColumnSpec]
    var trailing: CGFloat = 0 // room for the row actions on the right
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ForEach(columns) { c in
                    Text(c.title).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                        .frame(maxWidth: c.width == nil ? .infinity : nil, alignment: c.alignment)
                        .frame(width: c.width, alignment: c.alignment)
                }
                if trailing > 0 { Color.clear.frame(width: trailing, height: 1) }
            }
            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding - 1)
            RowDivider()
        }
    }
}

/// One row of a table-like list: highlighted on hover and when selected, with a line under it.
struct HoverRow<Content: View>: View {
    var selected = false
    var last = false
    var action: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @State private var hovering = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) { content }.smallControls()
                .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(selected ? 0.07 : hovering ? 0.035 : 0))
                .contentShape(Rectangle())
                .onTapGesture { action?() }
                .onHover { hovering = $0 }
            if !last { RowDivider() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Quiet supporting facts under a figure or row: "User 12% · System 6% · 10 cores".
/// Labels are tertiary and values secondary, so the line adds detail without adding weight.
struct FactLine: View {
    let facts: [(String, String)]
    init(_ facts: [(String, String)]) { self.facts = facts.filter { !$0.1.isEmpty } }
    var body: some View {
        // As many facts as fit, dropping from the end, so a narrow window never widens the row.
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: facts.count, through: 1, by: -1)), id: \.self) { n in line(Array(facts.prefix(n))) }
            Color.clear.frame(width: 0, height: 1)
        }
        .font(.caption)
        .lineLimit(1)
    }
    private func line(_ shown: [(String, String)]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, f in
                HStack(spacing: 4) {
                    if !f.0.isEmpty { Text(f.0).foregroundStyle(.tertiary) }
                    Text(f.1).foregroundStyle(.secondary).monospacedDigit()
                }
                .fixedSize()
            }
        }
    }
}

/// The main content beside a fixed side column, such as a page's "At a glance": side by side when there is room for
/// both, the side column under the content on a narrow window. Two subviews: the content, then the column.
struct SideColumn: Layout {
    var side: CGFloat = 340
    var minMain: CGFloat = 520
    var spacing: CGFloat = Metrics.gap
    private func wide(_ width: CGFloat) -> Bool { width >= minMain + side + spacing }
    /// Heights of the two by the page's width. The stacks around this ask for the same width several times over (at no
    /// height, any height and the real one), and each answer means laying out everything in both columns.
    struct Cache { var heights: [CGFloat: (main: CGFloat, side: CGFloat)] = [:] }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ c: inout Cache, subviews: Subviews) { c = Cache() }
    private func heights(_ width: CGFloat, _ v: Subviews, _ c: inout Cache) -> (main: CGFloat, side: CGFloat) {
        if let h = c.heights[width] { return h }
        let w = wide(width)
        let h = (main: v[0].sizeThatFits(.init(width: w ? width - side - spacing : width, height: nil)).height,
                 side: v[1].sizeThatFits(.init(width: w ? side : width, height: nil)).height)
        c.heights[width] = h
        return h
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let width = proposal.width ?? (minMain + side + spacing), h = heights(width, subviews, &cache)
        return CGSize(width: width, height: wide(width) ? max(h.main, h.side) : h.main + spacing + h.side)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 2 else { return }
        if wide(b.width) {
            let mw = b.width - side - spacing
            subviews[0].place(at: b.origin, proposal: .init(width: mw, height: nil))
            subviews[1].place(at: CGPoint(x: b.minX + mw + spacing, y: b.minY), proposal: .init(width: side, height: nil))
        } else {
            let main = heights(b.width, subviews, &cache).main
            subviews[0].place(at: b.origin, proposal: .init(width: b.width, height: nil))
            subviews[1].place(at: CGPoint(x: b.minX, y: b.minY + main + spacing), proposal: .init(width: b.width, height: nil))
        }
    }
}

/// A menu button's label in a row of `ActionButton`s: its icon and title, or just the icon when the row is compact.
struct ActionLabel: View {
    let title: String, symbol: String
    @Environment(\.compactActions) private var compact
    var body: some View {
        if compact { Image(systemName: symbol).frame(minWidth: 16).accessibilityLabel(title) } else { Label(title, systemImage: symbol).lineLimit(1).fixedSize() }
    }
}

/// What a "Worth a look" note offers to do. `focus` is the screen's own (History shows that project).
enum NoteAction: Equatable {
    case project(String), processes, focus(String), reveal(String), copy(String)
    var title: String {
        switch self {
        case .project: "Show Project"
        case .processes: "Show Processes"
        case .focus: "Show Its History"
        case .reveal: "Show in Finder"
        case .copy: "Copy Command"
        }
    }
}

/// One "Worth a look" note: its icon and text, and its action on the right when it has one. The same on every screen.
struct NoteRow: View {
    let note: ProjectAnalysis.Note
    let model: Model
    var focus: (String) -> Void = { _ in }
    var body: some View {
        HStack(spacing: 10) {
            Label { Text(note.text).fixedSize(horizontal: false, vertical: true).help(note.detail ?? "") } icon: { Image(systemName: note.icon).foregroundStyle(Color(nsColor: note.tone.color)) }
            Spacer(minLength: 8)
            if let a = note.action {
                Button(a.title) { run(a) }.secondaryAction().controlSize(.small)
            }
        }
        .frame(minHeight: Metrics.smallControl)
    }
    private func run(_ a: NoteAction) {
        switch a {
        case .project(let root): model.openProject(root)
        case .processes: model.show(.processes)
        case .focus(let p): focus(p)
        case .reveal(let path): NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .copy(let text): Format.copy(text)
        }
    }
}

/// "Worth a look" on every screen: the same card as Overview's, one note to a row with its one action, a grey count,
/// and a calm line when there is nothing to say.
struct NotesCard: View {
    let notes: [ProjectAnalysis.Note]
    let model: Model
    var focus: (String) -> Void = { _ in }
    /// Shown above the notes while something is still being worked out ("Scanning…").
    var working: String? = nil
    var body: some View {
        // "All is well" is not worth a card: it appears only when a note needs a look, or while still working it out.
        if working != nil || notes.contains(where: { $0.tone != .good }) { card }
    }
    private var card: some View {
        SectionCard("Worth a look", detail: notes.filter { $0.tone != .good }.isEmpty ? nil : "\(notes.filter { $0.tone != .good }.count)") {
            VStack(spacing: 0) {
                if let working {
                    Label(working, systemImage: "magnifyingglass").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                    if notes.contains(where: { $0.tone != .good }) { RowDivider() }
                }
                if notes.isEmpty && working == nil {
                    Label("Everything looks normal", systemImage: "checkmark.circle").foregroundStyle(Color(nsColor: Tone.good.color))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
                }
                // An "all is well" line is never worth a row: the card is here for the others.
                let shown = notes.filter { $0.tone != .good }
                ForEach(shown) { n in
                    NoteRow(note: n, model: model, focus: focus)
                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                    if n.id != shown.last?.id { RowDivider() }
                }
            }
        }
    }
}

/// "Show All 42" under a list that is cut short, the same everywhere.
struct ShowAllButton: View {
    let count: Int
    var expanded = false
    let action: () -> Void
    var body: some View {
        Button { withAnimation(Motion.content) { action() } } label: {
            Text(expanded ? "Show Fewer" : "Show All \(count)").frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Color.accentColor).padding(.vertical, 10)
    }
}

extension View {
    /// The same keys for every table: ↑ and ↓ move the selection, Return or Space opens the selected row, ⌫ runs the
    /// row's delete or stop action (which asks first where that matters). Click the table, or Tab to it, to use them.
    func tableKeys<ID: Hashable>(_ ids: [ID], selection: Binding<ID?>, open: ((ID) -> Void)? = nil, delete: ((ID) -> Void)? = nil) -> some View {
        modifier(TableKeys(ids: ids, selection: selection, open: open, delete: delete))
    }
}
private struct TableKeys<ID: Hashable>: ViewModifier {
    let ids: [ID]
    @Binding var selection: ID?
    let open: ((ID) -> Void)?, delete: ((ID) -> Void)?
    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.return) { run(open) }
            .onKeyPress(.space) { run(open) }
            .onKeyPress(.delete) { run(delete) }
            .onKeyPress(.deleteForward) { run(delete) }
    }
    private func move(_ by: Int) -> KeyPress.Result {
        guard !ids.isEmpty else { return .ignored }
        let i = selection.flatMap { ids.firstIndex(of: $0) }
        selection = ids[min(max(0, (i.map { $0 + by }) ?? (by > 0 ? 0 : ids.count - 1)), ids.count - 1)]
        return .handled
    }
    private func run(_ f: ((ID) -> Void)?) -> KeyPress.Result {
        guard let f, let s = selection, ids.contains(s) else { return .ignored }
        f(s); return .handled
    }
}

/// A column edge to drag: the pointer turns into a resize arrow over it, and the width stays between the bounds.
struct ResizeHandle: View {
    @Binding var width: Double
    var range: ClosedRange<Double>
    @State private var start: Double?
    var body: some View {
        Color.clear.frame(width: 8).contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    let from = start ?? width
                    start = from
                    width = min(max(from + g.translation.width, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in start = nil })
            .help("Drag to resize")
            .accessibilityHidden(true)
    }
}

/// A logo tile, with a second logo on its lower corner when the project is made of two (Next.js with Laravel).
struct LogoStack: View {
    let main: NSImage
    var badge: NSImage? = nil
    let side: CGFloat
    var body: some View {
        Image(nsImage: main).resizable().interpolation(.high).frame(width: side, height: side)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(nsImage: badge).resizable().interpolation(.high).frame(width: side * 0.5, height: side * 0.5)
                        .padding(2).background(Color(nsColor: Theme.card), in: RoundedRectangle(cornerRadius: side * 0.16))
                        .offset(x: side * 0.16, y: side * 0.16)
                }
            }
            .padding(.trailing, side * 0.1) // also without a badge, so names beside logos line up from card to card
    }
    /// The first two different logos among a project's frameworks: the main one at full size, the second as a badge.
    static func logos(_ fw: [Framework], side: CGFloat) -> (NSImage?, NSImage?) {
        var slugs: [String] = []
        for f in fw { if let l = f.logo, !slugs.contains(l) { slugs.append(l) } }
        let main = slugs.first.flatMap { Icons.logoTile($0, side: side) }
        let badge = main == nil ? nil : slugs.dropFirst().first.flatMap { Icons.logoTile($0, side: side / 2) }
        return (main, badge)
    }
}

// MARK: Step-by-step sheets and feature rows

/// Where a step-by-step sheet is: one short bar per step, filled up to the current one, and "2 of 6".
/// Read out as "Step 2 of 6: Your projects".
struct StepIndicator: View {
    let steps: [String]
    let current: Int
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule().fill(i <= current ? Color.accentColor : Color.primary.opacity(0.12))
                        .frame(width: i == current ? 28 : 16, height: 4)
                }
            }
            Text("\(current + 1) of \(steps.count)").font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
        }
        .animation(Motion.content, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(steps.count): \(steps.indices.contains(current) ? steps[current] : "")")
    }
}

/// A sheet that walks through a few steps (the welcome): the step indicator, a title and a line under it, the step's
/// content in a fixed area (so the buttons stay put from step to step), then a quiet action on the left and the
/// step's buttons on the right.
struct StepFrame<Content: View, Leading: View, Trailing: View>: View {
    let steps: [String]
    let current: Int
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepIndicator(steps: steps, current: current).padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.bottom, 16)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            RowDivider().padding(.top, 14)
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 8)
                trailing
            }
            .padding(.top, 14)
        }
        .padding(Metrics.page)
    }
}

/// A square tile with a symbol in a strong colour on a tinted, outlined ground: the mark beside a feature's name.
struct FeatureIcon: View {
    let symbol: String
    var tint: NSColor = .controlAccentColor
    var side: CGFloat = 32
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.25, style: .continuous)
        Image(systemName: symbol).font(.system(size: side * 0.44, weight: .semibold)).foregroundStyle(Color(nsColor: tint))
            .frame(width: side, height: side)
            .background(Color(nsColor: tint).opacity(0.16), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: tint).opacity(0.5), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// One feature: its icon, a name and a line or two about it, with an optional control or action on the right
/// (a switch, a Show button). Used by the welcome, What's New and Getting started.
struct FeatureRow<Trailing: View>: View {
    let symbol: String
    var tint: NSColor = .controlAccentColor
    let title: String
    var text: String? = nil
    var dimmed = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            FeatureIcon(symbol: symbol, tint: tint).opacity(dimmed ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(dimmed ? .secondary : .primary)
                if let text { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .accessibilityElement(children: .contain)
    }
}
extension FeatureRow where Trailing == EmptyView {
    init(symbol: String, tint: NSColor = .controlAccentColor, title: String, text: String? = nil, dimmed: Bool = false) {
        self.init(symbol: symbol, tint: tint, title: title, text: text, dimmed: dimmed) { EmptyView() }
    }
}
