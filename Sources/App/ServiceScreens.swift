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
    @State private var selection: String?
    @State private var newServer = false
    @State private var upgrading: OwnServer?
    var body: some View {
        Group {
            if !loaded { Loading(text: "Looking for services…") }
            else if servers.isEmpty && other.isEmpty {
                Empty(title: "No database servers yet", icon: "cylinder.split.1x2", text: "Make one here: PostgreSQL, MySQL, MariaDB or Redis, any version, with its own port and data. Servers from DBngin or Homebrew, and Homebrew services such as nginx, show up here too.") {
                    Button("New Database Server…") { newServer = true }.primaryAction()
                }
            } else {
                let q = model.query.lowercased()
                let shown = servers.filter { s in q.isEmpty || "\(s.type) \(s.name) \(s.port) \(s.source.rawValue)".lowercased().contains(q) || (info[s.id]?.databases.contains { $0.name.lowercased().contains(q) } ?? false) }
                let others = other.filter { q.isEmpty || $0.name.lowercased().contains(q) }
                Screen {
                    if let problem { Notice(symbol: "exclamationmark.triangle", tone: .critical, title: "Something went wrong", text: problem).card(Theme.critical) }
                    summary
                    NotesCard(notes: DatabaseAnalysis.notes(servers: servers, info: info, usage: usage, services: other), model: model)
                    if !shown.isEmpty || !others.isEmpty {
                        // One table of every service beside the details of the chosen one.
                        let ids = shown.map(\.id) + others.map(\.id)
                        let current = selection.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
                        ListDetail(detailWidth: 380) {
                            SectionCard(title: "Services", detail: "\(shown.filter(\.running).count + others.filter(\.running).count) of \(ids.count) running") {
                                if Module.databases.isOn { ActionButton("New Server…", symbol: "plus") { newServer = true }.help("A PostgreSQL, MySQL, MariaDB or Redis server of its own, any version Homebrew has") }
                            } content: {
                                ColumnHeader(columns: [ColumnSpec(title: "Service"), ColumnSpec(title: "Status", width: 120), ColumnSpec(title: "Port", width: 110)], trailing: Metrics.rowActions)
                                ForEach(Array(shown.enumerated()), id: \.element.id) { i, d in
                                    HoverRow(selected: current == d.id, last: i == shown.count - 1 && others.isEmpty, action: { selection = d.id }) {
                                        serviceCells(icon: DatabaseCard.logo(d.engine, side: 22), name: d.type, detail: d.version,
                                                     status: busy.contains(d.id) ? ("Working…", .info) : d.running ? ("Running", .good) : ("Stopped", .neutral),
                                                     ports: [d.port])
                                        HStack(spacing: 6) {
                                            if d.managed {
                                                if d.running { SquareIconButton("stop.fill", "Stop") { stop(d, usage.filter { DatabaseAnalysis.uses($0, d) }) } }
                                                else { SquareIconButton("play.fill", "Start", tone: .good) { perform(d, start: true) } }
                                            }
                                            MoreMenu {
                                                Button("Logs") { model.showLogs(d.name, extra: logs(d)) }
                                                Button("Show on Servers") { model.show(.ports, query: "port:\(d.port)") }
                                            }
                                        }.frame(width: Metrics.rowActions, alignment: .trailing).disabled(busy.contains(d.id))
                                    }
                                }
                                ForEach(Array(others.enumerated()), id: \.element.id) { i, b in
                                    let ports = ServiceRow.ports(b, live.snapshot?.procs ?? [])
                                    HoverRow(selected: current == b.id, last: i == others.count - 1, action: { selection = b.id }) {
                                        serviceCells(icon: Icons.logoTile(b.name.split(separator: "@").first.map(String.init) ?? b.name, side: 22), name: b.name, detail: "Homebrew",
                                                     status: busy.contains(b.id) ? ("Working…", .info) : b.running ? ("Running", .good) : b.failed ? ("Failed", .critical) : (ServiceRow.status(b), .neutral),
                                                     ports: ports)
                                        HStack(spacing: 6) {
                                            if b.running { SquareIconButton("stop.fill", "Stop") { act(b, .stop) } }
                                            else { SquareIconButton("play.fill", "Start", tone: .good) { act(b, .start) } }
                                            MoreMenu {
                                                Button("Restart") { act(b, .restart) }.disabled(!b.running)
                                                Button("Logs") { model.showLogs(b.name, extra: ServiceRow.logSources(b)) }
                                            }
                                        }.frame(width: Metrics.rowActions, alignment: .trailing).disabled(busy.contains(b.id) || b.asRoot)
                                    }
                                }
                            }
                            // ↑ ↓ choose a service, Return opens its logs.
                            .tableKeys(ids, selection: Binding(get: { current }, set: { selection = $0 }), open: { id in
                                if let d = shown.first(where: { $0.id == id }) { model.showLogs(d.name, extra: logs(d)) }
                                else if let b = others.first(where: { $0.id == id }) { model.showLogs(b.name, extra: ServiceRow.logSources(b)) }
                            })
                        } detail: {
                            if let d = shown.first(where: { $0.id == current }) {
                                DatabaseCard(server: d, info: info[d.id], usage: usage.filter { DatabaseAnalysis.uses($0, d) }, busy: busy.contains(d.id),
                                             proc: live.snapshot?.procs.first { p in p.listeners.contains { $0.port == d.port } }, tablePlus: tablePlus(d), model: model,
                                             logs: { model.showLogs(d.name, extra: logs(d)) }, start: { perform(d, start: true) }, stop: { stop(d, usage.filter { DatabaseAnalysis.uses($0, d) }) },
                                             changed: { Task { await load() } }, remove: { remove(d, usage.filter { DatabaseAnalysis.uses($0, d) }) },
                                             upgrade: { if Demo.on { problem = "Demo mode: database servers can't be changed." } else { upgrading = OwnServers.server(d) } },
                                             rollBack: { rollBack(d, usage.filter { DatabaseAnalysis.uses($0, d) }) }, deleteOldData: { deleteOldData(d) })
                            } else if let b = others.first(where: { $0.id == current }) {
                                ServiceDetail(service: b, procs: live.snapshot?.procs ?? [], busy: busy.contains(b.id), model: model, act: { act(b, $0) })
                            }
                        }
                    }
                }
            }
        }
        .fadesBetweenStates(loaded)
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(15)) } }
        .onReceive(model.$newDBServer) { if $0 { newServer = true; model.newDBServer = false } }
        .sheet(isPresented: $newServer) { NewDBServerSheet(model: model, existing: servers) { Task { await load() } } }
        .sheet(item: $upgrading) { own in
            UpgradeDBServerSheet(model: model, server: own, users: Set(usage.filter { $0.port == own.port }.map(\.project)).sorted()) { Task { await load() } }
        }
    }

    /// A row's cells: icon, name and version, status, ports.
    @ViewBuilder private func serviceCells(icon: NSImage?, name: String, detail: String, status: (String, Tone), ports: [UInt16]) -> some View {
        HStack(spacing: 10) {
            if let icon { Image(nsImage: icon).resizable().interpolation(.high).frame(width: 22, height: 22) }
            else { Image(systemName: "gearshape").foregroundStyle(.secondary).frame(width: 22, height: 22) }
            Text(name).fontWeight(.medium).lineLimit(1)
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        StatusTag(status.0, status.1).frame(width: 120, alignment: .leading)
        HStack(spacing: 4) { ForEach(ports.prefix(2), id: \.self) { PortTag(port: $0) } }.frame(width: 110, alignment: .leading)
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
        return FigureStrip {
            SummaryFigure(icon: "gearshape.2", title: "Running", value: "\(up) of \(all)", "services", Theme.disk)
            SummaryFigure(icon: "tablecells", title: "Databases", value: "\(dbs.count)", size > 0 ? "\(Format.memory(size)) in total" : "on running servers", Theme.cpu)
            SummaryFigure(icon: "link", title: "Connections", value: "\(connections)", "open now", Theme.network)
            SummaryFigure(icon: "folder", title: "Projects", value: "\(projects.count)", unused > 0 ? "use them · \(unused) \(unused == 1 ? "database" : "databases") unused" : "use these servers", Theme.cpu2)
                .help("Read from the DB_* and DATABASE_URL settings in each project's .env")
        }
    }

    private func load() async {
        if Demo.on {
            if !loaded { servers = Demo.databases.map(\.0); info = Dictionary(uniqueKeysWithValues: Demo.databases.map { ($0.0.id, $0.1) }); usage = Demo.projectDBs; other = Demo.brew.filter { !$0.name.hasPrefix("postgres") && !$0.name.hasPrefix("redis") && !$0.name.hasPrefix("mysql") }; loaded = true }
            return
        }
        let procs = model.live.snapshot?.procs ?? [], scope = model.registry?.scope ?? NSHomeDirectory() + "/dev"
        let dbOn = Module.databases.isOn, brewOn = Module.brew.isOn
        let r = await Task.detached { () -> ([DBServer], [BrewService], [BrewService], [String: DBInfo], [ProjectDB], [String]) in
            let brew = brewOn && Brew.installed ? Brew.services() ?? [] : []
            // With the Databases module off, Homebrew's database formulas are listed as plain services.
            guard dbOn else { return ([], brew, brew, [:], [], []) }
            // An upgrade that didn't finish (Devtop was stopped in the middle): back on the old data first.
            let repaired = OwnServers.load().filter { $0.upgrading != nil }.compactMap { DBUpgrade.repair($0, runner: LiveUpgradeRunner()).note }
            let merged = DBControl.all(procs: procs, brew: brew)
            var info: [String: DBInfo] = [:]
            for s in merged.databases where s.running { info[s.id] = DBProbe.info(s) }
            return (merged.databases, merged.other, brew, info, ProjectDB.scan(scope), repaired)
        }.value
        servers = r.0; other = r.1; brew = Dictionary(r.2.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }); info = r.3; usage = r.4; loaded = true
        if !r.5.isEmpty { problem = r.5.joined(separator: "\n") }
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
        if let own = OwnServers.server(s) { return [LogSource(name: "server.log", path: OwnServers.log(own))] }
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
    /// Deletes one of Devtop's own servers: stopped, then its folder, data included, goes to the Trash.
    private func remove(_ s: DBServer, _ users: [ProjectDB]) {
        guard let own = OwnServers.server(s) else { return }
        if Demo.on { problem = "Demo mode: database servers can't be changed."; return }
        let a = NSAlert(); a.messageText = "Delete \(own.name)?"
        a.informativeText = "It stops, and its folder with every database in it moves to the Trash. You can put it back from there until the Trash is emptied."
            + (users.isEmpty ? "" : "\n\nUsed by \(Set(users.map(\.project)).sorted().joined(separator: ", ")).")
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        guard model.ask(a) else { return }
        busy.insert(s.id); problem = nil
        Task {
            let err = await Task.detached { OwnServers.remove(own) }.value
            busy.remove(s.id)
            if let err { problem = "\(own.name): \(err)" }
            await load(); model.tick(full: true)
        }
    }
    /// Back to the version before an upgrade, on its old data; what was written since moves to the Trash with the newer data.
    private func rollBack(_ s: DBServer, _ users: [ProjectDB]) {
        guard let own = OwnServers.server(s), let p = own.previous else { return }
        if Demo.on { problem = "Demo mode: database servers can't be changed."; return }
        let a = NSAlert(); a.messageText = "Roll \(own.name) back to \(p.version)?"
        a.informativeText = "It goes back to its data from before the upgrade, on the same port. Anything changed since then is in the \(own.version) data, which moves to the Trash."
            + (users.isEmpty ? "" : "\n\nUsed by \(Set(users.map(\.project)).sorted().joined(separator: ", ")).")
        a.addButton(withTitle: "Roll Back"); a.addButton(withTitle: "Cancel")
        guard model.ask(a) else { return }
        busy.insert(s.id); problem = nil
        Task {
            let r = await Task.detached { DBUpgrade.rollBack(own, runner: LiveUpgradeRunner()) }.value
            busy.remove(s.id)
            if let err = r.error { problem = "\(own.name): \(err)" }
            await load(); model.tick(full: true)
        }
    }
    /// Forgets the version before an upgrade: its data folder moves to the Trash.
    private func deleteOldData(_ s: DBServer) {
        guard let own = OwnServers.server(s), let p = own.previous else { return }
        if Demo.on { problem = "Demo mode: database servers can't be changed."; return }
        let a = NSAlert(); a.messageText = "Delete the \(p.version) data of \(own.name)?"
        a.informativeText = "Its folder from before the upgrade moves to the Trash, and the upgrade can no longer be rolled back."
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        guard model.ask(a) else { return }
        busy.insert(s.id); problem = nil
        Task {
            let r = await Task.detached { DBUpgrade.deleteOldData(own, runner: LiveUpgradeRunner()) }.value
            busy.remove(s.id)
            if let err = r.error { problem = "\(own.name): \(err)" }
            await load()
        }
    }
    private func perform(_ s: DBServer, start: Bool) {
        if Demo.on { problem = "Demo mode: database servers can't be changed."; return }
        busy.insert(s.id); problem = nil
        Task {
            let err = await Task.detached { start ? DBControl.start(s) : DBControl.stop(s) }.value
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
    var changed: () -> Void = {}
    var remove: () -> Void = {}
    var upgrade: () -> Void = {}
    var rollBack: () -> Void = {}
    var deleteOldData: () -> Void = {}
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
                HStack(spacing: 6) {
                    PortTag(port: s.port)
                    StatusTag(busy ? "Working…" : s.running ? "Running" : "Stopped", busy ? .info : s.running ? .good : .neutral)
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
                                    ShareBar(fraction: Double(b) / largest)
                                    Text(Format.memory(b)).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                                }
                            }
                        }
                        if dbs.count > 5 {
                            ShowAllButton(count: dbs.count, expanded: all) { all.toggle() }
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
                if let u = tablePlus, s.running { ActionButton("TablePlus", symbol: "tablecells") { NSWorkspace.shared.open(u) } }
                if s.managed { ActionButton("Logs", symbol: "doc.text") { logs() } }
                MoreMenu(help: "More actions") {
                    if ["postgresql", "mysql", "mariadb"].contains(s.engine) { Button("New Database…") { model.dbSetup = DBSetupRequest(server: s) } }
                    // One click; the database is chosen in the browser, where a server with dozens of them fits better than a submenu.
                    if DBBrowser.supports(s), s.running, let first = dbs.first(where: { !DBBrowser.isSystem($0.name, engine: s.engine) }) {
                        Button("Browse…") { model.dbBrowse = DBBrowseRequest(server: s, database: first.name) }
                    }
                    Button("Copy Connection URL") { Format.copy(connectionURL) }
                    Button("Copy Command-Line Client Command") { Format.copy(clientCommand) }
                    Divider()
                    Button("Show on Servers") { model.show(.ports, query: "port:\(s.port)") }
                    if let own = OwnServers.server(s) {
                        Divider()
                        Toggle("Start at Login", isOn: Binding(get: { own.atLogin }, set: { on in
                            let t = OwnServers.setAtLogin(own, on)
                            OwnServers.save(OwnServers.load().map { $0.id == t.id ? t : $0 }); changed()
                        }))
                        Button("Show Data in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: OwnServers.data(own))]) }
                        Divider()
                        Button("Upgrade…") { upgrade() }
                        if let p = own.previous {
                            Button("Roll Back to \(p.version)…") { rollBack() }
                            Button("Delete Old Data…") { deleteOldData() }
                        }
                        Divider()
                        Button("Delete Server…", role: .destructive) { remove() }
                    }
                }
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
        case .devtop: "Devtop · \(server.formula ?? server.name)"
        case .dbngin: "via DBngin · \(server.name)"
        case .homebrew: server.managed ? "via Homebrew · \(server.formula ?? server.name)" : "via Homebrew (started with sudo)"
        case .manual: "started by hand"
        }
    }
    @ViewBuilder private var logo: some View {
        if let tile = Self.logo(server.engine, side: 32) { Image(nsImage: tile).resizable().interpolation(.high) }
    }
    /// The engine's logo tile; MySQL, which has no logo of its own here, gets a cylinder in its blue.
    static func logo(_ engine: String, side: CGFloat) -> NSImage? {
        if let slug = ["postgresql": "postgresql", "mariadb": "mariadb", "redis": "redis", "mongodb": "mongodb"][engine], let t = Icons.logoTile(slug, side: side) { return t }
        return Icons.symbolTile("cylinder.split.1x2", side: side, color: NSColor(srgbRed: 0x44 / 255, green: 0x79 / 255, blue: 0xA1 / 255, alpha: 1))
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
    @Environment(\.windowSize) private var windowSize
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
                    NotesCard(notes: NetworkAnalysis.notes(rows, label: label), model: model)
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
        return FigureStrip {
            SummaryFigure(icon: "arrow.down", title: "Download", value: Format.rate(s.down), "now", Theme.network)
            SummaryFigure(icon: "arrow.up", title: "Upload", value: Format.rate(s.up), "now", Theme.network2)
            SummaryFigure(icon: "app.connected.to.app.below.fill", title: "Apps", value: "\(active)", topDown.flatMap { $0.down >= 1024 ? "most: \(label($0))" : nil } ?? "moving data now", Theme.cpu)
            SummaryFigure(icon: "folder", title: "Projects and agents", value: Format.rate(mine.reduce(0) { $0 + $1.down + $1.up }), "of the traffic now", Theme.disk)
        }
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
        let wide = windowSize.width == 0 || windowSize.width >= 1100
        return SectionCard(title, detail: "\(rows.count + more)") {
            VStack(spacing: 0) {
                ColumnHeader(columns: [ColumnSpec(title: "App"), ColumnSpec(title: "Down", width: 90, alignment: .trailing), ColumnSpec(title: "Up", width: 90, alignment: .trailing)]
                             + (wide ? [ColumnSpec(title: "Since it started", width: 190, alignment: .trailing)] : []))
                ForEach(rows) { r in
                    NetRow(rate: r, proc: byPid[r.pid], name: label(r), peak: peak, open: open == r.pid, model: model,
                           place: byPid[r.pid]?.project ?? model.digests.digest.agents.first { $0.proc.pid == r.pid }?.projectRoot.map { ProjectName.short($0) }) { withAnimation(Motion.content) { open = open == r.pid ? nil : r.pid } }
                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 2)
                    if r.id != rows.last?.id || more > 0 { RowDivider() }
                }
                if more > 0 { ShowAllButton(count: rows.count + more) { all = true } }
            }
        }
    }
}

/// One process's traffic in a line; click it to see who it is connected to.
struct NetRow: View {
    let rate: NetRate, proc: Proc?, name: String, peak: Double, open: Bool, model: Model
    var place: String? = nil // the project, or the folder an agent works in
    let toggle: () -> Void
    @State private var peers: [(host: String, port: UInt16)]?
    @Environment(\.windowSize) private var windowSize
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
                    }.frame(minWidth: 140, idealWidth: 240, maxWidth: 240, alignment: .leading).layoutPriority(1)
                    // Now: down and up, with a bar for how this compares with the busiest row.
                    // The bar takes the free width, so the row reads across instead of leaving a gap in the middle.
                    FillBar(fraction: (r.down + r.up) / peak, color: Theme.network).frame(minWidth: 40, maxWidth: .infinity)
                    Text("↓ \(Format.rate(r.down))").foregroundStyle(r.down >= 1024 ? Color(nsColor: Theme.network) : .secondary).frame(width: 90, alignment: .trailing)
                    Text("↑ \(Format.rate(r.up))").foregroundStyle(r.up >= 1024 ? Color(nsColor: Theme.network2) : .secondary).frame(width: 90, alignment: .trailing)
                    // Totals since it started: only when the window has room for them.
                    if windowSize.width == 0 || windowSize.width >= 1100 {
                        Text("\(Format.traffic(r.totalIn)) in · \(Format.traffic(r.totalOut)) out").foregroundStyle(.secondary).help("Since it started")
                            .frame(width: 190, alignment: .trailing)
                    }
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
                    } else { Spinner() }
                    if let proc { Button("Show Details") { model.inspect(proc.key) }.smallControls().secondaryAction().padding(.top, 4) }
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

/// Facts about a Homebrew service that isn't a database (nginx, dnsmasq, php…), shared by its row and its details.
enum ServiceRow {
    /// The ports a service's processes listen on.
    static func ports(_ s: BrewService, _ procs: [Proc]) -> [UInt16] {
        guard let root = s.pid.flatMap({ pid in procs.first { $0.pid == pid } }) else { return [] }
        return Set(ProcTree.subtree(of: root.key, in: procs).flatMap(\.listeners).map(\.port)).sorted()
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

/// The details of a Homebrew service that isn't a database: its state, ports, what it uses, and its actions.
struct ServiceDetail: View {
    let service: BrewService, procs: [Proc], busy: Bool, model: Model
    let act: (Brew.Action) -> Void
    var body: some View {
        let s = service
        let root = s.pid.flatMap { pid in procs.first { $0.pid == pid } }
        let tree = root.map { ProcTree.subtree(of: $0.key, in: procs) } ?? []
        let ports = ServiceRow.ports(s, procs)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let t = Icons.logoTile(s.name.split(separator: "@").first.map(String.init) ?? s.name, side: 32) { Image(nsImage: t).resizable().interpolation(.high).frame(width: 32, height: 32) }
                else { Image(nsImage: Icons.symbolTile("gearshape.2", side: 32, color: Tone.info.color)) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.name).font(.headline)
                    StatusTag(busy ? "Working…" : s.running ? "Running" : ServiceRow.status(s), busy ? .info : s.running ? .good : s.failed ? .critical : .neutral)
                }
            }
            VStack(spacing: 0) {
                fact("Runs") { Text(s.asRoot ? "Homebrew, with sudo" : "Homebrew") }
                RowDivider()
                fact("Ports") { HStack(spacing: 4) { if ports.isEmpty { Text("–").foregroundStyle(.secondary) }; ForEach(ports, id: \.self) { PortTag(port: $0) } } }
                if root != nil {
                    RowDivider()
                    fact("CPU · memory") { Text("\(Format.cpu(tree.reduce(0) { $0 + ($1.cpu ?? 0) })) · \(Format.memory(tree.reduce(0) { $0 + ($1.memory ?? 0) }))").monospacedDigit() }
                }
            }
            if s.asRoot { Text("Started with sudo, so it can only be changed with sudo brew services in Terminal.").font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                let logs = ServiceRow.logSources(s)
                if !logs.isEmpty { ActionButton("Logs", symbol: "doc.text") { model.showLogs(s.name, extra: logs) } }
                if let root { ActionButton("Details", symbol: "info.circle") { model.inspect(root.key) } }
                Spacer(minLength: 0)
                if s.running {
                    ActionButton("Restart", symbol: "arrow.clockwise") { act(.restart) }
                    ActionButton("Stop", symbol: "stop.fill", role: .destructive) { act(.stop) }
                } else { ActionButton("Start", symbol: "play.fill", role: .start) { act(.start) } }
            }
            .smallControls().disabled(busy || s.asRoot)
        }
        .card()
    }
    private func fact<V: View>(_ k: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); v() }.font(.callout).padding(.vertical, 8)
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
                SectionCard("Models", detail: "\(models.count)") {
                    VStack(alignment: .leading, spacing: 0) {
                        if models.isEmpty { Text("Ollama is running with no model loaded.").font(.callout).foregroundStyle(.secondary).padding(Metrics.cardPadding) }
                        ForEach(models) { m in
                            HoverRow(last: m.id == models.last?.id) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.name).lineLimit(1)
                                    Text(detail(m)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text(Format.memory(m.bytes)).monospacedDigit().foregroundStyle(.secondary)
                                SquareIconButton("eject", "Unload \(m.name) to free its memory") { unload(m) }.disabled(busy.contains(m.id))
                            }
                        }
                        if let problem { Text(problem).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).padding(Metrics.cardPadding) }
                    }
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

/// Booted simulators and the memory each uses, with Shut Down. Shown only while one runs (issue #5).
struct SimulatorsBlock: View {
    let model: Model
    /// On a project's page: its parts by port. Only simulators running an app connected to one of them are shown.
    var parts: [UInt16: String]? = nil
    @State private var sims: [BootedSimulator]?
    @State private var apps: [Simulators.App] = []
    @State private var busy: Set<String> = []
    @State private var problem: String?
    var body: some View {
        Group {
            if let sims, !sims.isEmpty {
                SectionCard(parts == nil ? "Simulators" : "Running on simulators", detail: "\(sims.count)") {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sims) { s in
                            HoverRow(last: s.id == sims.last?.id) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.name).lineLimit(1)
                                    Text(subtitle(s)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if let m = s.memory { Text(Format.memory(m)).monospacedDigit().foregroundStyle(.secondary) }
                                SquareIconButton("power", "Shut down \(s.name) to free its memory") { shutDown(s) }.disabled(busy.contains(s.id))
                            }
                        }
                        if let problem { Text(problem).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).padding(Metrics.cardPadding) }
                    }
                }
            } else { Color.clear.frame(height: 0) } // something must be on screen for .task to run
        }
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(5)) } }
    }
    private func subtitle(_ s: BootedSimulator) -> String {
        let mine = apps.filter { $0.udid == s.udid }.map { a in a.name + " → " + a.ports.map { p in parts?[p].map { "\($0) :\(p)" } ?? ":\(p)" }.joined(separator: ", ") }
        return ([s.runtime] + mine + (s.processes > 0 && parts == nil ? ["\(s.processes) processes"] : [])).joined(separator: " · ")
    }
    private func load() async {
        let procs = model.live.snapshot?.procs ?? []
        guard !Simulators.roots(procs).isEmpty else { sims = []; apps = []; return }
        let ports = Set(parts?.keys.map { $0 } ?? [])
        let found = parts == nil ? [] : await Task.detached { Simulators.apps(procs, ports: ports) }.value
        if parts != nil, found.isEmpty { sims = []; apps = []; return } // nothing of this project's runs in one
        guard let list = await Task.detached(operation: { Simulators.booted(procs: procs) }).value else { return }
        apps = found
        sims = parts == nil ? list : list.filter { s in found.contains { $0.udid == s.udid } }
    }
    private func shutDown(_ s: BootedSimulator) {
        let a = NSAlert()
        a.messageText = "Shut down \(s.name)?"
        a.informativeText = "Apps running in it quit without saving, as when you shut a device down. Its data stays, and Simulator can start it again."
        a.addButton(withTitle: "Shut Down"); a.addButton(withTitle: "Cancel")
        guard model.ask(a) else { return }
        busy.insert(s.id); problem = nil
        Task {
            problem = await Task.detached(operation: { Simulators.shutDown(s.udid) }).value
            busy.remove(s.id); await load()
        }
    }
}
