import Engine
import SwiftUI

// MARK: Databases

/// Every background service a developer relies on, however it was set up: database servers (DBngin, Homebrew or
/// started by hand) as cards, and Homebrew's other services (nginx, dnsmasq, php…) as a list.
struct DatabasesScreen: View {
    let model: Model
    @ObservedObject var live: Live
    @State private var servers: [DBServer] = []
    @State private var other: [BrewService] = []
    @State private var brew: [String: BrewService] = [:] // every brew service by formula, for logs and state
    @State private var info: [String: DBInfo] = [:]
    @State private var usage: [ProjectDB] = []
    @State private var loaded = false
    @State private var busy: Set<String> = []
    @State private var problem: String?
    var body: some View {
        Group {
            if !loaded { Loading(text: "Looking for services…") }
            else if servers.isEmpty && other.isEmpty {
                Empty(title: "No services yet", icon: "gearshape.2", text: "Database servers (from DBngin, Homebrew or started by hand) and Homebrew services such as nginx or dnsmasq appear here, with start, stop and their logs.")
            } else {
                let q = model.query.lowercased()
                let shown = servers.filter { s in q.isEmpty || "\(s.type) \(s.name) \(s.port) \(s.source.rawValue)".lowercased().contains(q) || (info[s.id]?.databases.contains { $0.name.lowercased().contains(q) } ?? false) }
                let others = other.filter { q.isEmpty || $0.name.lowercased().contains(q) }
                Screen {
                    if let problem { Notice(symbol: "exclamationmark.triangle", tone: .critical, title: "Something went wrong", text: problem).card(Theme.critical) }
                    summary
                    Block(title: "Worth knowing") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(DatabaseAnalysis.notes(servers: servers, info: info, usage: usage, services: other)) { n in
                                Label { Text(n.text) } icon: { Image(systemName: n.icon).foregroundStyle(Color(nsColor: n.tone.color)) }
                            }
                            Text("Project links come from the DB_* and DATABASE_URL settings in each project's .env.").font(.caption).foregroundStyle(.tertiary)
                        }.card()
                    }
                    if !shown.isEmpty {
                        Block(title: "Databases", count: shown.count) {
                            CardGrid(count: shown.count, minimum: 420, maximum: 760) {
                                ForEach(shown) { s in
                                    DatabaseCard(server: s, info: info[s.id], usage: usage.filter { DatabaseAnalysis.uses($0, s) }, busy: busy.contains(s.id),
                                                 proc: live.snapshot?.procs.first { p in p.listeners.contains { $0.port == s.port } }, tablePlus: tablePlus(s), model: model,
                                                 logs: { model.showLogs(s.name, extra: logs(s)) }, start: { perform(s, start: true) }, stop: { stop(s, usage.filter { DatabaseAnalysis.uses($0, s) }) })
                                }
                            }
                        }
                    }
                    if !others.isEmpty {
                        Block(title: "Other services", count: others.count) {
                            VStack(spacing: 0) {
                                ForEach(others) { b in
                                    ServiceRow(service: b, procs: live.snapshot?.procs ?? [], busy: busy.contains(b.id), model: model,
                                               act: { act(b, $0) })
                                    if b.id != others.last?.id { Divider() }
                                }
                            }.card()
                        }
                    }
                }
            }
        }
        .fadesBetweenStates(loaded)
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(15)) } }
    }

    /// The services at a glance, like Overview's figures.
    private var summary: some View {
        let running = servers.filter(\.running)
        let dbs = running.flatMap { s in (info[s.id]?.databases ?? []).filter { !DatabaseAnalysis.system.contains($0.name) && s.engine != "redis" } }
        let size = dbs.compactMap(\.bytes).reduce(0, +)
        let connections = running.compactMap { info[$0.id]?.connections }.reduce(0, +)
        let projects = Set(usage.filter { u in servers.contains { DatabaseAnalysis.uses(u, $0) } }.map(\.project))
        let unused = running.reduce(0) { $0 + DatabaseAnalysis.unused($1, info[$1.id], usage).count }
        let all = servers.count + other.count, up = running.count + other.filter(\.running).count
        return HStack(spacing: 0) {
            SummaryFigure(icon: "gearshape.2", title: "Running", value: "\(up) of \(all)", "services", Theme.disk)
            SummaryFigure(icon: "tablecells", title: "Databases", value: "\(dbs.count)", "on running servers", Theme.cpu)
            SummaryFigure(icon: "internaldrive", title: "Size", value: size > 0 ? Format.memory(size) : "–", "in total", Theme.memory)
            SummaryFigure(icon: "link", title: "Connections", value: "\(connections)", "open now", Theme.network)
            SummaryFigure(icon: "folder", title: "Projects", value: "\(projects.count)", "use these servers", Theme.cpu2)
            SummaryFigure(icon: "tray.full", title: "Not in any .env", value: "\(unused)", unused == 1 ? "database" : "databases", Tone.neutral.color)
        }.card()
    }

    private func load() async {
        if Demo.on {
            if !loaded { servers = Demo.databases.map(\.0); info = Dictionary(uniqueKeysWithValues: Demo.databases.map { ($0.0.id, $0.1) }); usage = Demo.projectDBs; other = Demo.brew.filter { !$0.name.hasPrefix("postgres") && !$0.name.hasPrefix("redis") && !$0.name.hasPrefix("mysql") }; loaded = true }
            return
        }
        let procs = model.live.snapshot?.procs ?? [], scope = model.registry?.scope ?? NSHomeDirectory() + "/dev"
        let dbOn = Module.databases.isOn, brewOn = Module.brew.isOn
        let r = await Task.detached { () -> ([DBServer], [BrewService], [BrewService], [String: DBInfo], [ProjectDB]) in
            let brew = brewOn && Brew.installed ? Brew.services() ?? [] : []
            // With the Databases module off, Homebrew's database formulas are listed as plain services.
            guard dbOn else { return ([], brew, brew, [:], []) }
            let merged = ServiceCatalog.merge(dbngin: DBngin.servers() ?? [], brew: brew, procs: procs)
            var info: [String: DBInfo] = [:]
            for s in merged.databases where s.running { info[s.id] = DBProbe.info(s) }
            return (merged.databases, merged.other, brew, info, ProjectDB.scan(scope))
        }.value
        servers = r.0; other = r.1; brew = Dictionary(r.2.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }); info = r.3; usage = r.4; loaded = true
    }

    private func tablePlus(_ s: DBServer) -> URL? {
        guard Integrations.database.contains(where: { $0.name == "TablePlus" }) else { return nil }
        switch s.engine {
        case "postgresql": return URL(string: "postgresql://postgres@127.0.0.1:\(s.port)")
        case "mysql", "mariadb": return URL(string: "mysql://root@127.0.0.1:\(s.port)")
        case "redis": return URL(string: "redis://127.0.0.1:\(s.port)")
        default: return nil
        }
    }
    private func logs(_ s: DBServer) -> [LogSource] {
        if s.source == .homebrew, let b = s.formula.flatMap({ brew[$0] }) { return ServiceRow.logSources(b) }
        let folder = s.engine == "postgresql" ? "postgresql" : s.engine
        let d = NSHomeDirectory() + "/Library/Application Support/com.tinyapp.DBngin/Engines/\(folder)/\(s.id)"
        return ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".log") || $0.hasSuffix(".err") }
            .sorted { LogFinderDates.modified(d + "/" + $0) > LogFinderDates.modified(d + "/" + $1) }.map { LogSource(name: $0, path: d + "/" + $0) }
    }
    /// Start, stop or restart a Homebrew service that isn't a database.
    private func act(_ b: BrewService, _ action: Brew.Action) {
        if Demo.on { problem = "Demo mode: services can't be changed."; return }
        if action == .stop {
            let a = NSAlert(); a.messageText = "Stop \(b.name)?"
            a.informativeText = "brew services stop also keeps it from starting at login."
            a.addButton(withTitle: "Stop"); a.addButton(withTitle: "Cancel")
            guard model.ask(a) else { return }
        }
        busy.insert(b.id); problem = nil
        Task {
            let err = await Task.detached { Brew.perform(action, b.name) }.value
            busy.remove(b.id)
            if let err { problem = "\(b.name): \(err)" }
            await load(); model.tick(full: true)
        }
    }
    private func stop(_ s: DBServer, _ users: [ProjectDB]) {
        let a = NSAlert(); a.messageText = "Stop \(s.type) on port \(s.port)?"
        a.informativeText = users.isEmpty ? "Apps connected to it will lose their connection." : "Used by \(Set(users.map(\.project)).sorted().joined(separator: ", ")). They will lose their connection."
        a.addButton(withTitle: "Stop"); a.addButton(withTitle: "Cancel")
        if model.ask(a) { perform(s, start: false) }
    }
    private func perform(_ s: DBServer, start: Bool) {
        if Demo.on { problem = "Demo mode: database servers can't be changed."; return }
        busy.insert(s.id); problem = nil
        Task {
            let err = await Task.detached { () -> String? in
                if s.source == .homebrew, let f = s.formula { return Brew.perform(start ? .start : .stop, f) }
                return start ? DBngin.start(s.id) : DBngin.stop(s.id)
            }.value
            busy.remove(s.id)
            if let err { problem = "\(s.type): \(err)" }
            await load(); model.tick(full: true)
        }
    }
}

/// One database server: what it is, how busy it is, its biggest databases and who uses them, and what you can do.
struct DatabaseCard: View {
    let server: DBServer
    let info: DBInfo?
    let usage: [ProjectDB] // the projects whose .env points at this server
    let busy: Bool
    let proc: Proc?        // the running server process, for CPU and memory
    let tablePlus: URL?
    let model: Model
    let logs: () -> Void, start: () -> Void, stop: () -> Void
    @State private var all = false
    var body: some View {
        let s = server
        let dbs = (info?.databases ?? []).filter { !DatabaseAnalysis.system.contains($0.name) }.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        let unused = Set(DatabaseAnalysis.unused(s, info, usage).map(\.name))
        let largest = Double(max(1, dbs.first?.bytes ?? 1))
        let projects = Set(usage.map(\.project)).sorted()
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                logo.frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.type).fontWeight(.semibold)
                    Text(([s.version] + [source]).filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    Pill(busy ? "Working…" : s.running ? "Running" : "Stopped", busy ? .info : s.running ? .good : .neutral)
                    Text(verbatim: ":\(s.port)").font(.system(size: 20, weight: .semibold, design: .monospaced))
                }
            }
            if s.running {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow {
                        Stat(name: "CPU", value: Format.cpu(proc?.cpu)); Stat(name: "Memory", value: Format.memory(info?.memory ?? proc?.memory))
                    }
                    GridRow {
                        Stat(name: "Connections", value: info?.connections.map(String.init) ?? "–"); Stat(name: "Databases", value: "\(dbs.count)")
                    }
                    GridRow {
                        Stat(name: "Size", value: dbs.compactMap(\.bytes).reduce(0, +) > 0 ? Format.memory(dbs.compactMap(\.bytes).reduce(0, +)) : "–")
                        Stat(name: "Up", value: proc.map { Format.uptime($0.key) } ?? "–")
                    }
                }
                if let p = info?.problem { Text(p).font(.caption).foregroundStyle(.secondary) }
                if !dbs.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(s.engine == "redis" ? "Databases" : "Largest databases").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(Array(dbs.prefix(all ? dbs.count : 5))) { d in
                            let who = usage.filter { $0.database == d.name }.map(\.project)
                            HStack(spacing: 8) {
                                Text(d.name).font(.callout).lineLimit(1).truncationMode(.middle)
                                if !who.isEmpty { Text(who.joined(separator: ", ")).font(.caption).foregroundStyle(Color(nsColor: Theme.cpu)).lineLimit(1) }
                                else if unused.contains(d.name) { Text("not in any .env").font(.caption).foregroundStyle(.tertiary) }
                                Spacer(minLength: 8)
                                if let b = d.bytes {
                                    Capsule().fill(Color(nsColor: Theme.memory)).frame(width: 60 * Double(b) / largest, height: 4)
                                        .frame(width: 60, alignment: .leading).background(Capsule().fill(Color.primary.opacity(0.06)).frame(height: 4))
                                    Text(Format.memory(b)).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                                }
                            }
                        }
                        if dbs.count > 5 {
                            Button(all ? "Show Fewer" : "Show All \(dbs.count)") { withAnimation(Motion.content) { all.toggle() } }.buttonStyle(.link).font(.caption)
                        }
                    }
                }
            }
            if !projects.isEmpty {
                Label { Text("Used by " + DatabaseAnalysis.list(projects)).lineLimit(2) } icon: { Image(systemName: "folder") }
                    .font(.caption).foregroundStyle(s.running ? .secondary : Color(nsColor: Tone.warning.color))
            }
            Spacer(minLength: 0)
            CardActions {
                if let u = tablePlus, s.running { IconButton("tablecells", "Open in TablePlus") { NSWorkspace.shared.open(u) } }
                if s.managed { IconButton("text.alignleft", "Logs") { logs() } }
                Menu {
                    Button("Copy Connection URL") { Format.copy(connectionURL) }
                    Button("Copy Command-Line Client Command") { Format.copy(clientCommand) }
                    Divider()
                    Button("Show on Servers") { model.show(.ports, query: "port:\(s.port)") }
                } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More actions").accessibilityLabel("More actions")
            } trailing: {
                if s.managed {
                    if s.running { Button("Stop…") { stop() }.destructiveAction() }
                    else if !projects.isEmpty { Button("Start") { start() }.primaryAction() } // someone needs it
                    else { Button("Start") { start() }.startAction() }
                }
            }.disabled(busy)
        }
        .card(fill: true)
    }
    /// How it runs, so it is clear how it starts and stops.
    private var source: String {
        switch server.source {
        case .dbngin: "via DBngin · \(server.name)"
        case .homebrew: server.managed ? "via Homebrew · \(server.formula ?? server.name)" : "via Homebrew (started with sudo)"
        case .manual: "started by hand"
        }
    }
    @ViewBuilder private var logo: some View {
        let slug = ["postgresql": "postgresql", "mariadb": "mariadb", "redis": "redis", "mongodb": "mongodb"][server.engine]
        if let slug, let tile = Icons.logoTile(slug, side: 32) { Image(nsImage: tile).resizable().interpolation(.high) }
        else { Image(systemName: "cylinder.split.1x2").font(.system(size: 18)).foregroundStyle(Color(nsColor: NSColor(srgbRed: 0x44 / 255, green: 0x79 / 255, blue: 0xA1 / 255, alpha: 1))) }
    }
    /// What an app's .env or a database tool takes.
    private var connectionURL: String {
        switch server.engine {
        case "postgresql": "postgresql://postgres@127.0.0.1:\(server.port)"
        case "redis": "redis://127.0.0.1:\(server.port)"
        case "mongodb": "mongodb://127.0.0.1:\(server.port)"
        default: "mysql://root@127.0.0.1:\(server.port)"
        }
    }
    /// The server's own client, by its full path when it isn't on the PATH.
    private var clientCommand: String {
        let bin = server.binaries.isEmpty ? "" : "'\(server.binaries)/bin/"
        let end = server.binaries.isEmpty ? "" : "'"
        switch server.engine {
        case "postgresql": return "\(bin)psql\(end) -h 127.0.0.1 -p \(server.port) -U postgres"
        case "redis": return "\(bin)redis-cli\(end) -p \(server.port)"
        case "mongodb": return "\(bin)mongosh\(end) --port \(server.port)"
        default: return "\(bin)mysql\(end) -h 127.0.0.1 -P \(server.port) -u root"
        }
    }
}

enum LogFinderDates { static func modified(_ p: String) -> Date { ((try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date) ?? .distantPast } }

// MARK: Network

/// Who is using the network, now and since they started: your projects and agents first, then apps and macOS.
struct NetworkScreen: View {
    let model: Model
    @ObservedObject var store: NetStore
    @ObservedObject var live: Live
    @State private var open: Int32?
    @State private var all = false
    var body: some View {
        let byPid = Dictionary((live.snapshot?.procs ?? []).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let agents = Set(model.digests.digest.agents.map(\.proc.pid))
        let q = model.query.lowercased()
        let label: (NetRate) -> String = { r in byPid[r.pid].map { p in agents.contains(p.pid) ? (model.digests.digest.agents.first { $0.proc.pid == p.pid }?.tool ?? p.label) : p.label } ?? r.name }
        let rows = store.rates.filter { $0.down + $0.up > 0 || $0.totalIn + $0.totalOut > 0 }
            .filter { q.isEmpty || label($0).lowercased().contains(q) || (byPid[$0.pid]?.project ?? "").lowercased().contains(q) }
        let mine = rows.filter { byPid[$0.pid]?.projectRoot != nil || agents.contains($0.pid) }
        let rest = rows.filter { r in !mine.contains { $0.pid == r.pid } }
        Group {
            if store.rates.isEmpty { Loading(text: "Measuring traffic…") }
            else {
                Screen {
                    summary(rows, mine, label)
                    chart
                    Block(title: "Worth knowing") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(NetworkAnalysis.notes(rows, label: label)) { n in
                                Label { Text(n.text) } icon: { Image(systemName: n.icon).foregroundStyle(Color(nsColor: n.tone.color)) }
                            }
                        }.card()
                    }
                    if !mine.isEmpty { list("Your projects and agents", mine, byPid, label) }
                    if !rest.isEmpty { list("Apps and macOS", all ? rest : Array(rest.prefix(12)), byPid, label, more: all ? 0 : max(0, rest.count - 12)) }
                }
            }
        }
        .fadesBetweenStates(store.rates.isEmpty)
        .onAppear { store.begin() }.onDisappear { store.end() }
    }

    /// The network at a glance, like Overview's figures.
    private func summary(_ rows: [NetRate], _ mine: [NetRate], _ label: (NetRate) -> String) -> some View {
        let s = live.stats
        let active = rows.filter { $0.down + $0.up >= 1024 }.count
        let topDown = rows.max { $0.down < $1.down }, topUp = rows.max { $0.up < $1.up }
        return HStack(spacing: 0) {
            SummaryFigure(icon: "arrow.down", title: "Download", value: Format.rate(s.down), "now", Theme.network)
            SummaryFigure(icon: "arrow.up", title: "Upload", value: Format.rate(s.up), "now", Theme.network2)
            SummaryFigure(icon: "app.connected.to.app.below.fill", title: "Using it", value: "\(active)", active == 1 ? "app moving data" : "apps moving data", Theme.cpu)
            SummaryFigure(icon: "folder", title: "Projects and agents", value: Format.rate(mine.reduce(0) { $0 + $1.down + $1.up }), "of the traffic now", Theme.disk)
            let down = topDown.flatMap { $0.down >= 1024 ? $0 : nil }, up = topUp.flatMap { $0.up >= 1024 ? $0 : nil }
            SummaryFigure(icon: "arrow.down.circle", title: "Top download", value: down.map(label) ?? "–", down.map { Format.rate($0.down) } ?? "nothing now", Theme.network)
            SummaryFigure(icon: "arrow.up.circle", title: "Top upload", value: up.map(label) ?? "–", up.map { Format.rate($0.up) } ?? "nothing now", Theme.network2)
        }.card()
    }

    /// Download and upload over the last few minutes.
    private var chart: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Label("Download", systemImage: "arrow.down").foregroundStyle(Color(nsColor: Theme.network))
                Label("Upload", systemImage: "arrow.up").foregroundStyle(Color(nsColor: Theme.network2))
                Spacer()
                Text("Last 3 minutes · peak \(Format.rate(Double(live.down.max() ?? 0))) down, \(Format.rate(Double(live.up.max() ?? 0))) up").foregroundStyle(.secondary)
            }.font(.caption)
            let top = Float(max(64 * 1024, Double(max(live.down.max() ?? 0, live.up.max() ?? 0)) * 1.2))
            ZStack {
                Sparkline(values: live.down, top: top, color: Color(nsColor: Theme.network))
                Sparkline(values: live.up, top: top, color: Color(nsColor: Theme.network2))
            }.frame(height: 90)
        }.card()
    }

    private func list(_ title: String, _ rows: [NetRate], _ byPid: [Int32: Proc], _ label: @escaping (NetRate) -> String, more: Int = 0) -> some View {
        let peak = max(1, rows.map { $0.down + $0.up }.max() ?? 1)
        return Block(title: title, count: rows.count + more) {
            VStack(spacing: 0) {
                ForEach(rows) { r in
                    NetRow(rate: r, proc: byPid[r.pid], name: label(r), peak: peak, open: open == r.pid, model: model,
                           place: byPid[r.pid]?.project ?? model.digests.digest.agents.first { $0.proc.pid == r.pid }?.projectRoot.map { ($0 as NSString).lastPathComponent }) { withAnimation(Motion.content) { open = open == r.pid ? nil : r.pid } }
                    if r.id != rows.last?.id { Divider() }
                }
                if more > 0 {
                    Divider()
                    Button("Show All \(rows.count + more)") { withAnimation(Motion.content) { all = true } }.buttonStyle(.link).padding(.top, 10).frame(maxWidth: .infinity)
                }
            }.card()
        }
    }
}

/// One process's traffic in a line; click it to see who it is connected to.
struct NetRow: View {
    let rate: NetRate, proc: Proc?, name: String, peak: Double, open: Bool, model: Model
    var place: String? = nil // the project, or the folder an agent works in
    let toggle: () -> Void
    @State private var peers: [(host: String, port: UInt16)]?
    var body: some View {
        let r = rate
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2).foregroundStyle(.tertiary).frame(width: 10)
                    Image(nsImage: proc.map { Icons.icon($0, framework: false) } ?? Icons.symbol("gearshape")).frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).fontWeight(.medium).lineLimit(1)
                        Text(place.map { "In \($0)" } ?? "PID \(String(r.pid))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(width: 240, alignment: .leading)
                    // Now: down and up, with a bar for how this compares with the busiest row.
                    // The bar takes the free width, so the row reads across instead of leaving a gap in the middle.
                    FillBar(fraction: (r.down + r.up) / peak, color: Theme.network).frame(minWidth: 90, maxWidth: .infinity)
                    Text("↓ \(Format.rate(r.down))").foregroundStyle(r.down >= 1024 ? Color(nsColor: Theme.network) : .secondary).frame(width: 90, alignment: .trailing)
                    Text("↑ \(Format.rate(r.up))").foregroundStyle(r.up >= 1024 ? Color(nsColor: Theme.network2) : .secondary).frame(width: 90, alignment: .trailing)
                    Text("\(Format.traffic(r.totalIn)) in · \(Format.traffic(r.totalOut)) out").foregroundStyle(.secondary).help("Since it started")
                        .frame(width: 190, alignment: .trailing)
                }
                .font(.callout).monospacedDigit().contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    if let peers {
                        if peers.isEmpty { Text("No outside connections right now.").font(.caption).foregroundStyle(.secondary) }
                        ForEach(Array(peers.prefix(12).enumerated()), id: \.offset) { _, p in
                            HStack { Text(p.host).textSelection(.enabled); Spacer(); Text(verbatim: ":\(p.port)").monospacedDigit().foregroundStyle(.secondary) }.font(.caption)
                        }
                        if peers.count > 12 { Text("and \(peers.count - 12) more").font(.caption).foregroundStyle(.secondary) }
                    } else { ProgressView().controlSize(.small) }
                    if let proc { Button("Inspect Process") { model.inspect(proc.key) }.controlSize(.small).secondaryAction().padding(.top, 4) }
                }
                .padding(.leading, 40)
                .task(id: r.pid) {
                    let pid = r.pid
                    while !Task.isCancelled {
                        let list = await Task.detached { Remote.peers(pid: pid).map { (Remote.name($0.0), $0.1) } }.value
                        var seen = Set<String>()
                        peers = list.filter { seen.insert("\($0.0):\($0.1)").inserted }.map { (host: $0.0, port: $0.1) }.sorted { $0.host < $1.host }
                        try? await Task.sleep(for: .seconds(4))
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: Homebrew services

/// A Homebrew service that isn't a database (nginx, dnsmasq, php…), in one line: state, ports, usage and controls.
struct ServiceRow: View {
    let service: BrewService, procs: [Proc], busy: Bool, model: Model
    let act: (Brew.Action) -> Void
    var body: some View {
        let s = service
        let root = s.pid.flatMap { pid in procs.first { $0.pid == pid } }
        let tree = root.map { ProcTree.subtree(of: $0.key, in: procs) } ?? []
        let ports = Set(tree.flatMap(\.listeners).map(\.port)).sorted()
        HStack(spacing: 12) {
            Dot(tone: s.running ? .good : s.failed ? .critical : .neutral)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.name).fontWeight(.medium).lineLimit(1)
                Text(s.asRoot ? "via Homebrew · started with sudo" : "via Homebrew").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 220, alignment: .leading)
            Text(ports.map { ":\($0)" }.joined(separator: " ")).font(.system(.callout, design: .monospaced)).foregroundStyle(Color(nsColor: Tone.info.color)).lineLimit(1)
            Spacer(minLength: 8)
            Text(busy ? "Working…" : Self.status(s)).font(.caption).foregroundStyle(s.failed ? Color(nsColor: Tone.critical.color) : .secondary).frame(width: 110, alignment: .leading)
            Text(root.map { _ in "\(Format.cpu(tree.reduce(0) { $0 + ($1.cpu ?? 0) })) · \(Format.memory(tree.reduce(0) { $0 + ($1.memory ?? 0) }))" } ?? "")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
            HStack(spacing: 10) {
                let logs = Self.logSources(s)
                if !logs.isEmpty { IconButton("text.alignleft", "Logs") { model.showLogs(s.name, extra: logs) } }
                if let root { IconButton("info.circle", "Inspect") { model.inspect(root.key) } }
                if s.running {
                    IconButton("arrow.clockwise", "Restart") { act(.restart) }
                    IconButton("stop.circle", "Stop") { act(.stop) }
                } else { IconButton("play.circle", "Start") { act(.start) } }
            }
            .frame(width: 110, alignment: .trailing)
            .disabled(busy || s.asRoot)
        }
        .padding(.vertical, 8)
        .help(s.asRoot ? "Started with sudo, so it can only be changed with sudo brew services in Terminal." : (s.command ?? s.name))
    }
    static func status(_ s: BrewService) -> String {
        if s.running { return "Running" }
        switch s.status {
        case "error": return s.exitCode.map { "Failed, exit \($0)" } ?? "Failed"
        case "none": return "Not started"
        case "stopped": return "Stopped"
        case "scheduled": return "Scheduled"
        default: return s.status.capitalized
        }
    }
    static func logSources(_ s: BrewService) -> [LogSource] {
        Array(Set([s.log, s.errorLog].compactMap { $0 })).sorted().filter { Demo.on || FileManager.default.fileExists(atPath: $0) }
            .map { LogSource(name: ($0 as NSString).lastPathComponent, path: $0) }
    }
}

// MARK: Local model servers

/// What an Ollama server has loaded, on Overview. Asks Ollama every few seconds while Overview is visible.
struct LoadedModelsBlock: View {
    let port: UInt16
    @State private var models: [LoadedModel]?
    @State private var busy: Set<String> = []
    @State private var problem: String?
    var body: some View {
        Group {
            if let models {
                Block(title: "Models", count: models.count) {
                    VStack(alignment: .leading, spacing: Metrics.inner) {
                        if models.isEmpty { Text("Ollama is running with no model loaded.").font(.callout).foregroundStyle(.secondary) }
                        ForEach(models) { m in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.name).lineLimit(1)
                                    Text(detail(m)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text(Format.memory(m.bytes)).monospacedDigit().foregroundStyle(.secondary)
                                IconButton("eject", "Unload \(m.name) to free its memory") { unload(m) }.disabled(busy.contains(m.id))
                            }.font(.callout)
                        }
                        if let problem { Text(problem).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                    }.card()
                }
            } else { Color.clear.frame(height: 0) } // something must be on screen for .task to run
        }
        .task(id: port) { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(5)) } }
    }
    private func detail(_ m: LoadedModel) -> String {
        var parts = ["Ollama"] + [m.parameters, m.quantization].compactMap { $0 }
        if m.gpuBytes > 0, m.gpuBytes < m.bytes { parts.append("\(Int((Double(m.gpuBytes) / Double(max(1, m.bytes)) * 100).rounded()))% on GPU") }
        if let u = m.unloads {
            let mins = Int((u.timeIntervalSinceNow / 60).rounded(.up))
            parts.append(mins <= 0 ? "unloading" : "unloads in \(mins) min")
        } else { parts.append("stays loaded") }
        return parts.joined(separator: " · ")
    }
    private func load() async {
        if Demo.on { if models == nil { models = Demo.models }; return }
        if let m = await Ollama.loaded(port: port) { models = m }
    }
    private func unload(_ m: LoadedModel) {
        if Demo.on { models?.removeAll { $0.id == m.id }; return }
        busy.insert(m.id); problem = nil
        Task {
            if let err = await Ollama.unload(m.name, port: port) { problem = err }
            busy.remove(m.id); await load()
        }
    }
}
