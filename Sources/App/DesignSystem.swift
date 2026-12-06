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
    static let titleInset: CGFloat = 15 // the toolbar title's extra lead, so it starts where the screen's content does
}

// MARK: Surfaces
//
// Liquid Glass throughout: the system draws it for the sidebar, toolbar, popovers, menus and controls; Devtop adds it
// to cards, sheets, Settings and the palette, all over one soft backdrop that the glass refracts. Screens never style surfaces or controls themselves;
// they use `card()`, `well()`, `primaryAction()`, `secondaryAction()`, `TextInput`, `MenuPicker` and `IconButton`.
// The `compiler` checks let the project build with Xcode 16, whose SDK has no glass APIs.

extension View {
    /// A content card: a material panel over the backdrop. Every card looks the same; state shows in its pills and
    /// icons, not its outline. `tint` is accepted for older call sites and ignored. `fill` stretches it to match grid neighbours.
    func card(_ tint: NSColor? = nil, fill: Bool = false) -> some View {
        padding(Metrics.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
            .contentPanel(cornerRadius: Metrics.radius)
    }

    /// The glass behind a card: Liquid Glass on macOS 26 (applied to the card itself, so its content stays on top),
    /// a within-window material before that. It refracts Devtop's own backdrop, never the desktop, and is never tinted.
    @ViewBuilder func contentPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        modifier(Frosted(shape: shape))
    }

    /// A floating control surface (the ⌘K palette, the range control): Liquid Glass on macOS 26, a material before that.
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
        background { ContentMaterial(material: .popover).clipShape(RoundedRectangle(cornerRadius: r, style: .continuous)) }
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    /// A recessed area inside a card for text that scrolls: logs, command output.
    func well() -> some View {
        background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// The main action of a card or sheet: the system's prominent glass button, capsule-shaped.
    @ViewBuilder func primaryAction() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { buttonStyle(.glassProminent).buttonBorderShape(.capsule) } else { buttonStyle(.borderedProminent).buttonBorderShape(.capsule) }
        #else
        buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        #endif
    }
    /// Every other text button: the system's glass button, capsule-shaped.
    @ViewBuilder func secondaryAction() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { buttonStyle(.glass).buttonBorderShape(.capsule) } else { buttonStyle(.bordered).buttonBorderShape(.capsule) }
        #else
        buttonStyle(.bordered).buttonBorderShape(.capsule)
        #endif
    }

    /// Stopping or removing something: glass tinted red, so it reads as the action with consequences.
    @ViewBuilder func destructiveAction() -> some View { tintedAction(Tone.critical.color) }
    /// Starting something: glass tinted green.
    @ViewBuilder func startAction() -> some View { tintedAction(Tone.good.color) }
    @ViewBuilder private func tintedAction(_ c: NSColor) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            // The label carries the colour; the glass takes a little of it too (on its own it barely shows on small buttons).
            buttonStyle(.glass(.regular.tint(Color(nsColor: c).opacity(0.18)))).buttonBorderShape(.capsule).foregroundStyle(Color(nsColor: c))
        } else { buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color(nsColor: c)) }
        #else
        buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color(nsColor: c))
        #endif
    }
    /// A dropdown: a glass capsule that opens a Liquid Glass menu below it (not the old pop-up over the button).
    @ViewBuilder func glassMenu() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            // Real Liquid Glass on the control itself (a glass button style on a menu came out as a flat dark capsule),
            // as tall as the sliding glass segments it sits beside, and lighting up under the pointer.
            menuStyle(.button).buttonStyle(.borderless).menuIndicator(.visible)
                .padding(.horizontal, 14).frame(height: 36)
                .glassEffect(.regular.interactive(), in: .capsule)
                .fixedSize()
        }
        else { menuStyle(.button).buttonStyle(.bordered).buttonBorderShape(.capsule).menuIndicator(.visible).fixedSize() }
        #else
        menuStyle(.button).buttonStyle(.bordered).buttonBorderShape(.capsule).menuIndicator(.visible).fixedSize()
        #endif
    }

    /// The one text field look: the system's standard field.
    func inputField() -> some View { textFieldStyle(.roundedBorder) }
}

/// Frosted glass: Liquid Glass with a light white frosting and a fine highlight along the top edge, so a card reads as a
/// pane of frosted glass in both appearances. Before macOS 26, a within-window material with the same edge.
struct Frosted: ViewModifier {
    let shape: RoundedRectangle
    @Environment(\.colorScheme) private var scheme
    /// Settings › General › Glass: 0 is clear glass, 1 is fully frosted.
    @AppStorage(GlassStyle.frostKey) private var frost = GlassStyle.defaultFrost
    func body(content: Content) -> some View {
        // 0: a crystal-clear pane (the default). Up to 0.15: Apple's clear glass. Up to 0.3: plain regular glass. 0.3…1: a growing white frosting
        // and a fine highlight along the top edge.
        let dark = scheme == .dark, f = min(1, max(0, frost)), extra = max(0, (f - GlassStyle.plainFrost) / (1 - GlassStyle.plainFrost))
        let edge = LinearGradient(colors: [Color.white.opacity((dark ? 0.22 : 0.75) * extra), Color.white.opacity((dark ? 0.04 : 0.2) * extra)], startPoint: .top, endPoint: .bottom)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            if f < 0.05 {
                // The clearest end: a crystal pane with no frosting, just a faint wash and a bright glass edge.
                let crystal = LinearGradient(colors: [Color.white.opacity(dark ? 0.32 : 0.8), Color.white.opacity(dark ? 0.06 : 0.25)], startPoint: .top, endPoint: .bottom)
                // Light mode: white on a near-white backdrop disappears, so the pane is whiter, sits on a soft shadow
                // and has a faint dark hairline under its bright edge.
                content.background {
                    shape.fill(Color.white.opacity(dark ? 0.035 : 0.6))
                        .shadow(color: .black.opacity(dark ? 0 : 0.1), radius: 12, y: 4)
                }
                .overlay { if !dark { shape.strokeBorder(Color.black.opacity(0.1), lineWidth: 1) } }
                .overlay(shape.strokeBorder(crystal, lineWidth: 1))
            } else {
                content.glassEffect(f < 0.15 ? .clear : .regular.tint(extra > 0 ? Color.white.opacity((dark ? 0.16 : 0.7) * extra) : nil), in: shape)
                    .overlay { if !dark { shape.strokeBorder(Color.black.opacity(0.1), lineWidth: 1) } }
                    .overlay(shape.strokeBorder(edge, lineWidth: 1))
            }
        } else { fallback(content, edge) }
        #else
        fallback(content, edge)
        #endif
    }
    private func fallback(_ content: Content, _ edge: LinearGradient) -> some View {
        content.background { ContentMaterial().clipShape(shape) }.overlay(shape.strokeBorder(edge, lineWidth: 1))
    }
}

/// The glass setting shared by the cards and the preview in Settings.
enum GlassStyle {
    static let frostKey = "glassFrost"
    /// Where plain regular glass sits on the slider; frosting starts above it.
    static let plainFrost = 0.3
    /// The default: clear glass over the colourful background.
    static let defaultFrost = 0.0
    static let backdropKey = "backdrop", neutral = "neutral", colourful = "colourful", defaultBackdrop = colourful
    /// How strong the colourful background's glows are: 0 subtle, 1 vivid. Light and dark each keep their own;
    /// dark starts fully subtle, so the window is calm at night.
    static let glowKey = "glow", defaultGlow = 0.6
    static let glowDarkKey = "glowDark", defaultGlowDark = 0.0
    static func glow(dark: Bool) -> Double {
        let d = UserDefaults.standard
        return dark ? d.object(forKey: glowDarkKey) as? Double ?? defaultGlowDark : d.object(forKey: glowKey) as? Double ?? defaultGlow
    }
}

/// Settings › General: how frosted the glass cards are, with a live preview over the app's backdrop.
struct GlassSetting: View {
    @AppStorage(GlassStyle.frostKey) private var frost = GlassStyle.defaultFrost
    @AppStorage(GlassStyle.backdropKey) private var backdrop = GlassStyle.defaultBackdrop
    @AppStorage(GlassStyle.glowKey) private var glowLight = GlassStyle.defaultGlow
    @AppStorage(GlassStyle.glowDarkKey) private var glowDark = GlassStyle.defaultGlowDark
    @Environment(\.colorScheme) private var scheme
    /// The slider sets the background for the mode Devtop is showing now.
    private var glow: Binding<Double> { scheme == .dark ? $glowDark : $glowLight }
    private var isDefault: Bool {
        abs(frost - GlassStyle.defaultFrost) < 0.01 && backdrop == GlassStyle.defaultBackdrop
            && abs(glowLight - GlassStyle.defaultGlow) < 0.01 && abs(glowDark - GlassStyle.defaultGlowDark) < 0.01
    }
    var body: some View {
        SwiftUI.Section {
            Picker("Background", selection: $backdrop) {
                Text("Colourful").tag(GlassStyle.colourful)
                Text("Neutral").tag(GlassStyle.neutral)
            }
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    Backdrop()
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Preview", systemImage: "square.stack.3d.up").font(.headline)
                            Text("Cards look like this.").foregroundStyle(.secondary)
                            Text(":4000 · shop-web").font(.system(.body, design: .monospaced))
                        }.card()
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Network", systemImage: "wifi").foregroundStyle(Color(nsColor: Tone.warning.color))
                            Text("Running").foregroundStyle(Color(nsColor: Tone.good.color))
                            Text("Public").foregroundStyle(Color(nsColor: Tone.critical.color))
                        }.font(.callout.weight(.medium)).card()
                    }.padding(14)
                }
                .frame(height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
                HStack(spacing: 10) {
                    Text("Clear").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $frost, in: 0...1) { Text("Glass") }.labelsHidden()
                    Text("Frosted").font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Glass")
                HStack(spacing: 10) {
                    Text("Subtle").font(.caption).foregroundStyle(.secondary)
                    Slider(value: glow, in: 0...1) { Text("Glow") }.labelsHidden()
                    Text("Vivid").font(.caption).foregroundStyle(.secondary)
                }
                .disabled(backdrop != GlassStyle.colourful)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Background glow")
                .accessibilityValue("\(Int((glow.wrappedValue * 100).rounded())) percent")
                .accessibilityValue(frost < 0.1 ? "Clear" : abs(frost - GlassStyle.defaultFrost) < 0.01 ? "Default" : "\(Int((frost * 100).rounded())) percent")
            }
        } header: { Text("Glass and background") } footer: {
            HStack {
                Text("The first slider sets how clear the glass is, the second how strong the colourful background glows. Neutral keeps every card the same colour. Changes show straight away.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Default") { frost = GlassStyle.defaultFrost; backdrop = GlassStyle.defaultBackdrop; glowLight = GlassStyle.defaultGlow; glowDark = GlassStyle.defaultGlowDark }.font(.caption).buttonStyle(.link)
                    .disabled(isDefault)
            }
        }
        // The widgets take the same look (Settings › General › Widgets).
        .onChange(of: backdrop) { WidgetFeed.refresh() }
        .onChange(of: frost) { WidgetFeed.refresh() }
        .onChange(of: glowLight) { WidgetFeed.refresh() }
        .onChange(of: glowDark) { WidgetFeed.refresh() }
    }
}

/// A standard macOS material for the content layer, blended within the window so only the app's own backdrop shows through.
struct ContentMaterial: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .contentBackground
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material; v.blendingMode = .withinWindow; v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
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

/// The one menu picker: the system's pop-up button (glass on macOS 26), sized to its content.
struct MenuPicker<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    var label: (T) -> String
    var body: some View {
        // A pull-down on glass with the choices checked inside, like the rest of macOS 26's menus.
        Menu {
            Picker("", selection: $selection) { ForEach(options, id: \.self) { Text(label($0)).tag($0) } }
                .pickerStyle(.inline).labelsHidden()
        } label: { Text(label(selection)).lineLimit(1) }
            .glassMenu()
    }
}

/// The one background behind the whole window, sidebar included, for the glass to refract. Settings › General ›
/// Background picks Neutral (colourless light and shade, so every card is the same colour) or Colourful (soft blue,
/// purple and teal glows, which the glass picks up as a gentle, uneven tint).
struct Backdrop: View {
    var body: some View {
        BackdropFill()
            .ignoresSafeArea()
            .extendedUnderPanels()
            .accessibilityHidden(true)
    }
}

/// The backdrop's colours, filling whatever frame it's given.
struct BackdropFill: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage(GlassStyle.backdropKey) private var style = GlassStyle.defaultBackdrop
    @AppStorage(GlassStyle.glowKey) private var glowLight = GlassStyle.defaultGlow
    @AppStorage(GlassStyle.glowDarkKey) private var glowDark = GlassStyle.defaultGlowDark
    var body: some View {
        let dark = scheme == .dark, g = min(1, max(0, dark ? glowDark : glowLight))
        ZStack {
            Color(nsColor: Theme.background)
            if style == GlassStyle.colourful {
                // Strong enough to give the clear glass real colour and contrast to show.
                // Darker between the glows and stronger in them, for more contrast.
                let o = dark ? 0.15 + 0.4 * g : 0.08 + 0.22 * g
                if dark { Color.black.opacity(0.45) }
                RadialGradient(colors: [Color(nsColor: Theme.cpu).opacity(o), .clear], center: UnitPoint(x: 0.1, y: 0.0), startRadius: 0, endRadius: 660)
                RadialGradient(colors: [Color(nsColor: Theme.network).opacity(o), .clear], center: UnitPoint(x: 0.98, y: 0.3), startRadius: 0, endRadius: 600)
                RadialGradient(colors: [Color(nsColor: Theme.cpu2).opacity(o * 0.8), .clear], center: UnitPoint(x: 0.35, y: 1.05), startRadius: 0, endRadius: 620)
                RadialGradient(colors: [Color(nsColor: Theme.network2).opacity(o * 0.65), .clear], center: UnitPoint(x: 1.0, y: 1.0), startRadius: 0, endRadius: 500)
            } else {
                let light = Color.white.opacity(dark ? 0.07 : 0.7), shade = Color.black.opacity(dark ? 0.25 : 0.05)
                LinearGradient(colors: [Color.white.opacity(dark ? 0.04 : 0.5), .clear], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [light, .clear], center: UnitPoint(x: 0.2, y: 0.1), startRadius: 0, endRadius: 520)
                RadialGradient(colors: [light, .clear], center: UnitPoint(x: 0.85, y: 0.55), startRadius: 0, endRadius: 480)
                RadialGradient(colors: [shade, .clear], center: UnitPoint(x: 0.45, y: 0.95), startRadius: 0, endRadius: 560)
            }
        }
    }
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
/// glass sidebar beside a separate content pane.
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
    /// window background below already shows through the toolbar's glass, in a window and in full screen.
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
        if #available(macOS 15, *) { containerBackground(for: .window) { BackdropFill() } } else { background { Backdrop() } }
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

enum ToolbarGap { case flexible, fixed }
/// A gap between toolbar items (macOS 26). Earlier systems keep the system title, which already spaces them.
@ToolbarContentBuilder func toolbarGap(_ kind: ToolbarGap) -> some ToolbarContent {
    #if compiler(>=6.2)
    if #available(macOS 26, *) {
        if kind == .flexible { ToolbarSpacer(.flexible, placement: .primaryAction) } else { ToolbarSpacer(.fixed, placement: .primaryAction) }
    }
    #endif
}

extension View {
    /// macOS 26: the backdrop continues under the sidebar and inspector, so they float as glass panels over it.
    @ViewBuilder func extendedUnderPanels() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { backgroundExtensionEffect() } else { self }
        #else
        self
        #endif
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

/// All the glass on a screen in one container, as Apple recommends: it renders faster, and neighbouring cards
/// refract the same backdrop. Spacing 0 keeps cards separate; they never melt into each other.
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

/// What a status means, and its colour: the system status colours, which adapt to light and dark mode and to
/// Increase Contrast. Green is healthy, blue is information, orange needs a look, red is critical, grey is idle.
enum Tone {
    case good, neutral, info, warning, critical
    var color: NSColor {
        switch self {
        case .good: .systemGreen
        case .neutral: .secondaryLabelColor
        case .info: .systemBlue
        case .warning: .systemOrange
        case .critical: .systemRed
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

/// A choice between a few options, in Liquid Glass: a glass track with the selected segment on the same tinted glass as
/// the sidebar's current item. The glass slides to a new choice, and can be dragged from one segment to another and let
/// go on the one wanted. Every segment is the same width, so the glass lands exactly on it.
struct GlassSegments<T: Hashable, Item: View>: View {
    let options: [T]
    @Binding var selection: T
    var width: CGFloat = 64     // one segment
    var height: CGFloat = 30
    var help: (T) -> String = { _ in "" }
    @ViewBuilder var item: (T, Bool) -> Item
    @State private var dragX: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let index = options.firstIndex(of: selection) ?? 0
        let maxX = width * CGFloat(max(0, options.count - 1))
        let x = dragX.map { min(max($0, 0), maxX) } ?? width * CGFloat(index)
        ZStack(alignment: .leading) {
            SelectionGlass(lifted: dragX != nil)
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
        .glassSurface(cornerRadius: 13)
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

extension GlassSegments where Item == AnyView {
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
    init(icon: String, title: String, value: String, detail: String, color: NSColor) {
        self.icon = icon; self.title = title; self.value = value; self.detail = detail; self.color = color
    }
    init(icon: String, title: String, value: String, _ detail: String, _ color: NSColor) {
        self.init(icon: icon, title: title, value: value, detail: detail, color: color)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(Color(nsColor: color)).lineLimit(1)
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText()).animation(Motion.value, value: value)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A thin bar for how much of the largest one this is, as wide as the room it's given.
struct FillBar: View {
    let fraction: Double, color: NSColor
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.06))
                Capsule().fill(Color(nsColor: color)).frame(width: max(3, g.size.width * min(1, max(0, fraction))))
                    .animation(Motion.value, value: fraction)
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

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
        case .memory, .orphan, .exposed, .leftover: .warning
        case .tunnel: .critical
        case .duplicate: .info
        case .unregistered: .neutral
        }
    }
}

/// Every sheet: title on top, content, then actions on the right. Sheets keep the system's own Liquid Glass background.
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
        .glassSheet()
    }
}

extension View {
    /// A sheet made of Liquid Glass (macOS 26): the system's opaque sheet background is cleared and the sheet's own
    /// shape, concentric with its window corners, becomes glass over the dimmed window behind it.
    @ViewBuilder func glassSheet() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            presentationBackground(.clear).glassEffect(.regular, in: ConcentricRectangle())
        } else { self }
        #else
        self
        #endif
    }
    /// A Settings tab: its grouped form over the app's backdrop, so Settings has the same glass look as the window.
    func settingsPage() -> some View {
        scrollContentBackground(.hidden)   // the window's backdrop shows through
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
