import Engine
import SwiftUI

/// What the Servers page lists from the snapshot: your servers, the databases and services they use, and every other
/// app with a listening port, grouped by app. Containers, Herd sites and the port registry are blocks of their own.
struct PortsPage {
    struct App: Identifiable { let proc: Proc, servers: [Server]; var id: ProcKey { proc.key } }
    var dev: [Server] = [], services: [Server] = [], apps: [App] = []
    var count: Int { dev.count + services.count + apps.reduce(0) { $0 + $1.servers.count } }

    /// Servers grouped by the process that listens, in port order.
    static func byProcess(_ list: [Server]) -> [[Server]] {
        var order: [ProcKey] = [], groups: [ProcKey: [Server]] = [:]
        for s in list { if groups[s.proc.key] == nil { order.append(s.proc.key) }; groups[s.proc.key, default: []].append(s) }
        return order.map { groups[$0]! }
    }

    static func build(_ procs: [Proc], query: String) -> PortsPage {
        let q = Query(query)
        let all = Server.all(procs).filter { $0.procs.contains(where: q.matches) }
        var page = PortsPage()
        // Docker's ports belong to the Containers list (when the Docker module is on), so they aren't shown twice.
        let containersListed = Module.docker.isOn
        for s in all where DevServer.matches(s.proc) {
            if DevServer.isContainerHost(s.proc) { if !containersListed { page.services.append(s) } }
            else if DevServer.isService(s.proc) { page.services.append(s) } else { page.dev.append(s) }
        }
        let rest = all.filter { !DevServer.matches($0.proc) }
        page.apps = Dictionary(grouping: rest, by: \.proc.key).values
            .map { App(proc: $0[0].proc, servers: $0.sorted { $0.port < $1.port }) }
            .sorted { ($0.servers.first?.port ?? 0) < ($1.servers.first?.port ?? 0) }
        return page
    }
}

/// Everything that serves something on this Mac, on one page: your servers, databases and services, containers,
/// Herd sites, the port registry and other apps' ports. Each thing appears once.
struct PortsScreen: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var live: Live
    @ObservedObject var docker: DockerStore
    @ObservedObject var domains: DomainStore
    @ObservedObject var events: EventStore
    @AppStorage("serversTab") private var tab = "List"
    var body: some View {
        let d = store.digest, page = PortsPage.build(live.snapshot?.procs ?? [], query: model.query)
        // The figures choose what is shown, so they count everything and stay put whatever is chosen.
        let whole = model.query.isEmpty ? page : PortsPage.build(live.snapshot?.procs ?? [], query: "")
        let hasContainers = Module.docker.isOn && docker.available != nil
        if whole.count == 0 && !hasContainers && model.registry == nil {
            Empty(title: "Nothing is listening", icon: "network", text: "Ports appear here as soon as a process starts listening.")
        } else {
            Screen {
                summary(whole, d)
                if page.count == 0, !model.query.isEmpty {
                    Empty(title: "No matches", icon: "network", text: "No port matches this search. Try port:3000 or project:name.") {
                        Button("Show All") { model.query = "" }.secondaryAction()
                    }.frame(height: 200).card()
                }
                // The view switch under the figures, on the left, as on Domains.
                // The map needs an app to draw; without one the list shows, and there is nothing to switch to.
                let mappable = !FlowMap.apps(d).isEmpty
                if mappable {
                    ScreenBar {
                        Group { Segments(["List", "Map"], selection: $tab, width: 82) { $0 } }
                            .help("List: every port open on this Mac, by who owns it. Map: which address reaches which app, and the data each one uses.")
                    } trailing: { EmptyView() }
                }
                if tab == "Map" && mappable {
                    FlowMap(model: model, digest: d, domains: domains, traffic: model.traffic, full: true)
                } else {
                AttentionList(model: model, store: store, kinds: Self.portKinds, hideWhenEmpty: true)
                PublicLinks(model: model, tunnels: d.tunnels, servers: page.dev, shares: model.shares, live: live)
                if !page.dev.isEmpty {
                    ServerTable(model: model, servers: page.dev, tunnels: d.tunnels, docker: docker, domains: domains, title: "Your servers", limit: .max, showLink: false)
                }
                Later {
                // Databases and other background services have their own page (Services); here only their ports, once.
                if !page.services.isEmpty {
                    SectionCard("Databases and services", detail: "\(PortsPage.byProcess(page.services).count)", link: Section.databases.shown ? "Services" : nil, go: { model.show(.databases) }) {
                        FlowLayout(spacing: 8) {
                            // One chip per process, with all its ports (MySQL's :3306 and :33060 are one server).
                            ForEach(PortsPage.byProcess(page.services), id: \.first!.proc.key) { group in
                                let s = group[0]
                                Button { model.show(.databases) } label: {
                                    HStack(spacing: 6) {
                                        Image(nsImage: Icons.icon(s.proc)).frame(width: 18, height: 18)
                                        Text(Frameworks.of(s.proc)?.name ?? s.proc.label).lineLimit(1)
                                        Text(group.map { ":\($0.port)" }.joined(separator: " ")).font(.system(.callout, design: .monospaced)).foregroundStyle(Color(nsColor: Tone.info.color))
                                        if group.contains(where: \.exposed) { Image(systemName: "wifi").foregroundStyle(Color(nsColor: Tone.warning.color)).help("Reachable on your network") }
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                }.buttonStyle(.plain).help("\(s.stats) · open Services")
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
                    }
                }
                if Module.docker.isOn { ContainersBlock(model: model, store: docker, domains: domains) }
                if Module.herd.isOn { SitesBlock(model: model) }
                if let r = model.registry { RegistryBlock(model: model, registry: r, live: live, checks: model.checks) }
                if !page.apps.isEmpty {
                    SectionCard("Other apps", detail: "\(page.apps.count)") {
                        VStack(spacing: 0) {
                            ForEach(page.apps) { a in
                                AppPortsRow(app: a, model: model).padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding - 4)
                                if a.id != page.apps.last?.id { RowDivider() }
                            }
                        }
                    }
                }
                }
                }
            }
        }
    }
    /// Port problems only; usage problems (CPU, memory) belong to Overview and Projects.
    static let portKinds: Set<Insight.Kind> = [.conflict, .exposed, .unregistered, .wrongPort, .tunnel, .duplicate]

    private func cards(_ list: [Server], _ d: Digest) -> some View {
        FillGrid(count: list.count, minimum: 280, maximum: 520) {
            ForEach(list) { s in
                ServerCard(server: s, model: model, container: docker.container(s), tunnel: d.tunnels.first { $0.port == s.port }, domains: domains.on(s.port)).equatable()
            }
        }
    }

    /// The page at a glance, like Overview's figures.
    private func summary(_ page: PortsPage, _ d: Digest) -> some View {
        let all = page.dev + page.services + page.apps.flatMap(\.servers)
        let open = all.filter(\.exposed).count
        let problems = d.insights.filter { Self.portKinds.contains($0.kind) && $0.kind != .exposed && $0.kind != .tunnel }.count
        let named = Set(all.flatMap { domains.on($0.port).map(\.name) }).count
        return FigureStrip {
            SummaryFigure(icon: "server.rack", title: "Your servers", value: "\(page.dev.count)", "\(max(0, d.servers.count - page.dev.count)) services and containers", Theme.disk).filters("is:server", model: model, what: "your servers")
            SummaryFigure(icon: "network", title: "Listening", value: "\(all.count)", named > 0 ? "ports · \(named) with a domain" : "ports", Theme.network).filters("", model: model, what: "ports")
            ReachableFigure(model: model, shares: model.shares, tunnels: d.tunnels, open: open)
            SummaryFigure(icon: "exclamationmark.triangle", title: "Problems", value: "\(problems)", problems == 0 ? "no conflicts" : "conflicts or wrong ports", problems > 0 ? Tone.critical.color : Tone.good.color)
        }
    }
}

/// One app and every port it listens on, in a line.
struct AppPortsRow: View {
    let app: PortsPage.App, model: Model
    /// What it is, without repeating its name: its project, "macOS" for system services, else "App".
    private var kind: String {
        let p = app.proc
        if let project = p.project { return "In \(project)" }
        if p.path.hasPrefix("/System/") || p.path.hasPrefix("/usr/") || p.path.hasPrefix("/Library/Apple/") { return "macOS" }
        return p.path.contains(".app/") ? "App" : "Command-line tool"
    }
    var body: some View {
        let p = app.proc, network = app.servers.contains(where: \.exposed)
        HStack(spacing: 12) {
            Image(nsImage: Icons.icon(p, framework: false)).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.label).fontWeight(.medium).lineLimit(1)
                Text(kind).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 200, alignment: .leading)
            Text(app.servers.map { ":\($0.port)" }.joined(separator: " ")).font(.system(.callout, design: .monospaced))
                .foregroundStyle(Color(nsColor: Tone.info.color)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            Group {
                if network { Label("Network", systemImage: "wifi").foregroundStyle(Color(nsColor: Tone.warning.color)) }
                else { Text("This Mac").foregroundStyle(.secondary) }
            }.font(.caption).frame(width: 84, alignment: .leading)
            Text("up \(Format.uptime(p.key))").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 74, alignment: .trailing)
            Text("PID \(String(p.pid))").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 74, alignment: .trailing)
            IconButton("info.circle", "Show details of \(p.label)") { model.inspect(p.key) }
        }
        .padding(.vertical, 8).contentShape(Rectangle()).onTapGesture { model.inspect(p.key) }
        .help(p.command.isEmpty ? p.path : p.command)
    }
}


// MARK: Containers

/// Docker containers as one compact list: running first, grouped by compose project, each with its ports, usage and
/// controls. Their ports are listed here only, not again as server cards.
struct ContainersBlock: View {
    let model: Model
    @ObservedObject var store: DockerStore
    @ObservedObject var domains: DomainStore
    /// On a project's page: only the containers compose started from its folder, and nothing while Docker is off.
    var only: String? = nil
    @State private var logs: Container?
    /// Containers compose started from inside a project's folder.
    static func of(_ root: String, _ all: [Container]) -> [Container] {
        all.filter { c in c.folder.map { $0 == root || $0.hasPrefix(root + "/") } ?? false }
    }
    var body: some View {
        let q = only == nil ? model.query.lowercased() : ""
        let list = ordered((only.map { Self.of($0, store.containers) } ?? store.containers).filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.image.lowercased().contains(q) || ($0.compose ?? "").lowercased().contains(q) || $0.ports.contains { String($0) == q || "port:\($0)" == q } })
        Group {
            if store.available == false, only == nil {
                SectionCard("Containers") {
                    HStack {
                        InfoRow(tone: .neutral, symbol: "shippingbox", title: "Docker isn't running")
                        ForEach(Integrations.others.filter { ["Docker", "OrbStack"].contains($0.name) }) { a in Button("Open \(a.name)") { Integrations.launch(a) }.secondaryAction() }
                    }.padding(Metrics.cardPadding)
                }
            } else if !list.isEmpty {
                SectionCard("Containers", detail: "\(list.count)") {
                    VStack(spacing: 0) {
                        if let e = store.error { Notice(symbol: "exclamationmark.triangle", tone: .critical, title: "Docker reported a problem", text: e).padding(Metrics.cardPadding) }
                        ForEach(list) { c in
                            ContainerRow(container: c, busy: store.busy.contains(c.id), model: model, domains: c.ports.flatMap { domains.on($0) }) { logs = c }
                                .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding - 4)
                            if c.id != list.last?.id { RowDivider() }
                        }
                    }
                }
            }
        }
        .sheet(item: $logs) { LogSheet(container: $0, store: store) }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in if n.object as? String == "dockerLogs" { logs = store.containers.first } else if n.object as? String == "close" { logs = nil } }
    }
    /// Running first, then by compose project (standalone last), then name, so a project's containers sit together.
    private func ordered(_ l: [Container]) -> [Container] {
        l.sorted { a, b in
            if a.running != b.running { return a.running }
            let pa = a.compose ?? "~", pb = b.compose ?? "~"
            return pa != pb ? pa < pb : a.name < b.name
        }
    }
}

struct ContainerRow: View {
    let container: Container, busy: Bool, model: Model
    var domains: [LocalDomain] = []
    private var names: [String] { Array(Array(Set(domains.map(\.name))).sorted().prefix(3)) }
    @Environment(\.windowSize) private var windowSize
    let showLogs: () -> Void
    var body: some View {
        let c = container
        HStack(spacing: 12) {
            Dot(tone: c.running ? .good : .neutral)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name).fontWeight(.medium).lineLimit(1)
                Text([c.compose, c.image].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.frame(minWidth: 140, idealWidth: 260, maxWidth: 260, alignment: .leading).layoutPriority(1)
            HStack(spacing: 6) {
                ForEach(c.ports, id: \.self) { p in Link(destination: URL(string: "http://localhost:\(p)")!) { Text(verbatim: ":\(p)").font(.system(.callout, design: .monospaced)) } }
                // Local names that reach it (from Caddy or Traefik labels, the hosts file…).
                ForEach(names, id: \.self) { n in DomainLink(name: n, domains: domains) }
            }.lineLimit(1).fixedSize() // never squeezed into a column of single characters
            Spacer(minLength: 8)
            if windowSize.width == 0 || windowSize.width >= 1100 {
                Text(c.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 140, alignment: .leading)
            }
            Text(c.running ? "\(Format.cpu(c.cpu)) · \(Format.memory(c.memory))" : "").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
            HStack(spacing: 10) {
                if busy { Spinner() }
                else {
                    if let f = c.folder { IconButton("chevron.left.forwardslash.chevron.right", "Open compose folder") { Integrations.open(f, in: Integrations.editor) } }
                    IconButton("text.alignleft", "Logs") { showLogs() }
                    if c.running {
                        IconButton("arrow.clockwise", "Restart") { model.confirm(.restart, c) }
                        IconButton("stop.circle", "Stop") { model.confirm(.stop, c) }
                    } else { IconButton("play.circle", "Start") { model.docker.perform(.start, c) } }
                }
            }.frame(width: 110, alignment: .trailing)
        }
        .padding(.vertical, 8)
    }
}

// MARK: Herd sites

/// Laravel Herd's sites as a compact list, shown only when there are some.
struct SitesBlock: View {
    let model: Model
    @State private var sites: [HerdSite] = []
    @State private var php: String?
    var body: some View {
        let q = model.query.lowercased(), list = sites.filter { q.isEmpty || $0.name.contains(q) || $0.path.lowercased().contains(q) }
        Group {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.inner) {
                    HStack {
                        Heading(title: "Herd sites", count: list.count)
                        Spacer()
                        Button("Herd Logs") { model.showLogs("Herd", extra: Herd.logs) }.secondaryAction()
                        if let h = Integrations.others.first(where: { $0.name == "Herd" }) { Button("Open Herd") { Integrations.launch(h) }.secondaryAction() }
                    }.smallControls()
                    VStack(spacing: 0) {
                        ForEach(list) { s in
                            row(s)
                            if s.id != list.last?.id { Divider() }
                        }
                    }.card()
                }
            }
        }
        .task {
            if Demo.on { sites = Demo.sites; php = "8.4"; return }
            let r = await Task.detached { (Herd.sites(), Herd.defaultPHP()) }.value; sites = r.0; php = r.1
        }
    }
    private func row(_ s: HerdSite) -> some View {
        HStack(spacing: 12) {
            Image(systemName: s.secure ? "lock.fill" : "lock.open").foregroundStyle(s.secure ? Color(nsColor: Tone.good.color) : .secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(s.name).\(s.tld)").fontWeight(.medium).lineLimit(1)
                Text((s.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text("PHP \(s.php ?? php ?? "default") · \(s.linked ? "linked" : "parked")").font(.caption).foregroundStyle(.secondary)
            FolderButtons(folder: s.path)
            IconButton("text.alignleft", "Logs") { model.showLogs("\(s.name).\(s.tld)", root: s.path, extra: Herd.logs) }
            if !s.secure { IconButton("lock", "Copy \"herd secure \(s.name)\"") { Format.copy("herd secure \(s.name)") } }
            if let u = s.url { IconButton("safari", "Open \(s.name).\(s.tld)") { NSWorkspace.shared.open(u) } }
        }
        .padding(.vertical, 8)
    }
}

// MARK: Port registry

/// The port list (Devtop's own, or your PORTS.md), checked against what is running. By default only what needs attention (a registered port that is
/// stopped, or taken by the wrong process), since running servers already have their cards above; "Show all" gives
/// the whole board. Then the next free ports and anything in the file that doesn't match.
struct RegistryBlock: View {
    let model: Model, registry: PortRegistry
    @ObservedObject var live: Live
    @ObservedObject var checks: CheckStore
    @AppStorage("registryShowAll") private var showAll = false
    var body: some View {
        let procs = live.snapshot?.procs ?? []
        let byPort = Dictionary(procs.flatMap { p in Set(p.listeners.map(\.port)).map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
        let q = model.query.lowercased()
        let entries = registry.all.filter { q.isEmpty || "\($0.port) \($0.owner) \($0.service) \($0.group)".lowercased().contains(q) }
        let up = entries.filter { byPort[$0.port] != nil }.count
        let wrong = entries.filter { e in byPort[e.port].map { !Self.mine(e, $0) } ?? false }
        let shown = showAll ? entries : wrong
        let groups = Dictionary(grouping: shown, by: \.group).sorted { ($0.value.first?.index ?? 0) < ($1.value.first?.index ?? 0) }
        let fine = wrong.isEmpty && issues.isEmpty
        VStack(alignment: .leading, spacing: Metrics.inner) {
            HStack {
                Heading(title: "Port registry", count: entries.count)
                Text("\(up) in use · \(Demo.on ? "~/dev/PORTS.md" : model.registryFromStacks ? "kept by Devtop" : (Model.registryPath as NSString).abbreviatingWithTildeInPath)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Show all registered ports", isOn: $showAll).toggleStyle(.switch)
                if !Demo.on {
                    if model.registryFromStacks { Button("Reserve a Port…") { adding = true }.secondaryAction().help("Keep a port for a database, a container or anything else Devtop doesn't start") }
                    else { Button("Keep in Devtop…") { taking = true }.secondaryAction().help("Bring the file's ports into Devtop, so there is one list to keep") }
                }
                Button("Check Running") { checks.run(entries.filter { byPort[$0.port] != nil && !DevServer.isService(byPort[$0.port]!) }.map { "port:\($0.port)" }) }
                    .secondaryAction().help("Sends one request to each running server and shows how it answered")
            }.smallControls()
            // One card: how the registry stands, the next free ports to use, and anything in the file that doesn't match.
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    InfoRow(tone: fine ? .good : .warning, symbol: fine ? "checkmark.circle" : "exclamationmark.triangle",
                            title: fine ? "The registry matches what is running" : "\(wrong.count + issues.count) \(wrong.count + issues.count == 1 ? "thing doesn't" : "things don't") match the registry")
                    Spacer()
                    nextFree(procs)
                }
                ForEach(issues) { i in
                    Notice(symbol: i.kind == .unregistered ? "tag" : i.kind == .shared ? "square.on.square" : "folder.badge.questionmark",
                           tone: i.kind == .shared ? .warning : .neutral, title: i.title, text: i.text) {
                        if let row = i.row {
                            if model.registryFromStacks, !Demo.on {
                                let who = procs.first { $0.listeners.contains { $0.port == i.port } }
                                Button("Reserve…") { suggested = ReservedPort(port: i.port, owner: who?.project ?? who?.label ?? "", projects: who?.project.map { [$0] } ?? [], note: who?.label ?? "") }
                            } else { Button("Copy Row") { Format.copy(row) }.help(row) }
                        }
                    }
                }
            }.card()
            if !groups.isEmpty {
                CardGrid(count: groups.count, minimum: 440) {
                    ForEach(groups, id: \.key) { g in
                        VStack(alignment: .leading, spacing: Metrics.inner) {
                            let running = g.value.filter { byPort[$0.port] != nil }
                            CardHeader(title: g.key.isEmpty ? "Ports" : g.key) { StatusTag("\(running.count) of \(g.value.count) running", running.isEmpty ? .neutral : .good) }
                            ForEach(g.value, id: \.index) { e in row(e, byPort[e.port]) }
                        }.card(fill: true)
                    }
                }
            }
        }
        .sheet(isPresented: $adding) { ReservedPortSheet(entry: nil, model: model) }
        .onAppear { if let s = UserDefaults.standard.string(forKey: "demoPorts") { if s == "take" { taking = true } else { adding = true } } }
        .sheet(item: $suggested) { ReservedPortSheet(entry: nil, start: $0, model: model) }
        .sheet(isPresented: $taking) { TakeOverPortsSheet(path: Model.registryPath, model: model) }
        .sheet(item: $editing) { ReservedPortSheet(entry: $0, model: model) }
        .task(id: procs.count) { let r = registry, p = procs; issues = await Task.detached { RegistryCheck.run(r, procs: p) }.value.filter { !Demo.on || $0.kind != .missingProject } /* demo folders don't exist */ }
    }
    @State private var issues: [RegistryIssue] = []
    @State private var adding = false
    @State private var taking = false
    @State private var suggested: ReservedPort?
    @State private var editing: ReservedPort?
    /// The file's own "Next free" line wins; otherwise the lowest unused port in each range. Click one to copy it.
    private func nextFree(_ procs: [Proc]) -> some View {
        let next: [(String, UInt16)] = registry.declaredNext.isEmpty ? registry.ranges.compactMap { r in registry.nextFree(r).map { (r.short, $0) } } : registry.declaredNext.map { ($0.label, $0.port) }
        return HStack(spacing: 6) {
            Text("Next free").font(.caption).foregroundStyle(.secondary).fixedSize()
            ForEach(next, id: \.1) { label, n in
                let taken = registry.entries[n] != nil || procs.contains { $0.listeners.contains { $0.port == n } }
                Button { Format.copy(String(n)) } label: { Chip("", "\(String(n)) \(label)", taken ? .critical : .info).fixedSize() }
                    .buttonStyle(.plain).help(taken ? "\(n) is already in use; update the file's Next free line" : "Copy \(n)")
            }
        }
    }
    static func mine(_ e: PortRegistry.Entry, _ p: Proc) -> Bool {
        e.projects.isEmpty || p.projectRoot == nil || e.projects.contains { n in (p.projectRoot ?? "").lowercased().split(separator: "/").contains(Substring(n.lowercased())) }
    }
    @ViewBuilder private func row(_ e: PortRegistry.Entry, _ p: Proc?) -> some View {
        let mine = p.map { Self.mine(e, $0) } ?? false
        HStack(spacing: 8) {
            Dot(tone: p == nil ? .neutral : mine ? .good : .critical)
            Text(verbatim: ":\(e.port)").monospacedDigit().frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.projects.isEmpty ? e.service : "\(e.owner) · \(e.service)").lineLimit(1)
                if let p { Text(mine ? "\(p.label) · PID \(p.pid) · up \(Format.uptime(p.key))" : "Taken by \(p.label)\(p.project.map { " in \($0)" } ?? "")").font(.caption).foregroundStyle(mine ? .secondary : Color(nsColor: Tone.critical.color)).lineLimit(1) }
                else { Text("Not running").font(.caption).foregroundStyle(.tertiary) }
            }
            Spacer()
            if registry.locked.contains(e.port) { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).help("Locked: never moved") }
            if let r = checks.last["port:\(e.port)"] { Text(r).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            if let p {
                IconButton(checks.isWatched(e.port) ? "waveform.path.ecg.rectangle.fill" : "waveform.path.ecg.rectangle",
                           checks.isWatched(e.port) ? "Stop timing responses" : "Time a response every 30 seconds (see History)", tint: checks.isWatched(e.port) ? Theme.network : nil) { checks.toggle(e.port) }
                IconButton("info.circle", "Show details") { model.inspect(p.key) }
            }
            if model.registryFromStacks, let r = model.portBook.reserved.first(where: { $0.port == e.port }) {
                IconButton("pencil", "Change or release this port") { editing = r }
            }
        }.font(.callout)
    }
}

/// A local name, opening its address when it has one.
private struct DomainLink: View {
    let name: String, domains: [LocalDomain]
    var body: some View {
        let url: URL? = domains.first { $0.name == name }.flatMap { URL(string: $0.url) }
        if let url { Link(name, destination: url).font(.callout) } else { Text(name).font(.callout).foregroundStyle(.secondary) }
    }
}

/// What others can reach: every link in Public links that is on, and servers open to this network.
private struct ReachableFigure: View {
    let model: Model
    @ObservedObject var shares: ShareStore
    let tunnels: [Tunnel], open: Int
    var body: some View {
        let links = PublicLinks.links(tunnels, shares).filter { !$0.off && ($0.url != nil || !$0.ours) }.count, all = links + open
        SummaryFigure(icon: "wifi", title: "Reachable", value: "\(all)", all == 0 ? "only from this Mac" : links > 0 ? "\(links) public, \(open) on your network" : "on your network",
                      all > 0 ? Tone.warning.color : Theme.cpu).filters("is:exposed", model: model, what: "ports others can reach")
    }
}
