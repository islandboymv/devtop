import Engine
import SwiftUI

/// Core Animation layers: far cheaper to update than a SwiftUI Canvas.
struct Sparkline: NSViewRepresentable {
    let values: [Float]
    var top: Float? = nil
    /// The value at the chart's bottom edge (0 by default), so a steady value high on its scale still shows its ups and downs.
    var bottom: Float = 0
    var color: Color = .accentColor
    func makeNSView(context: Context) -> SparkView { SparkView() }
    func updateNSView(_ v: SparkView, context: Context) { v.set(values, top, bottom, NSColor(color)) }
}

final class SparkView: NSView {
    private let line = CAShapeLayer(), area = CAShapeLayer()
    private var values: [Float] = [], top: Float?, bottom: Float = 0, color = NSColor.controlAccentColor
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        line.fillColor = nil; line.lineWidth = 1.5; line.lineJoin = .round
        layer?.addSublayer(area); layer?.addSublayer(line)
        layer?.masksToBounds = true // the line slides in from the right edge
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    func set(_ v: [Float], _ t: Float?, _ b: Float, _ c: NSColor) {
        guard v != values || t != top || b != bottom || c != color else { return }
        let old = values
        values = v; top = t; bottom = b; color = c; redraw()
        guard window != nil, !Motion.reduced, old.count > 1, v.count == old.count, bounds.width > 0 else { return }
        // A new sample pushes the line left: start the new line one step to the right, where the old points were, and
        // slide it into place. Anything else (a new scale, a different series) eases from the old shape to the new.
        if v.count > 2, Array(v.dropLast()) == Array(old.dropFirst()), t == top {
            let step = bounds.width / CGFloat(v.count - 1)
            for l in [line, area] {
                let a = CABasicAnimation(keyPath: "transform.translation.x")
                a.fromValue = step; a.toValue = 0; a.duration = 0.6; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                l.add(a, forKey: "scroll")
            }
        } else {
            for l in [line, area] {
                let a = CABasicAnimation(keyPath: "path")
                a.fromValue = l.presentation()?.path ?? l.path; a.duration = 0.35; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.add(a, forKey: "morph")
            }
        }
    }
    override func layout() { super.layout(); redraw() }
    override func viewDidChangeEffectiveAppearance() { redraw() }
    private func redraw() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        guard values.count > 1, bounds.width > 0 else { line.path = nil; area.path = nil; return }
        let hi = max(top ?? (values.max() ?? 1) * 1.15, bottom + 0.001), span = hi - bottom, step = bounds.width / CGFloat(values.count - 1)
        let p = CGMutablePath()
        p.addLines(between: values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: 1 + CGFloat(min(max(($0.element - bottom) / span, 0), 1)) * (bounds.height - 2)) })
        let f = p.mutableCopy()!
        f.addLine(to: CGPoint(x: bounds.width, y: 0)); f.addLine(to: .zero); f.closeSubpath()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            line.strokeColor = color.cgColor
            area.fillColor = color.withAlphaComponent(0.15).cgColor
        }
        line.path = p; area.path = f
    }
}

struct RootView: View {
    @ObservedObject var model: Model
    @FocusState private var searching: Bool
    @AppStorage("sidebarFolded") var folded = ""
    @AppStorage("compactLayout") private var compact = false // View › Compact; the screen rebuilds with the new spacing
    @StateObject var sidebar = SidebarTracker()
    @FocusState var sidebarFocused: Bool
    @State private var demoSheet: DemoSheet?
    @State private var windowWidth: CGFloat = 0
    /// Too narrow for the sidebar, a usable screen and the side panel next to each other: the panel lies over the
    /// screen's right edge instead of pushing the sidebar out of the window.
    private var narrow: Bool { windowWidth > 0 && windowWidth < 1140 }
    private var panelShown: Bool { model.section.isTable ? model.inspector && model.selection != nil : model.peek != nil }
    private func setPanel(_ on: Bool) { if model.section.isTable { model.inspector = on } else if !on { model.closePeek() } }
    @State private var welcome = !UserDefaults.standard.bool(forKey: "welcomed") && ProcessInfo.processInfo.environment["DEVTOP_E2E"] == nil && ProcessInfo.processInfo.environment["DEVTOP_SNAPSHOT"] == nil && !Demo.on || Demo.on && UserDefaults.standard.bool(forKey: "demoWelcome")
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        NavigationSplitView {
            // The sidebar, drawn here rather than as a List: a List swaps folded rows in and out at once, while these slide
            // and fade under their heading. Each row is a button and the current one sits on tinted Liquid Glass (no List
            // selection, which macOS fills solid). The arrow keys still move through the visible items.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    row(.overview)
                    ForEach(SidebarGroup.allCases.filter { !$0.items.isEmpty }) { g in
                        // Each group remembers being folded; the chevron shows on hover, as in a system sidebar.
                        VStack(alignment: .leading, spacing: 0) {
                            SidebarHeading(title: g.rawValue, open: expanded(g))
                            if expanded(g).wrappedValue {
                                VStack(spacing: 0) { ForEach(g.items) { row($0) } }
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                        .clipped() // folding rows slide up under the heading, not over the group above
                    }
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            .focusable()
            .focused($sidebarFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                let visible = [Section.overview] + SidebarGroup.allCases.filter { expanded($0).wrappedValue }.flatMap(\.items)
                guard let i = visible.firstIndex(of: model.section) else { model.section = visible.first ?? .overview; return }
                switch direction {
                case .up: model.section = visible[max(i - 1, 0)]
                case .down: model.section = visible[min(i + 1, visible.count - 1)]
                default: break
                }
            }
            .safeAreaInset(edge: .bottom) { if model.section != .overview { SidebarStats(live: model.live) } } // Overview shows these, larger
            // One window, not a glass sidebar beside a content pane: the sidebar draws its piece of the same backdrop as
            // the content, lined up to the window, so the background runs straight across. SwiftUI has no sidebar
            // background on macOS (containerBackground's .navigationSplitView is iOS only) and AppKit's sidebar item
            // always draws its material, so the backdrop is drawn over it.
            .scrollContentBackground(.hidden)
            .background {
                ZStack(alignment: .topLeading) {
                    WindowAlignedBackdrop()
                    SidebarIndicator(tracker: sidebar, selected: model.section.sidebarItem) // the glass behind the current item
                }
            }
            .onAppear { sidebar.trackDrags { model.section = $0; sidebarFocused = true } }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                // GeometryReader sizes itself from the window alone, so live numbers changing size inside a screen
                // re-lay out that screen only, not the whole window (which also recomputed its minimum size every tick).
                GeometryReader { _ in
                    Group {
                        if ComponentGallery.on { ComponentGallery() } else {
                        switch model.section {
                        case .overview: Overview(model: model)
                        case .ports, .services, .sites, .docker: PortsScreen(model: model, store: model.digests, live: model.live, docker: model.docker, domains: model.domains, events: model.events)
                        case .projects, .stacks: ProjectsScreen(model: model, store: model.digests, git: model.git, stacks: model.stacks, live: model.live, board: model.board)
                        case .git: GitScreen(model: model, stacks: model.stacks)
                        case .agents: AgentsScreen(model: model, store: model.digests, git: model.git, extras: model.extras, live: model.live)
                        case .domains: DomainsScreen(model: model, store: model.localDomains, found: model.domains, live: model.live)
                        case .history: HistoryScreen(model: model)
                        case .mail: MailScreen(model: model, store: model.mail)
                        case .ssh: SSHScreen(model: model, stacks: model.stacks)
                        case .storage: StorageScreen(model: model, store: model.storage, live: model.live)
                        case .databases, .brew: DatabasesScreen(model: model, live: model.live)
                        case .network: NetworkScreen(model: model, store: model.net, live: model.live)
                        default:
                            // Processes as a flat list or as the tree of who started what: one screen, two views.
                            // Like every screen: a summary strip, then the list under a heading, with List and Tree beside it.
                            VStack(spacing: 0) {
                                ProcessSummary(model: model, live: model.live, store: model.digests)
                                    .padding(.horizontal, Metrics.page).padding(.top, Metrics.page)
                                HStack(alignment: .center) {
                                    Heading(title: model.section == .tree ? "Who started what" : "All processes")
                                    Spacer()
                                    FilterMenu(model: model).menuButton()
                                    Segments(options: [Section.processes, .tree], selection: Binding(get: { model.section }, set: { model.section = $0 }), width: 76) { s, on in
                                        Label(s == .tree ? "Tree" : "List", systemImage: s.icon).font(.callout.weight(on ? .semibold : .regular))
                                            .foregroundStyle(on ? Color.primary : .secondary)
                                    }
                                }
                                .padding(.horizontal, Metrics.page).padding(.top, Metrics.section).padding(.bottom, 6)
                                ProcessTable(model: model, section: model.section, query: model.query)
                            }
                        }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // Changing screens crossfades briefly instead of cutting: each screen is its own view, so the
                    // old one fades out as the new one fades in.
                    .id("\(model.section)|\(compact)")
                    // With the details panel open, the screen lays itself out for the room that's left.
                    .narrowed(by: model.peek == nil || narrow ? 0 : 300)
                    .environment(\.peeked, model.peek)
                    .transition(.opacity)
                }
                .animation(Motion.screen, value: model.section)
                .frame(minWidth: 640, minHeight: 440)
            }
            // The same window-aligned backdrop, running up behind the glass toolbar. No background extension effect here:
            // on macOS 26 and later it left a lighter copy over the top-left quarter of the screen, and the inspector
            // draws its own piece of the backdrop anyway.
            .background { WindowAlignedBackdrop() }
            // The header band: a solid strip of the window colour behind the title and toolbar, with a fine line under
            // it, so scrolled content stops at the header instead of running under the title.
            .overlay(alignment: .top) { HeaderBand().allowsHitTesting(false) }
            .overlay(alignment: .trailing) {
                if narrow, panelShown {
                    sidePanel.frame(width: 300).frame(maxHeight: .infinity).background { WindowAlignedBackdrop() }
                        .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: Theme.controlBorder)).frame(width: 1) }
                        .shadow(color: .black.opacity(0.35), radius: 18, x: -4)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(reduceMotion ? nil : Motion.reveal, value: panelShown)
            .toolbarInFullScreen()
            .navigationTitle(model.section.sidebarItem.rawValue)
            .screenTitle(ComponentGallery.on ? "Components" : model.section.sidebarItem.rawValue)
            .toolbar {
                toolbarGap(.flexible) // the title on the left, everything else on the right
                // Only what works on every screen; the process filter lives with the Processes table.
                // Outlined square icons, named in their tooltips: the same buttons as every row's actions, and a quiet toolbar.
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 6) {
                        SquareIconButton("command", "Commands (⌘K)") { model.palette = true }
                        SquareIconButton("stethoscope", "Why is my Mac slow? (⇧⌘D)") { model.diagnoseSheet = true }
                            .keyboardShortcut("d", modifiers: [.command, .shift])
                        SquareIconButton(model.paused ? "play.fill" : "pause.fill", model.paused ? "Resume updates (⌘.)" : "Pause updates (⌘.)",
                                         tone: model.paused ? .warning : nil) { model.paused.toggle(); if !model.paused { model.tick() } }
                            .keyboardShortcut(".", modifiers: .command)
                    }.controlSize(.small)
                }.plainToolbarItem()
                // Search is a toolbar item of its own rather than `.searchable`, which always sits at the toolbar's
                // trailing end: over the inspector while it's open. Here it stays with the other actions on every screen.
                toolbarGap(.fixed)
                ToolbarItem(placement: .primaryAction) {
                    ToolbarSearch(text: Binding(get: { model.query }, set: { model.query = $0 }), focus: $searching) {
                        if [.overview, .history].contains(model.section), !model.query.isEmpty { model.section = .processes }
                    }.modifier(TrailingWhen(on: !model.section.isTable)) // on Processes the inspector's button comes after it
                }.plainToolbarItem()

            }
        }
        // The inspector belongs to the whole split view, as a full-height trailing column: the window toolbar then splits
        // at its edge (title and actions over the content; the inspector button and search over the inspector) and stays
        // clear glass. Attached to the detail column instead, macOS draws a solid band across the toolbar while it's open.
        // Only once a process is selected: an empty inspector would just take width from the table.
        // On every other screen it is the details panel of a clicked server, agent or process (see SidePanel).
        .inspector(isPresented: Binding(get: { panelShown && !narrow }, set: { if !narrow { setPanel($0) } })) {
            sidePanel
            .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
            // The button belongs to the inspector's own toolbar: macOS puts it after search while the inspector is closed and
            // over the inspector while it is open, splitting the toolbar at its edge, and animates the move both ways.
            // (Moving it between two toolbars ourselves made search jump when the inspector closed.)
            .toolbar {
                if model.section.isTable { toolbarGap(.flexible); ToolbarItem(placement: .primaryAction) { inspectorButton.toolbarTrailing() }.plainToolbarItem() }
                else if model.peek != nil {
                    toolbarGap(.flexible)
                    ToolbarItem(placement: .primaryAction) { SquareIconButton("xmark", "Close (esc)") { model.closePeek() }.controlSize(.small).toolbarTrailing() }.plainToolbarItem()
                }
            }
            // Like the sidebar: its piece of the one window backdrop, so the inspector continues the window instead of
            // reading as a separate grey panel.
            .background { WindowAlignedBackdrop() }
        }
        .background {
            Group {
                Button("") { model.palette.toggle() }.keyboardShortcut("k", modifiers: .command)
                Button("") { searching = true }.keyboardShortcut("f", modifiers: .command)
                if model.peek != nil, !model.palette, !searching { Button("") { model.closePeek() }.keyboardShortcut(.cancelAction) }
                // ⌘1–⌘9 for the first nine sidebar items.
                ForEach(Array(Section.sidebar.prefix(9).enumerated()), id: \.element) { i, s in
                    Button("") { model.section = s }.keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                }
            }.opacity(0).accessibilityHidden(true)
        }
        .overlay(alignment: .top) {
            if model.palette {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { model.palette = false }
                    Palette(model: model).padding(.top, 70)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) { LaunchCards(model: model) }
        .frame(minWidth: 860, minHeight: 520)
        .onOpenURL { model.open($0) } // links from the widgets
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .measuresWindow()
        .windowBackdrop() // behind the whole window, title bar and full screen included
        .sheet(item: $model.logs) { LogViewer(request: $0) }
        .sheet(item: $model.dbSetup) { DatabaseSetupSheet(request: $0, model: model) }
        .sheet(item: $model.dbBrowse) { DatabaseBrowser(request: $0) }
        .sheet(item: $demoSheet) { d in // screenshots only: DEVTOP_SHOT_ROOT is a made-up project folder
            let root = ProcessInfo.processInfo.environment["DEVTOP_SHOT_ROOT"] ?? NSTemporaryDirectory()
            switch d.name {
            case "db-upgrade": UpgradeDBServerSheet(model: model, server: OwnServer(engine: "postgresql", formula: "postgresql@16", version: "16", name: "PostgreSQL 16", port: 5433, atLogin: true, created: Date()), users: ["shop", "blog"])
            case "secrets-share": ShareSecretsSheet(root: root)
            default: ImportSecretsSheet(root: root, file: root + "/.env.devtop.enc")
            }
        }
        .sheet(isPresented: $model.diagnoseSheet) { DiagnoseSheet(model: model) }
        .sheet(item: $model.domainTarget) { DomainSheet(server: $0, model: model, store: model.domains) }
        .sheet(isPresented: $welcome) { WelcomeSheet(model: model, store: model.modules) }
        .sheet(isPresented: $model.setupGuide) { WelcomeSheet(model: model, store: model.modules, again: !Demo.on) }
        .sheet(item: $model.whatsNew) { WhatsNewSheet(request: $0, model: model) }
        .sheet(item: $model.fixRequest) { FixSheet(request: $0) }
        .task { await TaskStore.shared.loop(model) } // scheduled tasks, whatever screen is open
        .task { DumpStore.shared.start(roots: model.stacks.stacks.map(\.root)) } // dumps keep arriving while Devtop is open
        .modifier(PortMoveHost(stacks: model.stacks))
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in
            if n.object as? String == "welcome" { welcome = true } else if n.object as? String == "close" { welcome = false; model.whatsNew = nil }
            // Screenshots: "palette", "palette:shop", "launch".
            if Demo.on, let o = n.object as? String {
                if o.hasPrefix("palette") { model.paletteSeed = o.split(separator: ":").dropFirst().first.map(String.init); model.palette = true }
                if o == "launch" { for s in model.stacks.stacks.suffix(2) { LaunchStore.shared.start(s, model: model) } }
            }
            if n.object as? String == "whatsNew" { WhatsNew.show(model) }
            if (n.object as? String)?.hasPrefix("settings") == true { openSettings() }
            // Screenshots of the database browser: DEVTOP_SHOT_DB="<port> <database> <binaries folder> <type>" names a real server to read.
            if Demo.on, let o = n.object as? String, ["db-upgrade", "secrets-share", "secrets-import"].contains(o) { demoSheet = DemoSheet(name: o) }
            if n.object as? String == "db-browse", Demo.on, let spec = ProcessInfo.processInfo.environment["DEVTOP_SHOT_DB"]?.split(separator: " ").map(String.init),
               spec.count == 4, let port = UInt16(spec[0]) {
                model.dbBrowse = DBBrowseRequest(server: DBServer(id: "shot", name: spec[3], type: spec[3], version: "", port: port, running: true, managed: false, binaries: spec[2]), database: spec[1])
            }
        }
        .onAppear {
            model.openMain = { openWindow(id: "main") }
            WhatsNew.launch(model, welcoming: welcome)
            // A bare debug build (run from Xcode) gets a window macOS won't take full screen; the packaged app already allows it.
            DispatchQueue.main.async {
                for w in NSApp.windows where w.identifier?.rawValue.hasPrefix("main") == true {
                    w.collectionBehavior.remove(.fullScreenNone); w.collectionBehavior.insert(.fullScreenPrimary)
                }
            }
        }
    }

}

extension RootView {
    func row(_ s: Section) -> some View {
        SidebarRow(section: s, selected: model.section.sidebarItem == s, digest: model.digests, docker: model.docker, tracker: sidebar) { model.section = $0; sidebarFocused = true } // so the arrow keys carry on from here
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }
    /// A group's open or folded state, kept between launches.
    func expanded(_ g: SidebarGroup) -> Binding<Bool> {
        Binding(get: { !folded.split(separator: ",").contains(Substring(g.rawValue)) },
                set: { open in
                    var set = Set(folded.split(separator: ",").map(String.init))
                    if open { set.remove(g.rawValue) } else { set.insert(g.rawValue) }
                    withAnimation(reduceMotion ? nil : Motion.reveal) { folded = set.sorted().joined(separator: ",") } // rows slide, not snap (unless Reduce Motion)
                })
    }

    @ViewBuilder var sidePanel: some View {
        if let peek = model.peek { SidePanel(model: model, peek: peek, store: model.details, digests: model.digests, docker: model.docker, domains: model.domains, local: model.localDomains) }
        else { Inspector(model: model, store: model.details) }
    }

    var inspectorButton: some View {
        SquareIconButton("sidebar.right", "Show or hide the inspector (⌥⌘I)") { model.inspector.toggle() }
            .controlSize(.small).keyboardShortcut("i", modifiers: [.command, .option])
    }
}

/// Quick filters for the Processes table, beside its List and Tree switch. Each one adds or removes a search term.
struct FilterMenu: View {
    @ObservedObject var model: Model
    private static let filters = [("Servers", "is:server", "network"), ("Busy (Over 20% CPU)", "cpu>20", "flame"), ("Over 500 MB", "mem>500", "memorychip"), ("In Your Projects", "is:project", "folder")]
    private var terms: [String] { model.query.split(separator: " ").map(String.init) }
    var body: some View {
        let active = Self.filters.filter { terms.contains($0.1) }.count
        Menu {
            ForEach(Self.filters, id: \.1) { f in
                Toggle(isOn: Binding(get: { terms.contains(f.1) }, set: { on in
                    model.query = (on ? terms + [f.1] : terms.filter { $0 != f.1 }).joined(separator: " ")
                    if on, !model.section.isTable { model.section = .processes }
                })) { Label(f.0, systemImage: f.2) }
            }
            if active > 0 { Divider(); Button("Clear Filters") { model.query = terms.filter { t in !Self.filters.contains { $0.1 == t } }.joined(separator: " ") } }
        } label: {
            Label(active > 0 ? "Filter · \(active)" : "Filter", systemImage: "line.3.horizontal.decrease")
        }
        .help(active > 0 ? "\(active) filter\(active == 1 ? "" : "s") on" : "Filter processes")
    }
}


/// A sidebar item with a live count where one helps: things worth a look, running projects, agents, containers.
/// A sidebar group's heading: click to fold or unfold it, with the chevron showing on hover.
struct SidebarHeading: View {
    let title: String
    @Binding var open: Bool
    @State private var hovering = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0)).opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { h in withAnimation(Motion.content) { hovering = h } }
        .accessibilityLabel(title).accessibilityValue(open ? "Expanded" : "Collapsed").accessibilityAddTraits(.isHeader)
    }
}

struct SidebarRow: View {
    let section: Section
    let selected: Bool
    @ObservedObject var digest: DigestStore
    @ObservedObject var docker: DockerStore
    let tracker: SidebarTracker // written to, not watched: only the indicator redraws when rows move
    let select: (Section) -> Void
    @State private var token = UUID()
    var body: some View {
        HStack(spacing: 8) {
            // A Label, so the sidebar sizes its icon and text exactly as it does its own rows.
            // Sized like a system sidebar row: a 15-point symbol in a fixed column, then the title.
            HStack(spacing: 8) {
                Image(systemName: section.icon).font(.system(size: 15)).foregroundStyle(Color.accentColor).frame(width: 22)
                Text(section.rawValue).lineLimit(1).fixedSize().font(.body).fontWeight(selected ? .medium : .regular)
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
            }
            Spacer(minLength: 4)
            if count > 0 {
                if running { Dot(tone: .good) }
                Text("\(count)").font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
        }
        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tracker.frames[section] = $0; tracker.owners[section] = token }
        // A folded group's rows. Folding and unfolding reuses rows, and an old row can go after its replacement has
        // already said where it is; clearing that left the selected item without its glass. Only clear your own.
        .onDisappear { if tracker.owners[section] == token { tracker.frames[section] = nil; tracker.owners[section] = nil } }
        .onTapGesture { select(section) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select(section) }
    }
    /// Counts of things running get a green dot beside them; Overview's count is things worth a look.
    private var running: Bool { [.projects, .ports].contains(section) }
    private var count: Int {
        let d = digest.digest
        switch section {
        case .overview: return d.insights.count
        case .projects: return digest.running.count
        case .agents: return d.agents.count
        case .ports: return Module.docker.isOn ? docker.containers.filter(\.running).count : 0
        default: return 0
        }
    }
}

/// Where each sidebar row is, and the pointer while the selection is being dragged.
@MainActor final class SidebarTracker: ObservableObject {
    @Published var frames: [Section: CGRect] = [:]
    @Published var dragY: CGFloat?
    /// Which row view last reported each item's frame (see `SidebarRow`).
    var owners: [Section: UUID] = [:]
    /// The row nearest a point, so letting go between rows or past the ends still lands on one.
    func row(at y: CGFloat) -> Section? { frames.min { abs($0.value.midY - y) < abs($1.value.midY - y) }?.key }

    /// Press on an item and drag: the glass follows the pointer and lands on the item it is let go over. The list's
    /// table view keeps the mouse to itself once a drag starts, so this watches the window's mouse events (and passes
    /// every one on unchanged) instead of using a SwiftUI gesture.
    func trackDrags(select: @escaping (Section) -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] e in
            nonisolated(unsafe) let event = e // local monitors run on the main thread
            return MainActor.assumeIsolated { (self?.handle(event, select) ?? false) } ? nil : e
        }
    }
    private var monitor: Any?
    private var pressed: CGPoint?
    /// The last click or drag was on a sidebar item, so ↑ and ↓ move through the items (the list's table view
    /// otherwise swallows the first presses).
    private var active = false
    /// True when the event was used up here.
    private func handle(_ e: NSEvent, _ select: (Section) -> Void) -> Bool {
        if e.type == .keyDown {
            guard active, e.modifierFlags.intersection([.command, .option, .control]).isEmpty, [125, 126].contains(e.keyCode),
                  !(e.window?.firstResponder is NSTextView) else { return false }
            let rows = frames.sorted { $0.value.minY < $1.value.minY }.map(\.key) // what is visible, top to bottom
            guard let i = rows.firstIndex(where: { $0 == current }) else { return false }
            select(rows[e.keyCode == 125 ? min(i + 1, rows.count - 1) : max(i - 1, 0)])
            return true
        }
        guard let content = e.window?.contentView else { return false }
        // Window coordinates (origin bottom left) to SwiftUI's global ones (origin top left).
        let p = CGPoint(x: e.locationInWindow.x, y: content.bounds.height - e.locationInWindow.y)
        switch e.type {
        case .leftMouseDown:
            pressed = frames.values.contains { $0.contains(p) } ? p : nil
            active = pressed != nil
        case .leftMouseDragged:
            if let start = pressed, dragY != nil || abs(p.y - start.y) > 3 { dragY = p.y }
        case .leftMouseUp:
            if dragY != nil, let s = row(at: p.y) { select(s) }
            dragY = nil; pressed = nil
        default: break
        }
        return false
    }
    /// The selected item, kept current by the indicator.
    var current: Section?
}

/// The highlight behind a selected item, anywhere (the sidebar, segments, the palette): a soft grey fill, so the
/// selection reads without colouring the whole row.
struct SelectionHighlight: View {
    var lifted = false
    var radius: CGFloat = 7
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Color.primary.opacity((scheme == .dark ? 0.09 : 0.07) + (lifted ? 0.05 : 0)))
            .shadow(color: .black.opacity(lifted ? 0.2 : 0), radius: 6, y: 2)
    }
}

/// One piece of Liquid Glass, tinted with the accent colour, behind the current item. It glides to a newly chosen
/// item and can be dragged from item to item. Before macOS 26, an accent wash.
struct SidebarIndicator: View {
    @ObservedObject var tracker: SidebarTracker
    let selected: Section
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { p in
            let origin = p.frame(in: .global).origin
            if let r = tracker.frames[selected] {
                let dragging = tracker.dragY != nil
                // While dragging, the glass sits on the row under the pointer, so it never covers a group heading.
                let y = tracker.dragY.flatMap { tracker.row(at: $0) }.flatMap { tracker.frames[$0]?.minY } ?? r.minY
                glass(lifted: dragging)
                    .frame(width: r.width, height: r.height)
                    .scaleEffect(dragging ? 1.04 : 1)
                    .offset(x: r.minX - origin.x, y: y - origin.y)
                    .animation(Motion.follow(reduced: reduceMotion), value: selected)
                    .animation(Motion.follow(reduced: reduceMotion), value: y)
                    .animation(Motion.follow(reduced: reduceMotion), value: dragging)
            }
        }
        .accessibilityHidden(true)
        .onAppear { tracker.current = selected }
        .onChange(of: selected) { tracker.current = selected }
    }
    private func glass(lifted: Bool) -> some View { SelectionHighlight(lifted: lifted) }
}

struct SidebarStats: View {
    @ObservedObject var live: Live
    var body: some View {
        let s = live.stats
        VStack(alignment: .leading, spacing: 10) {
            row("CPU", String(format: "%.0f%%", s.cpu), live.cpu, Color(nsColor: Theme.cpu))
            row("Memory", Format.memory(s.memoryUsed), live.memory, Color(nsColor: s.pressure >= 4 ? Theme.critical : Theme.memory))
        }
        .padding(12)
        .contentPanel(cornerRadius: 14) // a small card, like the rest of Devtop
        .padding(.horizontal, 10).padding(.bottom, 10)
    }
    private func row(_ t: String, _ v: String, _ h: [Float], _ c: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(t).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }.font(.caption)
            Sparkline(values: h, top: 100, color: c).frame(height: 26)
        }
    }
}

struct Overview: View {
    let model: Model
    @State private var width: CGFloat = LastWidth.of["overview"] ?? 0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.section) {
                Sections {
                GettingStartedCard(model: model, stacks: model.stacks, digests: model.digests, domains: model.localDomains, mail: model.mail, modules: model.modules)
                ResumeBanner(model: model, stacks: model.stacks, live: model.live)
                if Module.stacks.isOn { LaunchStrip(model: model, stacks: model.stacks, live: model.live) }
                SystemStrip(model: model, live: model.live)
                OverviewBody(model: model, store: model.digests, docker: model.docker, domains: model.domains, wide: width >= 1080, sideWidth: min(420, max(320, width * 0.28)))
                }
            }.padding(Metrics.page)
        }
        .task { await MorningStore.shared.loop(model) }
        .headerEdge()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0; LastWidth.of["overview"] = $0 }
    }
}

/// The stack map, then the servers table beside what is worth a look and the agents (below it on narrow windows).
struct OverviewBody: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var docker: DockerStore
    @ObservedObject var domains: DomainStore
    let wide: Bool, sideWidth: CGFloat
    var body: some View {
        let d = store.digest
        // The map only when something runs: its empty state is a paragraph, and Servers › Map explains it.
        MorningCard(model: model)
        if !FlowMap.apps(d).isEmpty { FlowMap(model: model, digest: d, domains: domains) }
        Later { lists(d) }
    }
    @ViewBuilder private func lists(_ d: Digest) -> some View {
        if wide {
            HStack(alignment: .top, spacing: Metrics.section) {
                VStack(spacing: Metrics.section) {
                    ServerTable(model: model, servers: d.servers, tunnels: d.tunnels, docker: docker, domains: domains)
                    OverviewBuilds(model: model)
                }.frame(maxWidth: .infinity)
                VStack(spacing: Metrics.section) {
                    AttentionList(model: model, store: store, hideWhenEmpty: true)
                    AgentsList(model: model, store: store)
                }.frame(width: sideWidth)
            }
        } else {
            AttentionList(model: model, store: store, hideWhenEmpty: true)
            ServerTable(model: model, servers: d.servers, tunnels: d.tunnels, docker: docker, domains: domains)
            AgentsList(model: model, store: store)
            OverviewBuilds(model: model)
        }
    }
}

struct OverviewMain: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var git: GitStore
    @ObservedObject var docker: DockerStore
    @ObservedObject var domains: DomainStore
    var body: some View {
        let d = store.digest
        VStack(alignment: .leading, spacing: Metrics.section) {
            FlowMap(model: model, digest: d, domains: domains)
            Block(title: "Running servers", count: d.servers.count, link: "All servers", go: { model.show(.ports) }) {
                if d.servers.isEmpty { Text("No project is listening on a port. Start a dev server and it will appear here.").foregroundStyle(.secondary).card() }
                else {
                    FillGrid(count: d.servers.count, minimum: 280, maximum: 520) {
                        ForEach(d.servers) { srv in ServerCard(server: srv, model: model, container: docker.container(srv), tunnel: d.tunnels.first { $0.port == srv.port }, domains: domains.on(srv.port)).equatable() }
                    }
                }
            }
            Block(title: "Projects", count: d.projects.count, link: "All projects", go: { model.show(.projects) }) {
                VStack(spacing: 0) {
                    if d.projects.isEmpty { Text("Nothing is running from a project folder.").foregroundStyle(.secondary) }
                    ForEach(d.projects.prefix(12)) { u in
                        VStack(spacing: 0) {
                            ProjectRow(usage: u, top: d.projects.first?.memory ?? 1, model: model, git: git.info[u.root]).equatable()
                            if u.id != d.projects.prefix(12).last?.id { Divider() }
                        }
                    }
                }.card()
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

struct OverviewSide: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var docker: DockerStore
    @ObservedObject var events: EventStore
    var insightsOnly = false, skipInsights = false
    /// Only these kinds of insight (Ports shows port problems only); nil for all.
    var kinds: Set<Insight.Kind>? = nil
    @AppStorage("dismissed") private var dismissed = ""
    var body: some View {
        let d = store.digest, gone = Set(dismissed.split(separator: "\n").map(String.init))
        let insights = d.insights.filter { !gone.contains($0.id) && (kinds?.contains($0.kind) ?? true) }
        VStack(alignment: .leading, spacing: Metrics.section) {
            if !skipInsights {
                if !insights.isEmpty {
                    Block(title: "Worth a look", count: insights.count) {
                        VStack(alignment: .leading, spacing: 14) { ForEach(insights.prefix(5)) { insight($0) } }.card(Theme.memory)
                    }
                } else if !insightsOnly {
                    Block(title: "Worth a look") {
                        InfoRow(tone: .good, symbol: "checkmark.circle", title: "Everything looks normal.").card()
                    }
                }
            }
            if !insightsOnly {
                if !d.agents.isEmpty {
                    Block(title: "Agents", count: d.agents.count, link: "All agents", go: { model.show(.agents) }) {
                        VStack(spacing: Metrics.inner) {
                            ForEach(d.agents.prefix(6)) { a in
                                Button { model.inspect(a.proc.key) } label: {
                                    InfoRow(tone: a.working ? .good : .neutral, title: a.project ?? a.tool, value: "\(Format.cpu(a.cpu)) · \(Format.memory(a.memory))")
                                }.buttonStyle(.plain).help("\(a.tool), \(a.working ? "working" : "idle")")
                            }
                        }.card()
                    }
                }
                if Module.models.isOn, let s = d.servers.first(where: { Ollama.isServer($0.proc) }) { LoadedModelsBlock(port: s.port) }
                // Containers not already a server card on this dashboard (those with no published port), so each shows once.
                let carded = Set(d.servers.compactMap { docker.container($0)?.id })
                let rest = docker.containers.filter { $0.running && !carded.contains($0.id) }
                if docker.available == true, !rest.isEmpty {
                    Block(title: "Other containers", count: rest.count, link: "Servers", go: { model.show(.ports) }) {
                        VStack(spacing: Metrics.inner) {
                            ForEach(rest.prefix(6)) { c in
                                InfoRow(tone: .info, title: c.name, value: [c.ports.first.map { ":\($0)" }, c.memory.map { Format.memory($0) }].compactMap { $0 }.joined(separator: " · "))
                            }
                        }.card()
                    }
                }
                if !events.events.isEmpty {
                    Block(title: "Activity") {
                        VStack(spacing: Metrics.inner) {
                            ForEach(events.events.prefix(8)) { e in
                                InfoRow(tone: e.started ? .good : .critical, symbol: e.started ? "play.circle" : "stop.circle",
                                        title: "\(e.name) :\(String(e.port)) \(e.started ? "started" : "stopped")", value: e.time.formatted(date: .omitted, time: .shortened))
                            }
                        }.card()
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
    private func insight(_ i: Insight) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Notice(symbol: i.kind.symbol, tone: i.kind.tone, title: i.title, text: i.text) {
                HStack {
                    Button("Inspect") { model.inspect(i.key) }
                    Button("Stop…") { if let p = model.live.snapshot?.procs.first(where: { $0.key == i.key }) { model.stopTree(p) } }.destructiveAction()
                }
            }
            IconButton("xmark", "Dismiss") { dismissed = (dismissed.split(separator: "\n").suffix(60).map(String.init) + [i.id]).joined(separator: "\n") }
        }
    }
}

struct OverviewMetrics: View {
    @ObservedObject var live: Live
    var body: some View {
        let s = live.stats
        FillGrid(count: 4, minimum: 228) {
            cpu(s); memory(s); network(s); disk(s)
        }
    }

    // Every card has the same rows, so they line up across the row: a gauge beside four figures, two headline
    // numbers, then the live chart filling the bottom (with a breakdown bar under it for CPU and Memory).

    private var procs: [Proc] { live.snapshot?.procs ?? [] }

    private func cpu(_ s: SystemStats) -> some View {
        let busiest = procs.max { ($0.cpu ?? 0) < ($1.cpu ?? 0) }
        return MetricCard(title: "CPU", icon: "cpu", tint: Theme.cpu) {
            HStack(spacing: 14) {
                GaugeBlock(value: s.cpu / 100, text: "\(Int(s.cpu.rounded()))%", caption: "Busy", from: Theme.cpu, to: Theme.cpu2, size: 80)
                VStack(spacing: 6) {
                    Stat(name: "User", value: "\(Int(s.user.rounded()))%")
                    Stat(name: "System", value: "\(Int(s.kernel.rounded()))%")
                    if s.efficiencyCores > 0 {
                        Stat(name: "Performance", value: s.average(s.efficiencyCores..<max(s.efficiencyCores, s.cores.count)).map { "\(Int($0.rounded()))%" } ?? "–", color: Theme.cpu)
                        Stat(name: "Efficiency", value: s.average(0..<s.efficiencyCores).map { "\(Int($0.rounded()))%" } ?? "–", color: Theme.cpu2)
                    } else {
                        Stat(name: "Idle", value: "\(Int(max(0, 100 - s.cpu).rounded()))%")
                        Stat(name: "Cores", value: "\(s.cores.count)")
                    }
                }
            }
            HStack(spacing: 14) {
                headline("flame", busiest?.label ?? "–", "Busiest · \(Format.cpu(busiest?.cpu))", Theme.cpu)
                headline("square.stack.3d.up", "\(procs.count)", "Processes", Theme.cpu2)
            }
            // Scaled to recent load (at least 0–25%), so a steady 20% isn't a flat line at the bottom of a 0–100% chart.
            Sparkline(values: live.cpu, top: max(25, (live.cpu.max() ?? 0) * 1.25), color: Color(nsColor: Theme.cpu)).frame(maxHeight: .infinity)
            CoreBars(values: s.cores.map { ($0 / 5).rounded() * 5 }, efficiency: s.efficiencyCores).frame(height: 24)
        }
    }

    private func memory(_ s: SystemStats) -> some View {
        let used = Double(s.memoryUsed) / Double(max(1, s.memoryTotal))
        let tint = s.pressure >= 4 ? Theme.critical : Theme.memory
        let pressure: (String, Tone) = s.pressure >= 4 ? ("Critical", .critical) : s.pressure >= 2 ? ("High", .warning) : ("Normal", .good)
        let largest = procs.max { ($0.memory ?? 0) < ($1.memory ?? 0) }
        return MetricCard(title: "Memory", icon: "memorychip", tint: tint) {
            HStack(spacing: 14) {
                GaugeBlock(value: used, text: "\(Int((used * 100).rounded()))%", caption: "Used", from: tint, to: Theme.memory2, size: 80)
                VStack(spacing: 6) {
                    Stat(name: "App", value: Format.memory(s.app), color: Theme.memory)
                    Stat(name: "Wired", value: Format.memory(s.wired), color: Theme.critical)
                    Stat(name: "Compressed", value: Format.memory(s.compressed), color: Theme.memory2)
                    Stat(name: "Swap", value: Format.memory(s.swapUsed))
                }
            }
            HStack(spacing: 14) {
                headline("gauge.with.dots.needle.33percent", pressure.0, "Pressure", pressure.1.color)
                headline("memorychip", largest?.label ?? "–", "Largest · \(Format.memory(largest?.memory ?? 0))", Theme.memory)
            }
            // Scaled to the recent range, so the changes show instead of a flat band high on a 0–100% chart.
            Sparkline(values: live.memory, top: min(100, (live.memory.max() ?? 100) + 4), bottom: max(0, (live.memory.min() ?? 0) - 8),
                      color: Color(nsColor: Theme.memory)).frame(maxHeight: .infinity)
            MemoryBar(parts: [("App", s.app, Theme.memory), ("Wired", s.wired, Theme.critical), ("Compressed", s.compressed, Theme.memory2),
                              ("Cached", s.cached, Theme.cpu), ("Free", s.free, NSColor.quaternaryLabelColor)])
        }
    }

    private func network(_ s: SystemStats) -> some View {
        let top = max((live.down.max() ?? 0), (live.up.max() ?? 0), 50_000) * 1.1
        // A network has no fixed capacity, so the gauge shows how busy it is now against its busiest moment since Devtop opened.
        let totals = zip(live.down, live.up).map { Double($0 + $1) }
        let peak = totals.max() ?? 0, average = totals.isEmpty ? 0 : totals.reduce(0, +) / Double(totals.count)
        let share = peak > 0 ? min(1, (s.down + s.up) / peak) : 0
        return MetricCard(title: "Network", icon: "arrow.up.arrow.down", tint: Theme.network) {
            HStack(spacing: 14) {
                GaugeBlock(value: share, text: "\(Int((share * 100).rounded()))%", caption: "of peak", from: Theme.network, to: Theme.network2, size: 80)
                VStack(spacing: 6) {
                    Stat(name: "Received", value: Format.traffic(s.received), color: Theme.network)
                    Stat(name: "Sent", value: Format.traffic(s.sent), color: Theme.network2)
                    Stat(name: "Peak", value: Format.rate(peak))
                    Stat(name: "Average", value: Format.rate(average))
                }
            }
            HStack(spacing: 14) {
                headline("arrow.down", Format.rate(s.down), "Download", Theme.network)
                headline("arrow.up", Format.rate(s.up), "Upload", Theme.network2)
            }
            ZStack {
                Sparkline(values: live.down, top: top, color: Color(nsColor: Theme.network))
                Sparkline(values: live.up, top: top, color: Color(nsColor: Theme.network2))
            }.frame(maxHeight: .infinity)
        }
    }

    private func disk(_ s: SystemStats) -> some View {
        let used = s.diskTotal > s.diskFree ? s.diskTotal - s.diskFree : 0, f = Double(used) / Double(max(1, s.diskTotal))
        let tint = f > 0.92 ? Theme.critical : Theme.disk
        let top = max(live.diskRead.max() ?? 0, live.diskWrite.max() ?? 0, 1_000_000) * 1.1
        let busiest = procs.max { ($0.diskRead ?? 0) + ($0.diskWrite ?? 0) < ($1.diskRead ?? 0) + ($1.diskWrite ?? 0) }
        let busy = busiest.map { ($0.diskRead ?? 0) + ($0.diskWrite ?? 0) } ?? 0
        return MetricCard(title: "Disk", icon: "internaldrive", tint: tint) {
            HStack(spacing: 14) {
                GaugeBlock(value: f, text: "\(Int((f * 100).rounded()))%", caption: "Used", from: tint, to: Theme.disk2, size: 80)
                VStack(spacing: 6) {
                    Stat(name: "Used", value: Format.bytes(used), color: tint)
                    Stat(name: "Free", value: Format.bytes(s.diskFree), color: Theme.disk2)
                    Stat(name: "Total", value: Format.bytes(s.diskTotal))
                    Stat(name: "Busiest", value: busy > 0 ? busiest?.label ?? "–" : "–")
                }
            }
            HStack(spacing: 14) {
                headline("arrow.down.doc", Format.rate(live.readRate), "Read", Theme.disk)
                headline("arrow.up.doc", Format.rate(live.writeRate), "Write", Theme.disk2)
            }
            ZStack {
                Sparkline(values: live.diskRead, top: Float(top), color: Color(nsColor: Theme.disk))
                Sparkline(values: live.diskWrite, top: Float(top), color: Color(nsColor: Theme.disk2))
            }.frame(maxHeight: .infinity)
        }
    }

    /// A headline number with its label above it: the second row of every card.
    private func headline(_ icon: String, _ v: String, _ t: String, _ c: NSColor) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(t, systemImage: icon).font(.caption).foregroundStyle(Color(nsColor: c)).lineLimit(1)
            Text(v).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).truncationMode(.tail)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ServerCard: View, Equatable {
    let server: Server
    let model: Model
    var container: Container? = nil
    var tunnel: Tunnel? = nil
    var domains: [LocalDomain] = []
    private let stats: String, since: String
    @State private var health: String?
    @State private var checking = false
    init(server: Server, model: Model, container: Container? = nil, tunnel: Tunnel? = nil, domains: [LocalDomain] = []) {
        self.server = server; self.model = model; self.container = container; self.tunnel = tunnel; self.domains = domains
        // CPU and memory only, so the line fits beside the buttons; uptime or the container's status is in the tooltip.
        stats = container.map { "\(Format.cpu($0.cpu)) CPU · \(Format.memory($0.memory))" } ?? "\(Int((server.cpu ?? 0).rounded()))% CPU · \(Format.memory(server.memory))"
        since = container?.status ?? "Up \(Format.uptime(server.proc.key))"
    }
    static func == (a: Self, b: Self) -> Bool {
        a.server.id == b.server.id && a.stats == b.stats && a.container?.id == b.container?.id && a.server.exposed == b.server.exposed && a.server.proc.label == b.server.proc.label && a.tunnel == b.tunnel && a.domains == b.domains
    }
    /// The framework or service ("Laravel", "Expo · iOS", "Caddy · Docker") rather than the runtime under it; the raw
    /// process is in the card's tooltip and the inspector.
    private var subtitle: String {
        let f = Frameworks.of(server.proc, container: container)
        if let container { return f.map { "\($0.name) · Docker" } ?? "Docker · \(container.image)" }
        return f?.title ?? (server.proc.project == nil ? server.proc.name : server.proc.label)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                // The project leads; the port sits in the top-right corner, with a Network or Public badge above it
                // only when the server can be reached from outside this Mac.
                HStack(alignment: .top, spacing: 8) {
                    // As tall as the name and the line under it.
                    Image(nsImage: Icons.icon(server.proc, side: 32, container: container)).resizable().interpolation(.high).frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(container?.name ?? server.proc.project ?? server.proc.label).fontWeight(.semibold).lineLimit(1)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    // The port sits level with the name; a Network or Public badge goes above it only when the server can be
                    // reached from outside this Mac.
                    VStack(alignment: .trailing, spacing: 0) {
                        if let tunnel {
                            Label("Public", systemImage: "globe").font(.caption.weight(.medium)).foregroundStyle(Color(nsColor: Tone.critical.color))
                                .help(tunnel.url.map { "\(tunnel.name) makes this port reachable from the internet at \($0)" } ?? "\(tunnel.name) makes this port reachable from the internet")
                        } else if server.exposed {
                            Label("Network", systemImage: "wifi").font(.caption.weight(.medium)).foregroundStyle(Color(nsColor: Tone.warning.color))
                                .help("Other devices on your network may be able to reach this port")
                        }
                        Text(verbatim: ":\(server.port)").font(.system(size: 20, weight: .semibold, design: .monospaced))
                    }
                }
                .frame(height: 40, alignment: .top) // the same height with or without a badge, so every card lines up
                // Always the same height (an empty line when there's nothing to show), so every card is the same size.
                DomainLine(domains: domains, offerAdd: !DevServer.isService(server.proc) || [80, 443, 8080].contains(server.port)) { model.domainTarget = server }
                    .frame(height: 18, alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Text(health ?? stats)
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).help(since)
                    Spacer(minLength: 0)
                    if let u = Integrations.databaseURL(server) { IconButton("cylinder", "Open in TablePlus") { NSWorkspace.shared.open(u) } }
                    if !DevServer.isService(server.proc), let u = server.url {
                        IconButton("waveform.path.ecg", "Check response") {
                            checking = true
                            Task { health = await Integrations.check(u); checking = false; try? await Task.sleep(for: .seconds(6)); health = nil }
                        }.disabled(checking)
                        if let url = tunnel?.url { IconButton("globe", "Copy public URL") { Format.copy(url) } }
                        if server.exposed, let ip = Integrations.lanAddress() { IconButton("wifi", "Copy network URL") { Format.copy("http://\(ip):\(server.port)") } }
                    }
                    if !DevServer.isService(server.proc) || [80, 443, 8080].contains(server.port) { IconButton("safari", "Open in browser") { server.url.map { _ = NSWorkspace.shared.open($0) } } }
                    if !DevServer.isContainerHost(server.proc) { IconButton("text.alignleft", "Logs") { model.showLogs(server.proc.project.map { "\($0) :\(server.port)" } ?? server.proc.label, proc: server.proc, root: server.proc.projectRoot) } }
                    if container != nil || !DevServer.isContainerHost(server.proc) { IconButton("stop.circle", "Stop server") { model.stopServer(server) } }
                }.buttonStyle(.borderless)
            }
        }
        .card(fill: true)
        .help(server.proc.command)
    }
}

struct ProjectRow: View, Equatable {
    let usage: ProjectUsage, top: UInt64
    let model: Model
    var git: GitInfo? = nil
    static func == (a: Self, b: Self) -> Bool {
        a.usage.root == b.usage.root && a.git == b.git && a.usage.procs.count == b.usage.procs.count && Format.memory(a.top) == Format.memory(b.top)
            && Format.memory(a.usage.memory) == Format.memory(b.usage.memory) && Format.cpu(a.usage.cpu) == Format.cpu(b.usage.cpu)
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").foregroundStyle(.secondary)
            Button(usage.name) { model.show(.processes, query: "project:\(usage.name.replacingOccurrences(of: " ", with: ""))") }
                .buttonStyle(.plain).fontWeight(.medium).lineLimit(1).frame(minWidth: 130, alignment: .leading)
            if let git { Text(git.summary).font(.caption).foregroundStyle(git.dirty ? Color(nsColor: Tone.warning.color) : .secondary).lineLimit(1).frame(minWidth: 60, maxWidth: 190, alignment: .leading) }
            GeometryReader { g in
                Capsule().fill(Color.primary.opacity(0.06))
                Capsule().fill(LinearGradient(colors: [Color(nsColor: Theme.memory), Color(nsColor: Theme.memory2)], startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * CGFloat(Double(usage.memory) / Double(max(1, top))))
            }.frame(height: 6)
            FolderButtons(folder: usage.root)
            Text(usage.procs.count == 1 ? "1 process" : "\(usage.procs.count) processes").foregroundStyle(.secondary).frame(width: 96, alignment: .trailing)
            Text(Format.cpu(usage.cpu)).frame(width: 60, alignment: .trailing)
            Text(Format.memory(usage.memory)).frame(width: 72, alignment: .trailing)
            IconButton("stop.circle", "Stop \(usage.name)'s processes") { model.stopProject(usage) }
        }.font(.callout).monospacedDigit().padding(.vertical, 8).help(usage.root)
    }
}

struct Inspector: View {
    let model: Model
    @ObservedObject var store: DetailStore
    var body: some View {
        if let p = store.proc {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    InspectorHeader(icon: Icons.icon(p), title: p.label, subtitle: "\(p.project ?? p.name) · PID \(p.pid)")
                    ProcessNotices(proc: p)
                    if p.cwd.count > 1 { FolderButtons(folder: p.projectRoot ?? p.cwd) }
                    HStack {
                        Button("Stop…") { model.stop([p], what: p.label, force: false) }.destructiveAction()
                        Button("Stop with Children…") { model.stopTree(p) }.destructiveAction()
                        Button("Logs") { model.showLogs(p.label, proc: p, root: p.projectRoot) }
                    }.controlSize(.small).secondaryAction()
                    UsageGraphs(proc: p, detail: store.detail)
                    ProcessFacts(proc: p, store: store)
                }.padding(Metrics.page).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Empty(title: "No process selected", icon: "cursorarrow.click", text: "Select a row to see its command, folder, sockets and history.")
        }
    }
}

struct MenuPanel: View {
    let model: Model
    @ObservedObject var live: Live
    @ObservedObject var store: DigestStore
    let openMain: () -> Void
    @AppStorage("menuBar") private var shown = true
    @AppStorage("dismissed") private var dismissed = ""
    var body: some View {
        let s = live.stats, servers = store.digest.servers
        let mem = Double(s.memoryUsed) / Double(max(1, s.memoryTotal)), disk = s.diskTotal > 0 ? 1 - Double(s.diskFree) / Double(s.diskTotal) : 0
        // The same "Worth a look" as Overview (dismissed ones stay hidden), most serious first.
        let gone = Set(dismissed.split(separator: "\n").map(String.init))
        let rank: (Tone) -> Int = { [.critical: 0, .warning: 1][$0] ?? 2 }
        let worth = store.digest.insights.filter { !gone.contains($0.id) }.sorted { rank($0.kind.tone) < rank($1.kind.tone) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                GaugeBlock(value: s.cpu / 100, text: "\(Int(s.cpu.rounded()))%", caption: "CPU", from: Theme.cpu, to: Theme.cpu2, size: 78)
                Spacer()
                GaugeBlock(value: mem, text: "\(Int((mem * 100).rounded()))%", caption: "Memory", from: s.pressure >= 4 ? Theme.critical : Theme.memory, to: Theme.memory2, size: 78)
                Spacer()
                GaugeBlock(value: disk, text: "\(Int((disk * 100).rounded()))%", caption: "Disk", from: Theme.disk, to: Theme.disk2, size: 78)
            }.padding(.horizontal, 8)
            HStack {
                Label(Format.rate(s.down), systemImage: "arrow.down").foregroundStyle(Color(nsColor: Theme.network))
                Spacer()
                Label(Format.rate(s.up), systemImage: "arrow.up").foregroundStyle(Color(nsColor: Theme.network2))
            }.font(.callout.monospacedDigit())
            if !worth.isEmpty {
                Divider()
                InspectorSection(title: "Worth a look") {
                    ForEach(worth.prefix(2)) { i in
                        Button { model.section = .overview; openMain() } label: {
                            Label { Text(i.title).lineLimit(1).truncationMode(.tail) } icon: { Image(systemName: i.kind.symbol).foregroundStyle(Color(nsColor: i.kind.tone.color)) }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).font(.callout).help(i.text)
                    }
                    if worth.count > 2 { Text("and \(worth.count - 2) more on Overview").font(.caption).foregroundStyle(.secondary) }
                }
            }
            if Module.stacks.isOn, !model.stacks.stacks.isEmpty {
                Divider()
                MenuProjects(model: model, stacks: model.stacks, health: model.health, procs: live.snapshot?.procs ?? [], openMain: openMain)
            }
            Divider()
            InspectorSection(title: "Servers") {
                if servers.isEmpty { Text("Nothing is listening.").font(.callout).foregroundStyle(.secondary) }
                ForEach(servers.prefix(model.stacks.stacks.isEmpty ? 8 : 4)) { x in
                    // A server with a Devtop domain opens by its name, over HTTPS.
                    let named = Module.domains.isOn ? model.localDomains.routes.first { $0.enabled && $0.localPort == x.port } : nil
                    HStack(spacing: 8) {
                        InfoRow(icon: Icons.icon(x.proc), title: named?.sampleHost ?? model.docker.container(x)?.name ?? x.proc.project ?? x.proc.label, value: ":\(x.port)")
                        if let named { IconButton("safari", "Open \(named.sampleHost)") { URL(string: model.localDomains.url(named)).map { _ = NSWorkspace.shared.open($0) } } }
                        else if !DevServer.isService(x.proc) { IconButton("safari", "Open :\(String(x.port)) in browser") { x.url.map { _ = NSWorkspace.shared.open($0) } } }
                    }
                }
            }
            Divider()
            InspectorSection(title: "Using the most CPU") {
                ForEach(store.digest.busiest, id: \.key) { p in ProcessLine(proc: p, value: Format.cpu(p.cpu)) }
            }
            Divider()
            HStack {
                Button("Open Window", action: openMain).primaryAction()
                Spacer()
                Button("Hide from Menu Bar") { shown = false }.secondaryAction()
                Button("Quit") { NSApp.terminate(nil) }.secondaryAction()
            }.controlSize(.small)
        }
        .padding(16).frame(width: 340)
    }
}

/// Processes at a glance: how many, what they use, and how many belong to your projects or listen on a port.
struct ProcessSummary: View {
    let model: Model
    @ObservedObject var live: Live
    @ObservedObject var store: DigestStore
    var body: some View {
        let procs = live.snapshot?.procs ?? []
        let busiest = procs.max { ($0.cpu ?? 0) < ($1.cpu ?? 0) }, largest = procs.max { ($0.memory ?? 0) < ($1.memory ?? 0) }
        let mine = procs.filter { $0.projectRoot != nil }, roots = Set(mine.compactMap(\.projectRoot))
        let servers = store.digest.servers
        FigureStrip {
            SummaryFigure(icon: "list.bullet", title: "Processes", value: "\(procs.count)", "running now", Theme.disk).filters("", model: model, what: "processes")
            SummaryFigure(icon: "cpu", title: "CPU", value: Format.cpu(procs.reduce(0) { $0 + ($1.cpu ?? 0) }), busiest.map { "most: \($0.name)" } ?? "–", Theme.cpu).filters("cpu>1", model: model, what: "processes using CPU")
            SummaryFigure(icon: "memorychip", title: "Memory", value: Format.memory(procs.reduce(0) { $0 + ($1.memory ?? 0) }), largest.map { "most: \($0.name)" } ?? "–", Theme.memory).filters("mem>500", model: model, what: "processes over 500 MB")
            SummaryFigure(icon: "folder", title: "In your projects", value: "\(mine.count)", "across \(roots.count) \(roots.count == 1 ? "project" : "projects") · \(Set(servers.map(\.port)).count) \(Set(servers.map(\.port)).count == 1 ? "port" : "ports")", Theme.cpu2).filters("is:project", model: model, what: "processes in your projects")
        }
    }
}


/// The solid strip behind the toolbar (see the detail column), as tall as the top safe area, with a line under it.
struct HeaderBand: View {
    var body: some View {
        GeometryReader { g in
            let h = g.safeAreaInsets.top
            VStack(spacing: 0) {
                BackdropFill().frame(height: h)
                RowDivider()
            }
            .offset(y: -h)
        }
        .accessibilityHidden(true)
    }
}

/// The toolbar's search field: the same outlined box as every field, with ⌘F, Return and Esc.
struct ToolbarSearch: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var submit: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $text).help("Search by name, or filter: port:3000  project:name  cpu>20  mem>500")
                .textFieldStyle(.plain).focused(focus).onSubmit(submit)
                .onExitCommand { text = ""; focus.wrappedValue = false }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Clear")
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 240, height: Metrics.smallControl)
        .modifier(ControlBox())
        .accessibilityElement(children: .contain).accessibilityLabel("Search")
    }
}


private struct TrailingWhen: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.toolbarTrailing() } else { content } }
}

/// A sheet opened for a screenshot in demo mode.
struct DemoSheet: Identifiable { let name: String; var id: String { name } }
