import SwiftUI
import Engine

// Overview, calm: four figures for the Mac, the stack map as the headline, your servers as a table with one or two
// actions a row (the rest under ⋯), and a short list of what is worth a look. Details live on their own screens.

/// The Mac in one strip: CPU, memory, network and disk, each a figure, one line and a small chart. Click for its screen.
struct SystemStrip: View {
    let model: Model
    @ObservedObject var live: Live
    var body: some View {
        let s = live.stats
        let used = Double(s.memoryUsed) / Double(max(1, s.memoryTotal))
        let pressure = s.pressure >= 4 ? "Pressure critical" : s.pressure >= 2 ? "Pressure high" : "Pressure normal"
        let disk = s.diskTotal > 0 ? Double(s.diskTotal - s.diskFree) / Double(s.diskTotal) : 0
        HStack(spacing: 0) {
            cell(.processes, SummaryFigure(icon: "cpu", title: "CPU", value: "\(Int(s.cpu.rounded()))%", "\(live.snapshot?.procs.count ?? 0) processes", Theme.cpu),
                 Sparkline(values: live.cpu, top: max(25, (live.cpu.max() ?? 0) * 1.25), color: Color(nsColor: Theme.cpu)),
                 FactLine([("User", "\(Int(s.user.rounded()))%"), ("System", "\(Int(s.kernel.rounded()))%"), ("Cores", s.cores.isEmpty ? "" : "\(s.cores.count)")]))
            divider
            cell(.processes, SummaryFigure(icon: "memorychip", title: "Memory", value: "\(Int((used * 100).rounded()))%", "\(Format.memory(s.memoryUsed)) of \(Format.memory(s.memoryTotal)) · \(pressure.lowercased().capitalizedFirst)", s.pressure >= 4 ? Theme.critical : Theme.memory),
                 Sparkline(values: live.memory, top: min(100, (live.memory.max() ?? 100) + 4), bottom: max(0, (live.memory.min() ?? 0) - 8), color: Color(nsColor: Theme.memory)),
                 FactLine([("Apps", Format.memory(s.app)), ("Wired", Format.memory(s.wired)), ("Swap", Format.memory(s.swapUsed))]))
            divider
            cell(.network, SummaryFigure(icon: "arrow.down", title: "Network", value: Format.rate(s.down), "↑ \(Format.rate(s.up))", Theme.network),
                 Sparkline(values: live.down.map { Float($0) }, top: Float(max(Double(live.down.max() ?? 0), 50_000)) * 1.1, color: Color(nsColor: Theme.network)),
                 FactLine([("In", Format.bytes(s.received)), ("Out", Format.bytes(s.sent))]))
            divider
            cell(.storage, SummaryFigure(icon: "internaldrive", title: "Disk", value: "\(Int((disk * 100).rounded()))%", "\(Format.bytes(s.diskFree)) free", Theme.disk),
                 FillBar(fraction: disk, color: Theme.disk).frame(height: 6).padding(.vertical, 10),
                 FactLine([("Used", Format.bytes(s.diskTotal > s.diskFree ? s.diskTotal - s.diskFree : 0)), ("of", Format.bytes(s.diskTotal))]))
        }
        .padding(.vertical, Metrics.cardPadding)
        .contentPanel(cornerRadius: Metrics.radius)
    }
    private var divider: some View { Rectangle().fill(Color(nsColor: Theme.border)).frame(width: 1).padding(.vertical, 2) }
    private func cell<Chart: View>(_ s: Section, _ figure: SummaryFigure, _ chart: Chart, _ facts: FactLine) -> some View {
        Button { model.show(s) } label: {
            VStack(alignment: .leading, spacing: 8) {
                figure
                chart.frame(height: 26)
                facts
            }
            .padding(.horizontal, Metrics.cardPadding + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(s.rawValue)")
    }
}

/// Running servers as a table: what it is, where to open it, whether others can reach it, its port and its load.
struct ServerTable: View {
    let model: Model
    let servers: [Server]
    let tunnels: [Tunnel]
    @ObservedObject var docker: DockerStore
    @ObservedObject var domains: DomainStore
    var title = "Running servers"
    var limit = 10
    var showLink = true
    @Environment(\.windowSize) private var windowSize
    /// Usage only when the window has room for it; the server's name keeps the rest.
    private var wide: Bool { windowSize.width == 0 || windowSize.width >= 1100 }
    /// Ports Docker holds while Docker Desktop is paused: nothing answers and no container can be named, so they are one row.
    private var pausedPorts: [Server] { docker.paused ? servers.filter { docker.container($0) == nil && DevServer.isContainerHost($0.proc) } : [] }
    private func columns(address: Bool) -> [ColumnSpec] {
        [ColumnSpec(title: "Server")] + (address ? [ColumnSpec(title: "Address", width: 160)] : [])
            + [ColumnSpec(title: "Status", width: 96), ColumnSpec(title: "Port", width: 64)]
            + (wide ? [ColumnSpec(title: "Usage", width: 112, alignment: .trailing)] : [])
    }
    var body: some View {
        let paused = pausedPorts
        let rows = servers.filter { s in !paused.contains { $0.id == s.id } }
        let address = rows.contains { !domains.on($0.port).isEmpty }
        SectionCard(title, detail: "\(servers.count)", link: showLink ? "All servers" : nil, go: { model.show(.ports) }) {
            if servers.isEmpty {
                Text("No project is listening on a port. Start a dev server and it appears here.")
                    .foregroundStyle(.secondary).padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    ColumnHeader(columns: columns(address: address), trailing: Metrics.rowActions)
                    let shown = Array(rows.prefix(limit))
                    ForEach(shown) { s in
                        ServerTableRow(server: s, model: model, container: docker.container(s), dockerPaused: docker.paused, lastName: docker.lastNames[s.port],
                                       tunnel: tunnels.first { $0.port == s.port }, domains: domains.on(s.port), showAddress: address,
                                       last: s.id == shown.last?.id && rows.count <= limit && paused.isEmpty)
                    }
                    if !paused.isEmpty { pausedRow(paused, address: address) }
                    if rows.count > limit {
                        ShowAllButton(count: rows.count) { model.show(.ports) }
                    }
                }
            }
        }
    }
    private func pausedRow(_ list: [Server], address: Bool) -> some View {
        let ports = list.map(\.port).sorted()
        let names = ports.compactMap { docker.lastNames[$0] }
        return HoverRow(last: true) {
            HStack(spacing: 10) {
                Image(nsImage: Icons.icon(list[0].proc, side: 26)).resizable().interpolation(.high).frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Docker Desktop").fontWeight(.medium).lineLimit(1)
                    Text(names.isEmpty ? "\(ports.count) \(ports.count == 1 ? "port" : "ports") held while paused" : names.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if address { Color.clear.frame(width: 160, height: 1) }
            StatusTag("Paused", .warning).frame(width: 96, alignment: .leading)
                .help("Docker Desktop is paused, so nothing answers on these ports. Resume it from Docker's menu.")
            Text(ports.count == 1 ? ":\(ports[0])" : "\(ports.count) ports").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading).help(ports.map { ":\($0)" }.joined(separator: " "))
            if wide { Text("–").foregroundStyle(.tertiary).frame(width: 112, alignment: .trailing) }
            HStack(spacing: 6) {
                if let app = Integrations.others.first(where: { $0.name == "Docker" }) {
                    SquareIconButton("play.fill", "Open Docker Desktop to resume it") { Integrations.launch(app) }
                }
            }.frame(width: Metrics.rowActions, alignment: .trailing)
        }
    }
}

struct ServerTableRow: View {
    let server: Server
    let model: Model
    var container: Container?
    var dockerPaused = false
    /// The container last seen on this port, when Docker can't say now.
    var lastName: String? = nil
    var tunnel: Tunnel?
    var domains: [LocalDomain]
    var showAddress = true
    var last: Bool
    @State private var shareRequest = false
    @State private var phone = false
    @Environment(\.windowSize) private var windowSize
    @Environment(\.peeked) private var peeked
    /// Its details are in the panel beside the list.
    private var shown: Bool { peeked?.key == server.proc.key && peeked?.port == server.port }
    /// A Docker port whose container Docker can't name right now (paused, or its API unreachable).
    private var unknownContainer: Bool { container == nil && DevServer.isContainerHost(server.proc) }
    private var paused: Bool { unknownContainer && dockerPaused }
    private var name: String { container?.name ?? (unknownContainer ? lastName : nil) ?? server.proc.project ?? server.proc.label }
    private var subtitle: String {
        if paused { return "Docker Desktop is paused" }
        if unknownContainer { return "Docker · its container can't be read" }
        let f = Frameworks.of(server.proc, container: container)
        if let container { return f.map { "\($0.name) · Docker" } ?? "Docker · \(container.image)" }
        let what = f?.title ?? (server.proc.project == nil ? server.proc.name : server.proc.label)
        return "\(what) · up \(Format.uptime(server.proc.key)) · " + (server.workers.isEmpty ? "PID \(String(server.proc.pid))" : "\(server.procs.count) processes")
    }
    private var web: Bool { !paused && (!DevServer.isService(server.proc) || [80, 443, 8080].contains(server.port)) }
    private var usage: String {
        // Docker's own process is the whole VM: the same figure on every row says nothing about this container.
        if unknownContainer { return "–" }
        return container.map { "\(Format.cpu($0.cpu)) · \(Format.memory($0.memory))" } ?? "\(Format.cpu(server.cpu)) · \(Format.memory(server.memory))"
    }
    var body: some View {
        HoverRow(selected: shown, last: last, action: { model.inspect(server.proc.key, port: server.port) }) {
            HStack(spacing: 10) {
                Image(nsImage: Icons.icon(server.proc, side: 26, container: container)).resizable().interpolation(.high).frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).fontWeight(.medium).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showAddress { address.frame(width: 160, alignment: .leading) }
            status.frame(width: 96, alignment: .leading)
            PortTag(port: server.port).frame(width: 64, alignment: .leading)
            if windowSize.width == 0 || windowSize.width >= 1100 { // the header drops the column at the same width
                Text(usage).font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).frame(width: 112, alignment: .trailing)
            }
            HStack(spacing: 6) {
                if web { SquareIconButton("safari", "Open in browser") { server.url.map { _ = NSWorkspace.shared.open($0) } } }
                else { Color.clear.frame(width: Metrics.smallControl, height: 1) }
                MoreMenu { menu }.controlSize(.small)
            }
            .frame(width: Metrics.rowActions, alignment: .trailing)
        }
        .help(server.proc.command)
        .modifier(ShareFlow(port: server.port, what: "\(name) · :\(server.port)", shares: model.shares, request: $shareRequest))
        .onAppear { if Demo.on, UserDefaults.standard.integer(forKey: "demoPhone") == Int(server.port) { phone = true } }
        .sheet(isPresented: $phone) { PhoneSheet(server: server, name: name, tunnel: tunnel, shares: model.shares, domains: Module.domains.isOn ? model.localDomains : nil) }
    }
    @ViewBuilder private var address: some View {
        if let d = domains.first {
            Text(d.name).font(.callout).foregroundStyle(Color.accentColor).lineLimit(1).truncationMode(.middle)
                .help(domains.map(\.name).joined(separator: ", "))
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
    @ViewBuilder private var status: some View {
        if tunnel != nil { StatusTag("Public", .critical).help(tunnel?.url.map { "Reachable from the internet at \($0)" } ?? "Reachable from the internet") }
        else if paused { StatusTag("Paused", .warning).help("Docker Desktop is paused, so nothing answers on this port. Resume it from Docker's menu.") }
        else if server.exposed { StatusTag("Network", .warning).help("Other devices on your network may be able to reach this port") }
        else { StatusTag("Running", .good) }
    }
    @ViewBuilder private var menu: some View {
        if web { Button(domains.isEmpty ? "Add a Domain…" : "Edit Domain…") { model.domainTarget = server } }
        if !DevServer.isContainerHost(server.proc) {
            Button("Show Logs") { model.showLogs(server.proc.project.map { "\($0) :\(server.port)" } ?? server.proc.label, proc: server.proc, root: server.proc.projectRoot) }
        }
        if let u = Integrations.databaseURL(server) { Button("Open in TablePlus") { NSWorkspace.shared.open(u) } }
        if let u = server.url { Button("Copy Address") { Format.copy(domains.first.map { "https://\($0.name)" } ?? u.absoluteString) } }
        if let url = tunnel?.url { Button("Copy Public Address") { Format.copy(url) } }
        if tunnel == nil && web { Button("Share on a Public Link…") { shareRequest = true } }
        if web { Button("Open on Your Phone…") { phone = true } }
        if server.exposed, let ip = Integrations.lanAddress() { Button("Copy Network Address") { Format.copy("http://\(ip):\(server.port)") } }
        Button(shown ? "Hide Details" : "Show Details") { model.inspect(server.proc.key, port: server.port) }
        if container != nil || !DevServer.isContainerHost(server.proc) {
            Divider()
            Button("Stop Server", role: .destructive) { model.stopServer(server) }
        }
    }
}

/// What is worth a look, one line each: an icon, what it is, and the one thing to do about it. The explanation is in
/// the tooltip; Inspect and Dismiss are under ⋯.
struct AttentionList: View {
    let model: Model
    @ObservedObject var store: DigestStore
    /// Only these kinds (Servers shows port problems only); nil for all.
    var kinds: Set<Insight.Kind>? = nil
    /// Leave it out entirely when there is nothing, instead of saying all is well.
    var hideWhenEmpty = false
    /// Project notes depend on git status, which arrives after the processes do.
    @ObservedObject private var git: GitStore
    init(model: Model, store: DigestStore, kinds: Set<Insight.Kind>? = nil, hideWhenEmpty: Bool = false) {
        self.model = model; self.store = store; self.kinds = kinds; self.hideWhenEmpty = hideWhenEmpty; git = model.git
    }
    @AppStorage("dismissed") private var dismissed = ""
    var body: some View {
        let gone = Set(dismissed.split(separator: "\n").map(String.init))
        let items = store.digest.insights.filter { !gone.contains($0.id) && (kinds?.contains($0.kind) ?? true) }
        // Overview (all kinds) also gets notes about saved projects.
        let notes = kinds == nil ? ProjectNotes.all(model).filter { !gone.contains($0.id) } : []
        if !(items.isEmpty && notes.isEmpty && hideWhenEmpty) { list(items, notes) }
    }
    private func list(_ items: [Insight], _ notes: [ProjectNote]) -> some View {
        SectionCard("Worth a look", detail: items.isEmpty && notes.isEmpty ? nil : "\(items.count + notes.count)") {
            if items.isEmpty && notes.isEmpty {
                Label("Everything looks normal", systemImage: "checkmark.circle").foregroundStyle(Color(nsColor: Tone.good.color))
                    .padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    let shown = Array(items.prefix(5)), extra = Array(notes.prefix(max(0, 6 - shown.count)))
                    ForEach(shown) { i in row(i, last: extra.isEmpty && i.id == shown.last?.id) }
                    ForEach(extra) { n in noteRow(n, last: n.id == extra.last?.id) }
                }
            }
        }
    }
    private func noteRow(_ n: ProjectNote, last: Bool) -> some View {
        HoverRow(last: last) {
            Image(systemName: n.symbol).foregroundStyle(Color(nsColor: n.tone.color)).frame(width: 18)
            Text(n.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).help(n.help)
            if let a = n.action { SquareIconButton(a.symbol, a.help) { a.run() }.controlSize(.small) }
            MoreMenu {
                Button("Dismiss") { dismissed = (dismissed.split(separator: "\n").suffix(60).map(String.init) + [n.id]).joined(separator: "\n") }
            }.controlSize(.small)
        }
    }
    private func row(_ i: Insight, last: Bool) -> some View {
        let root = i.kind == .exposed ? model.live.snapshot?.procs.first { $0.key == i.key }?.projectRoot : nil
        return HoverRow(last: last) {
            Image(systemName: i.kind.symbol).foregroundStyle(Color(nsColor: i.kind.tone.color)).frame(width: 18)
            Text(i.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).help(i.text)
            // Stopping fixes a tunnel or a runaway; a port note needs a look, not a stop. A part that has swollen is
            // wanted back, so it's restarted.
            if i.kind == .leak, let (st, p) = model.stacks.part(of: i.key, procs: model.live.snapshot?.procs ?? []) {
                SquareIconButton("arrow.clockwise", "Restart \(p.name)") { model.stacks.restartRunning(st, p, model: model) }.controlSize(.small)
            } else if let root {
                SquareIconButton("folder", "Show project") { model.openProject(root) }.controlSize(.small)
            } else if ![.unregistered, .wrongPort, .conflict, .exposed].contains(i.kind) {
                SquareIconButton("stop.fill", "Stop it…", tone: .critical) { if let p = model.live.snapshot?.procs.first(where: { $0.key == i.key }) { model.stopTree(p) } }
                    .controlSize(.small)
            } else {
                SquareIconButton("info.circle", "Show details") { model.inspect(i.key) }.controlSize(.small)
            }
            MoreMenu {
                if root == nil { Button("Show Details") { model.inspect(i.key) } }
                Button("Dismiss") { dismissed = (dismissed.split(separator: "\n").suffix(60).map(String.init) + [i.id]).joined(separator: "\n") }
            }.controlSize(.small)
        }
    }
}

/// Coding agents at work, one line each.
struct AgentsList: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @Environment(\.peeked) private var peeked
    var body: some View {
        let agents = store.digest.agents
        if !agents.isEmpty {
            SectionCard("Agents", detail: "\(agents.count)", link: "All agents", go: { model.show(.agents) }) {
                VStack(spacing: 0) {
                    let shown = Array(agents.prefix(5))
                    ForEach(shown) { a in
                        HoverRow(selected: peeked?.key == a.proc.key, last: a.id == shown.last?.id, action: { model.inspect(a.proc.key) }) {
                            Image(nsImage: Icons.icon(a.proc, side: 20)).resizable().interpolation(.high).frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.project ?? a.tool).lineLimit(1)
                                Text(a.tool).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            StatusTag(a.working ? "Working" : "Idle", a.working ? .good : .neutral)
                        }
                        .help("\(a.tool) · \(Format.cpu(a.cpu)) · \(Format.memory(a.memory))")
                    }
                }
            }
        }
    }
}

/// Saved projects at a glance, to start or stop one without leaving Overview. Running first, then by name.
struct OverviewProjects: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject var live: Live
    var body: some View {
        let procs = live.snapshot?.procs ?? []
        let list = stacks.stacks.map { s in (s, s.parts.filter { if case .stopped = stacks.state($0, s.root, procs: procs) { false } else { true } }.count) }
            .sorted { ($0.1 > 0 ? 0 : 1, $0.0.name.lowercased()) < ($1.1 > 0 ? 0 : 1, $1.0.name.lowercased()) }
        if !list.isEmpty {
            let running = list.filter { $0.1 > 0 }.count
            SectionCard("Projects", detail: running > 0 ? "\(running) running" : "\(list.count)", link: "All projects", go: { model.show(.projects) }) {
                VStack(spacing: 0) {
                    let shown = Array(list.prefix(6))
                    ForEach(shown, id: \.0.root) { stack, up in row(stack, up, procs, last: stack.root == shown.last?.0.root && list.count <= 6) }
                    if list.count > 6 { ShowAllButton(count: list.count) { model.show(.projects) } }
                }
            }
        }
    }
    private func row(_ stack: Stack, _ up: Int, _ procs: [Proc], last: Bool) -> some View {
        let f = Frameworks.of(stack).first
        let crashed = stack.parts.contains { stacks.crashes[stack.root + "|" + $0.name] != nil }
        return HoverRow(last: last, action: { model.openProject(stack.root) }) {
            Group {
                if let logo = f?.logo.flatMap({ Icons.logoTile($0, side: 20) }) { Image(nsImage: logo).resizable().interpolation(.high) }
                else { Image(systemName: "folder").foregroundStyle(.secondary) }
            }.frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(stack.name).lineLimit(1)
                Text(f?.name ?? "\(stack.parts.count) \(stack.parts.count == 1 ? "part" : "parts")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if crashed { StatusTag("Crashed", .critical) }
            else if up > 0 { StatusTag(up < stack.parts.count ? "\(up)/\(stack.parts.count)" : "Running", .good) }
            if up > 0 {
                SquareIconButton("stop.fill", "Stop \(stack.name)", tone: .critical) { stacks.stop(stack, model: model) }
            } else {
                SquareIconButton("play.fill", "Start \(stack.name)") { stacks.start(stack, procs: procs) }
            }
        }
        .help(stack.root)
    }
}

/// The last few builds, installs and test runs, each against its usual time, so a slow one shows without opening History.
struct OverviewBuilds: View {
    let model: Model
    @State private var runs: [BuildRun] = []
    /// Why each slow run was slow, from History; read with the runs.
    @State private var reasons: [String: String] = [:]
    var body: some View {
        Group {
            if !recent.isEmpty {
                SectionCard("Recent builds and tests", detail: nil, link: "History", go: { model.show(.history) }) {
                    VStack(spacing: 0) {
                        ColumnHeader(columns: [ColumnSpec(title: "Command"), ColumnSpec(title: "When", width: 90, alignment: .trailing),
                                               ColumnSpec(title: "Took", width: 64, alignment: .trailing), ColumnSpec(title: "Usual", width: 64, alignment: .trailing)])
                        ForEach(recent) { r in row(r, last: r.id == recent.last?.id) }
                    }
                }
            } else { Color.clear.frame(height: 0) } // something on screen for .task to run
        }
        .task {
            guard let h = model.history else { return }
            while !Task.isCancelled {
                let all = await Task.detached { h.builds(since: Date().addingTimeInterval(-30 * 86400)) }.value
                runs = all
                let slow = recent.filter { r in usual(r).map { r.seconds >= 10 && r.seconds >= $0 * 1.5 } ?? false }
                reasons = await Task.detached {
                    Dictionary(slow.compactMap { r in
                        let b = h.busy(from: r.started, to: r.started.addingTimeInterval(r.seconds))
                        return SlowBuild.reason(r, system: b.system, others: b.others, runs: all).map { (r.id, $0) }
                    }, uniquingKeysWith: { a, _ in a })
                }.value
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
    private var recent: [BuildRun] { Array(runs.sorted { $0.started > $1.started }.prefix(5)) }
    /// The middle time of the same command's earlier runs; nil with fewer than two.
    private func usual(_ r: BuildRun) -> Double? {
        let before = runs.filter { $0.project == r.project && $0.command == r.command && $0.started < r.started }.map(\.seconds).sorted()
        return before.count >= 2 ? before[before.count / 2] : nil
    }
    private func row(_ r: BuildRun, last: Bool) -> some View {
        let u = usual(r)
        let slow = u.map { r.seconds >= 10 && r.seconds >= $0 * 1.5 } ?? false
        return HoverRow(last: last, action: { model.openProject(r.project) }) {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.command).lineLimit(1)
                Text(slow ? [ProjectName.short(r.project), reasons[r.id] ?? "slower than usual"].joined(separator: " · ") : ProjectName.short(r.project))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(r.started.formatted(.relative(presentation: .named))).font(.callout).foregroundStyle(.secondary).lineLimit(1).frame(width: 90, alignment: .trailing)
            Text(Self.span(r.seconds)).font(.callout.monospacedDigit()).foregroundStyle(slow ? Color(nsColor: Tone.warning.color) : .primary)
                .frame(width: 64, alignment: .trailing).help(slow ? reasons[r.id] ?? "Slower than usual, and nothing else was busy" : "")
            Text(u.map(Self.span) ?? "–").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
        }
        .help(r.project)
    }
    static func span(_ s: Double) -> String { s < 60 ? "\(Int(s.rounded()))s" : "\(Int(s) / 60)m \(Int(s) % 60)s" }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
