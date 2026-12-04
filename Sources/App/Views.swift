import Engine
import SwiftUI

/// Core Animation layers: far cheaper to update than a SwiftUI Canvas.
struct Sparkline: NSViewRepresentable {
    let values: [Float]
    var top: Float? = nil
    var color: Color = .accentColor
    func makeNSView(context: Context) -> SparkView { SparkView() }
    func updateNSView(_ v: SparkView, context: Context) { v.set(values, top, NSColor(color)) }
}

final class SparkView: NSView {
    private let line = CAShapeLayer(), area = CAShapeLayer()
    private var values: [Float] = [], top: Float?, color = NSColor.controlAccentColor
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        line.fillColor = nil; line.lineWidth = 1.5; line.lineJoin = .round
        layer?.addSublayer(area); layer?.addSublayer(line)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    func set(_ v: [Float], _ t: Float?, _ c: NSColor) {
        guard v != values || t != top || c != color else { return }
        values = v; top = t; color = c; redraw()
    }
    override func layout() { super.layout(); redraw() }
    override func viewDidChangeEffectiveAppearance() { redraw() }
    private func redraw() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        guard values.count > 1, bounds.width > 0 else { line.path = nil; area.path = nil; return }
        let hi = max(top ?? (values.max() ?? 1) * 1.15, 0.001), step = bounds.width / CGFloat(values.count - 1)
        let p = CGMutablePath()
        p.addLines(between: values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: 1 + CGFloat(min($0.element / hi, 1)) * (bounds.height - 2)) })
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
    @State private var welcome = !UserDefaults.standard.bool(forKey: "welcomed") && ProcessInfo.processInfo.environment["DEVTOP_E2E"] == nil && ProcessInfo.processInfo.environment["DEVTOP_SNAPSHOT"] == nil && !Demo.on
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        NavigationSplitView {
            // The system sidebar: Liquid Glass on macOS 26, the translucent sidebar before that.
            List(selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) {
                SwiftUI.Section("Develop") { ForEach(Section.develop) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
                SwiftUI.Section("System") { ForEach([Section.processes, .tree]) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
            }
            .safeAreaInset(edge: .bottom) { if model.section != .overview { SidebarStats(live: model.live) } } // Overview shows these, larger
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                // GeometryReader sizes itself from the window alone, so live numbers changing size inside a screen
                // re-lay out that screen only, not the whole window (which also recomputed its minimum size every tick).
                GeometryReader { _ in
                    Group {
                        switch model.section {
                        case .overview: Overview(model: model)
                        case .agents: AgentsScreen(model: model, store: model.digests, git: model.git, extras: model.extras)
                        case .docker: DockerScreen(model: model, store: model.docker)
                        case .history: HistoryScreen(model: model)
                        case .storage: StorageScreen(model: model, store: model.storage)
                        case .stacks: StacksScreen(model: model, store: model.stacks, live: model.live)
                        case .services: ServicesScreen(model: model, live: model.live, checks: model.checks)
                        case .databases: DatabasesScreen(model: model)
                        case .brew: BrewScreen(model: model, live: model.live)
                        case .sites: SitesScreen(model: model)
                        case .network: NetworkScreen(model: model, store: model.net)
                        default: ProcessTable(model: model, section: model.section, query: model.query)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }.frame(minWidth: 640, minHeight: 440)
            }
            .inspector(isPresented: Binding(get: { model.inspector && model.section.isTable }, set: { model.inspector = $0 })) {
                Group {
                    if let r = model.projectRoot, model.section == .projects { ProjectInspector(root: r, model: model, live: model.live, git: model.git) }
                    else { Inspector(model: model, store: model.details) }
                }.inspectorColumnWidth(min: 260, ideal: 300, max: 420)
            }
            .toolbarBackground(.hidden, for: .windowToolbar) // the backdrop runs up behind the glass toolbar
            .navigationTitle(model.section.rawValue)
            // Native toolbar search field, Liquid Glass on macOS 26.
            .searchable(text: $model.query, placement: .toolbar, prompt: "Search  port:3000  project:name  cpu>20")
            .searchFocus($searching)
            .onSubmit(of: .search) { if [.overview, .history].contains(model.section), !model.query.isEmpty { model.section = .processes } }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    FilterMenu(model: model)
                    Button { model.palette = true } label: { Label("Commands", systemImage: "command") }
                        .help("Commands (⌘K)")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { model.diagnoseSheet = true } label: { Label("Diagnose", systemImage: "stethoscope") }
                        .help("Why is my Mac slow? (⇧⌘D)").keyboardShortcut("d", modifiers: [.command, .shift])
                    Button { model.paused.toggle(); if !model.paused { model.tick() } } label: {
                        Label(model.paused ? "Resume" : "Pause", systemImage: model.paused ? "play.fill" : "pause.fill")
                    }.help(model.paused ? "Resume updates (⌘.)" : "Pause updates (⌘.)").keyboardShortcut(".", modifiers: .command)
                    Button { model.inspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                        .help("Show or hide the inspector (⌥⌘I)").keyboardShortcut("i", modifiers: [.command, .option])
                        .disabled(!model.section.isTable)
                }
            }
        }
        .background {
            Group {
                Button("") { model.palette.toggle() }.keyboardShortcut("k", modifiers: .command)
                Button("") { searching = true }.keyboardShortcut("f", modifiers: .command)
                // ⌘1–⌘9 for the first nine sidebar items.
                ForEach(Array((Section.develop + [.processes, .tree]).prefix(9).enumerated()), id: \.element) { i, s in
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
        .frame(minWidth: 860, minHeight: 520)
        .background { Backdrop() } // behind the whole window, so the sidebar floats as glass over it
        .sheet(item: $model.logs) { LogViewer(request: $0) }
        .sheet(isPresented: $model.diagnoseSheet) { DiagnoseSheet(model: model) }
        .sheet(item: $model.domainTarget) { DomainSheet(server: $0, model: model, store: model.domains) }
        .sheet(isPresented: $welcome) { WelcomeSheet(store: model.modules) }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in
            if n.object as? String == "welcome" { welcome = true } else if n.object as? String == "close" { welcome = false }
            if n.object as? String == "settings" { openSettings() }
        }
        .onAppear { model.openMain = { openWindow(id: "main") } }
    }

}

/// Quick filters, as a native toolbar menu. Each one adds or removes a search term.
struct FilterMenu: View {
    @ObservedObject var model: Model
    private static let filters = [("Servers", "is:server", "network"), ("Busy (over 20% CPU)", "cpu>20", "flame"), ("Over 500 MB", "mem>500", "memorychip")]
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
            Label("Filter", systemImage: active > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .help(active > 0 ? "\(active) filter\(active == 1 ? "" : "s") on" : "Filter processes")
    }
}

extension View {
    /// ⌘F focuses the toolbar search field (macOS 15+; older systems use the field directly).
    @ViewBuilder func searchFocus(_ f: FocusState<Bool>.Binding) -> some View {
        if #available(macOS 15, *) { searchFocused(f) } else { self }
    }
}

struct SidebarStats: View {
    @ObservedObject var live: Live
    var body: some View {
        let s = live.stats
        VStack(alignment: .leading, spacing: 10) {
            row("CPU", String(format: "%.0f%%", s.cpu), live.cpu, Color(nsColor: Theme.cpu))
            row("Memory", Format.memory(s.memoryUsed), live.memory, Color(nsColor: s.pressure >= 4 ? Theme.critical : Theme.memory))
        }.padding(14)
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
    @State private var width: CGFloat = 0
    var body: some View {
        ScrollView {
          GlassGroup {
            VStack(alignment: .leading, spacing: Metrics.section) {
                OverviewMetrics(live: model.live)
                // Wide windows put status beside the work instead of below it.
                if width >= 1080 {
                    HStack(alignment: .top, spacing: Metrics.section) {
                        OverviewMain(model: model, store: model.digests, git: model.git, docker: model.docker, domains: model.domains)
                        OverviewSide(model: model, store: model.digests, docker: model.docker, events: model.events).frame(width: min(460, max(330, width * 0.27)))
                    }
                } else {
                    OverviewSide(model: model, store: model.digests, docker: model.docker, events: model.events, insightsOnly: true)
                    OverviewMain(model: model, store: model.digests, git: model.git, docker: model.docker, domains: model.domains)
                    OverviewSide(model: model, store: model.digests, docker: model.docker, events: model.events, skipInsights: true)
                }
            }.padding(Metrics.page)
          }
        }
        .softTopEdge()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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
            UpdatedNote()
            Block(title: "Running servers", count: d.servers.count, link: "All ports", go: { model.show(.ports) }) {
                if d.servers.isEmpty { Text("No project is listening on a port. Start a dev server and it will appear here.").foregroundStyle(.secondary).card() }
                else {
                    FillGrid(count: d.servers.count, minimum: 240, maximum: 520) {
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
        .onAppear(perform: UpdatedNote.firstRun)
    }
}

struct OverviewSide: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var docker: DockerStore
    @ObservedObject var events: EventStore
    var insightsOnly = false, skipInsights = false
    @AppStorage("dismissed") private var dismissed = ""
    var body: some View {
        let d = store.digest, gone = Set(dismissed.split(separator: "\n").map(String.init))
        let insights = d.insights.filter { !gone.contains($0.id) }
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
                if docker.available == true, !docker.containers.isEmpty {
                    Block(title: "Containers", count: docker.containers.filter(\.running).count, link: "Docker", go: { model.show(.docker) }) {
                        VStack(spacing: Metrics.inner) {
                            ForEach(docker.containers.filter(\.running).prefix(6)) { c in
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
                    Button("Stop…") { if let p = model.live.snapshot?.procs.first(where: { $0.key == i.key }) { model.stopTree(p) } }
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

    private func cpu(_ s: SystemStats) -> some View {
        MetricCard(title: "CPU", icon: "cpu", tint: Theme.cpu) {
            HStack(spacing: 14) {
                GaugeBlock(value: s.cpu / 100, text: "\(Int(s.cpu.rounded()))%", caption: "CPU", from: Theme.cpu, to: Theme.cpu2, size: 80)
                VStack(spacing: 6) {
                    Stat(name: "User", value: "\(Int(s.user.rounded()))%")
                    Stat(name: "System", value: "\(Int(s.kernel.rounded()))%")
                    if s.efficiencyCores > 0 {
                        Stat(name: "Performance", value: s.average(s.efficiencyCores..<max(s.efficiencyCores, s.cores.count)).map { "\(Int($0.rounded()))%" } ?? "–", color: Theme.cpu)
                        Stat(name: "Efficiency", value: s.average(0..<s.efficiencyCores).map { "\(Int($0.rounded()))%" } ?? "–", color: Theme.cpu2)
                    }
                }
            }
            Sparkline(values: live.cpu, top: 100, color: Color(nsColor: Theme.cpu)).frame(maxHeight: .infinity)
            CoreBars(values: s.cores.map { ($0 / 5).rounded() * 5 }, efficiency: s.efficiencyCores).frame(height: 34)
        }
    }

    private func memory(_ s: SystemStats) -> some View {
        let used = Double(s.memoryUsed) / Double(max(1, s.memoryTotal))
        let tint = s.pressure >= 4 ? Theme.critical : Theme.memory
        return MetricCard(title: "Memory", icon: "memorychip", tint: tint) {
            HStack(spacing: 10) {
                GaugeBlock(value: used, text: "\(Int((used * 100).rounded()))%", caption: s.pressure >= 4 ? "Critical" : s.pressure >= 2 ? "High" : "Normal", from: tint, to: Theme.memory2, size: 80)
                VStack(spacing: 6) {
                    Stat(name: "App", value: Format.memory(s.app), color: Theme.memory)
                    Stat(name: "Wired", value: Format.memory(s.wired), color: Theme.critical)
                    Stat(name: "Compr.", value: Format.memory(s.compressed), color: Theme.memory2)
                    Stat(name: "Swap", value: Format.memory(s.swapUsed))
                }
            }
            MemoryBar(parts: [("App", s.app, Theme.memory), ("Wired", s.wired, Theme.critical), ("Compressed", s.compressed, Theme.memory2),
                              ("Cached", s.cached, Theme.cpu), ("Free", s.free, NSColor.quaternaryLabelColor)])
            Sparkline(values: live.memory, top: 100, color: Color(nsColor: Theme.memory)).frame(maxHeight: .infinity)
        }
    }

    private func network(_ s: SystemStats) -> some View {
        let top = max((live.down.max() ?? 0), (live.up.max() ?? 0), 50_000) * 1.1
        return MetricCard(title: "Network", icon: "arrow.up.arrow.down", tint: Theme.network) {
            HStack(spacing: 14) {
                rate("arrow.down", Format.rate(s.down), "Download", Theme.network)
                rate("arrow.up", Format.rate(s.up), "Upload", Theme.network2)
            }
            ZStack {
                Sparkline(values: live.down, top: top, color: Color(nsColor: Theme.network))
                Sparkline(values: live.up, top: top, color: Color(nsColor: Theme.network2))
            }.frame(maxHeight: .infinity)
            Stat(name: "Received since opening", value: Format.traffic(s.received))
            Stat(name: "Sent since opening", value: Format.traffic(s.sent))
        }
    }
    private func rate(_ icon: String, _ v: String, _ t: String, _ c: NSColor) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(t, systemImage: icon).font(.caption).foregroundStyle(Color(nsColor: c))
            Text(v).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func disk(_ s: SystemStats) -> some View {
        let used = s.diskTotal > s.diskFree ? s.diskTotal - s.diskFree : 0, f = Double(used) / Double(max(1, s.diskTotal))
        let tint = f > 0.92 ? Theme.critical : Theme.disk
        let top = max(live.diskRead.max() ?? 0, live.diskWrite.max() ?? 0, 1_000_000) * 1.1
        // Same layout as CPU and Memory: the gauge beside its figures, then live activity like Network.
        return MetricCard(title: "Disk", icon: "internaldrive", tint: tint) {
            HStack(spacing: 14) {
                GaugeBlock(value: f, text: "\(Int((f * 100).rounded()))%", caption: "Used", from: tint, to: Theme.disk2, size: 80)
                VStack(spacing: 6) {
                    Stat(name: "Used", value: Format.bytes(used), color: tint)
                    Stat(name: "Free", value: Format.bytes(s.diskFree), color: Theme.disk2)
                    Stat(name: "Total", value: Format.bytes(s.diskTotal))
                }
            }
            ZStack {
                Sparkline(values: live.diskRead, top: Float(top), color: Color(nsColor: Theme.disk))
                Sparkline(values: live.diskWrite, top: Float(top), color: Color(nsColor: Theme.disk2))
            }.frame(maxHeight: .infinity)
            HStack(spacing: 14) {
                rate("arrow.down.doc", Format.rate(live.readRate), "Read", Theme.disk)
                rate("arrow.up.doc", Format.rate(live.writeRate), "Write", Theme.disk2)
            }
        }
    }
}

struct ServerCard: View, Equatable {
    let server: Server
    let model: Model
    var container: Container? = nil
    var tunnel: Tunnel? = nil
    var domains: [LocalDomain] = []
    private let stats: String
    @State private var health: String?
    @State private var checking = false
    init(server: Server, model: Model, container: Container? = nil, tunnel: Tunnel? = nil, domains: [LocalDomain] = []) {
        self.server = server; self.model = model; self.container = container; self.tunnel = tunnel; self.domains = domains
        stats = container.map { "\(Format.cpu($0.cpu)) · \(Format.memory($0.memory)) · \($0.status)" } ?? server.stats
    }
    static func == (a: Self, b: Self) -> Bool {
        a.server.id == b.server.id && a.stats == b.stats && a.container?.id == b.container?.id && a.server.exposed == b.server.exposed && a.server.proc.label == b.server.proc.label && a.tunnel == b.tunnel && a.domains == b.domains
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(verbatim: ":\(server.port)").font(.system(size: 20, weight: .semibold, design: .monospaced))
                    Spacer()
                    if let tunnel {
                        Label("Public", systemImage: "globe").font(.caption).foregroundStyle(Color(nsColor: Theme.memory))
                            .help(tunnel.url.map { "\(tunnel.name) makes this port reachable from the internet at \($0)" } ?? "\(tunnel.name) makes this port reachable from the internet")
                    } else if server.exposed {
                        Label("Network", systemImage: "wifi").font(.caption).foregroundStyle(Color(nsColor: Theme.memory))
                            .help("Other devices on your network may be able to reach this port")
                    }
                }
                HStack(spacing: 8) {
                    Image(nsImage: Icons.icon(server.proc)).frame(width: Metrics.icon, height: Metrics.icon)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(container?.name ?? server.proc.project ?? server.proc.label).fontWeight(.medium).lineLimit(1)
                        Text(container.map { "Docker · \($0.image)" } ?? (server.proc.project == nil ? server.proc.name : server.proc.label)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                DomainLine(domains: domains, offerAdd: !DevServer.isService(server.proc) || [80, 443, 8080].contains(server.port)) { model.domainTarget = server }
                HStack(spacing: 10) {
                    Text(health ?? stats)
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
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
            if let git { Text(git.summary).font(.caption).foregroundStyle(git.dirty ? Color(nsColor: Theme.memory) : .secondary).lineLimit(1).frame(minWidth: 60, maxWidth: 190, alignment: .leading) }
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
                    if p.zombie { Notice(symbol: "exclamationmark.triangle", tone: .warning, title: "Exited", text: "Its parent has not collected it yet.") }
                    else if p.cpu == nil && p.memory == nil { Notice(symbol: "lock", tone: .neutral, title: "Limited details", text: "Usage for other users' processes needs administrator access.") }
                    if p.cwd.count > 1 { FolderButtons(folder: p.projectRoot ?? p.cwd) }
                    HStack {
                        Button("Stop…") { model.stop([p], what: p.label, force: false) }
                        Button("Stop with Children…") { model.stopTree(p) }
                        Button("Logs") { model.showLogs(p.label, proc: p, root: p.projectRoot) }
                    }.controlSize(.small).secondaryAction()
                    if let d = store.detail, d.memoryHistory.count > 1 {
                        graph("CPU", Format.cpu(p.cpu), d.cpuHistory, Color(nsColor: Theme.cpu))
                        graph("Memory", Format.memory(p.memory), d.memoryHistory, Color(nsColor: Theme.memory))
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        field("Uptime", Format.uptime(p.key))
                        field("User", Format.user(p.uid))
                        if let x = p.diskRead, let w = p.diskWrite { field("Disk", "\(Format.rate(x)) read, \(Format.rate(w)) written") }
                        if let t = store.detail?.threads { field("Threads", "\(t)") }
                        if !p.listeners.isEmpty { field("Listening", p.listeners.map { "\($0.address):\($0.port)" }.joined(separator: "\n")) }
                        if p.cwd.count > 1 { field("Folder", p.cwd) }
                    }
                    block("Command", p.command.isEmpty ? [] : [p.command], copy: p.command)
                    block("Started by", store.ancestors.map { "\($0.label) (\($0.pid))" })
                    if let d = store.detail {
                        list("Sockets", d.sockets)
                        list("Open files", d.files)
                    }
                }.padding(Metrics.page).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Empty(title: "No process selected", icon: "cursorarrow.click", text: "Select a row to see its command, folder, sockets and history.")
        }
    }
    private func graph(_ t: String, _ v: String, _ h: [Float], _ c: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(t).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }.font(.caption)
            Sparkline(values: h, color: c).frame(height: 40)
        }
    }
    private func field(_ k: String, _ v: String) -> some View {
        GridRow(alignment: .top) {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.callout)
    }
    @ViewBuilder private func block(_ t: String, _ lines: [String], copy: String? = nil) -> some View {
        if !lines.isEmpty {
            InspectorSection(title: t) {
                HStack(alignment: .top) {
                    Text(lines.joined(separator: "\n")).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let copy { IconButton("doc.on.doc", "Copy \(t.lowercased())") { Format.copy(copy) } }
                }
                .padding(10).well()
            }
        }
    }
    @ViewBuilder private func list(_ t: String, _ rows: [String]) -> some View {
        if !rows.isEmpty {
            DisclosureGroup {
                Text(rows.prefix(200).joined(separator: "\n")).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text("\(t)  \(rows.count)").font(.subheadline.weight(.semibold)) }
        }
    }
}

struct MenuPanel: View {
    let model: Model
    @ObservedObject var live: Live
    @ObservedObject var store: DigestStore
    let openMain: () -> Void
    @AppStorage("menuBar") private var shown = true
    var body: some View {
        let s = live.stats, servers = store.digest.servers
        let mem = Double(s.memoryUsed) / Double(max(1, s.memoryTotal)), disk = s.diskTotal > 0 ? 1 - Double(s.diskFree) / Double(s.diskTotal) : 0
        let conflicts = store.digest.insights.filter { $0.kind == .conflict }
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
            ForEach(conflicts.prefix(3)) { c in
                Notice(symbol: c.kind.symbol, tone: c.kind.tone, title: c.title, text: c.text)
            }
            Divider()
            InspectorSection(title: "Servers") {
                if servers.isEmpty { Text("Nothing is listening.").font(.callout).foregroundStyle(.secondary) }
                ForEach(servers.prefix(8)) { x in
                    HStack(spacing: 8) {
                        InfoRow(icon: Icons.icon(x.proc), title: model.docker.container(x)?.name ?? x.proc.project ?? x.proc.label, value: ":\(x.port)")
                        if !DevServer.isService(x.proc) { IconButton("safari", "Open :\(String(x.port)) in browser") { x.url.map { _ = NSWorkspace.shared.open($0) } } }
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
