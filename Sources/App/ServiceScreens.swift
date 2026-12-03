import Engine
import SwiftUI

// MARK: Services: the port registry as a live health board

struct ServicesScreen: View {
    let model: Model
    @ObservedObject var live: Live
    @ObservedObject var checks: CheckStore
    @State private var showAll = false
    var body: some View {
        let procs = live.snapshot?.procs ?? []
        if let r = model.registry {
            let byPort = Dictionary(procs.flatMap { p in Set(p.listeners.map(\.port)).map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
            let q = model.query.lowercased()
            let entries = r.all.filter { q.isEmpty || "\($0.port) \($0.owner) \($0.service) \($0.group)".lowercased().contains(q) }
            let groups = Dictionary(grouping: entries, by: \.group).sorted { ($0.value.first?.index ?? 0) < ($1.value.first?.index ?? 0) }
            let up = entries.filter { byPort[$0.port] != nil }.count
            let wrong = model.digests.digest.insights.filter { [.wrongPort, .conflict].contains($0.kind) }
            Screen {
                ScreenBar {
                    ScreenNote("\(up) of \(entries.count) registered ports are in use · \(Demo.on ? "~/dev/PORTS.md" : (Model.registryPath as NSString).abbreviatingWithTildeInPath)")
                } trailing: {
                    Toggle("Show stopped", isOn: $showAll).toggleStyle(.switch).controlSize(.small)
                    Button("Check Running") { checks.run(entries.filter { byPort[$0.port] != nil && !DevServer.isService(byPort[$0.port]!) }.map { "port:\($0.port)" }) }
                        .secondaryAction().help("Sends one request to each running server and shows how it answered")
                }
                ForEach(wrong) { i in Notice(symbol: i.kind.symbol, tone: i.kind.tone, title: i.title, text: i.text).card(Theme.critical) }
                CardGrid(count: groups.count, minimum: 440) {
                    ForEach(groups, id: \.key) { g in group(g.key, g.value, byPort) }
                }
                RegistryCheckView(registry: r, procs: procs)
            }
        } else {
            Empty(title: "No port registry", icon: "checklist", text: "Choose a PORTS.md in Settings › Integrations. Each table row with a port becomes a live status here.")
        }
    }

    @ViewBuilder private func group(_ name: String, _ list: [PortRegistry.Entry], _ byPort: [UInt16: Proc]) -> some View {
        let running = list.filter { byPort[$0.port] != nil }
        let shown = showAll ? list : running
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: name.isEmpty ? "Ports" : name) { Pill("\(running.count) of \(list.count)", running.isEmpty ? .neutral : .good) }
            if shown.isEmpty { Text("Nothing running.").font(.callout).foregroundStyle(.secondary) }
            ForEach(shown, id: \.index) { e in row(e, byPort[e.port]) }
        }.card(running.isEmpty ? nil : Theme.disk, fill: true)
    }

    @ViewBuilder private func row(_ e: PortRegistry.Entry, _ p: Proc?) -> some View {
        let mine = p.map { p in e.projects.isEmpty || e.projects.contains { n in (p.projectRoot ?? "").lowercased().split(separator: "/").contains(Substring(n.lowercased())) } || p.projectRoot == nil } ?? false
        HStack(spacing: 8) {
            Dot(tone: p == nil ? .neutral : mine ? .good : .critical)
            Text(verbatim: ":\(e.port)").monospacedDigit().frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.projects.isEmpty ? e.service : "\(e.owner) · \(e.service)").lineLimit(1)
                if let p { Text(mine ? "\(p.label) · PID \(p.pid) · up \(Format.uptime(p.key))" : "Taken by \(p.label)\(p.project.map { " in \($0)" } ?? "")").font(.caption).foregroundStyle(mine ? .secondary : Color(nsColor: Theme.critical)).lineLimit(1) }
            }
            Spacer()
            if let r = checks.last["port:\(e.port)"] { Text(r).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            if let p {
                IconButton(checks.isWatched(e.port) ? "waveform.path.ecg.rectangle.fill" : "waveform.path.ecg.rectangle",
                           checks.isWatched(e.port) ? "Stop timing responses" : "Time a response every 30 seconds (see History)", tint: checks.isWatched(e.port) ? Theme.network : nil) { checks.toggle(e.port) }
                // Same slots on every row so the icons line up; services have no web page.
                IconButton("safari", "Open in browser") { NSWorkspace.shared.open(URL(string: "http://localhost:\(e.port)")!) }.disabled(DevServer.isService(p)).opacity(DevServer.isService(p) ? 0.25 : 1)
                IconButton("text.alignleft", "Logs") { model.showLogs("\(e.owner) :\(e.port)", proc: p, root: p.projectRoot) }
                IconButton("info.circle", "Inspect") { model.inspect(p.key) }
            }
        }.font(.callout)
    }
}

struct RegistryCheckView: View {
    let registry: PortRegistry, procs: [Proc]
    @State private var issues: [RegistryIssue] = []
    var body: some View {
        Block(title: "Registry check", count: issues.count) {
            // The file's own "Next free" line wins; otherwise the lowest unused port in each range.
            let next: [(String, UInt16)] = registry.declaredNext.isEmpty ? registry.ranges.compactMap { r in registry.nextFree(r).map { (r.use, $0) } } : registry.declaredNext.map { ($0.label, $0.port) }
            HStack(spacing: Metrics.gap) {
                ForEach(next, id: \.1) { label, n in
                    let taken = registry.entries[n] != nil || procs.contains { $0.listeners.contains { $0.port == n } }
                    Button { Format.copy(String(n)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Next free \(String(n))").font(.callout.weight(.medium)).monospacedDigit()
                            Text(taken ? "\(label) · already in use, update the file" : label).font(.caption).foregroundStyle(taken ? Color(nsColor: Theme.critical) : .secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain).help("Copy \(n)").card()
                }
            }
            if issues.isEmpty { InfoRow(tone: .good, symbol: "checkmark.circle", title: "The registry matches what is running.").card() }
            else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(issues) { i in
                        Notice(symbol: i.kind == .unregistered ? "tag" : i.kind == .shared ? "square.on.square" : "folder.badge.questionmark",
                               tone: i.kind == .shared ? .warning : .neutral, title: i.title, text: i.text) {
                            if let row = i.row { Button("Copy Row") { Format.copy(row) }.help(row) }
                        }
                    }
                }.card()
            }
        }
        .task(id: procs.count) { let r = registry, p = procs; issues = await Task.detached { RegistryCheck.run(r, procs: p) }.value.filter { !Demo.on || $0.kind != .missingProject } /* demo folders don't exist */ }
    }
}

// MARK: Databases

struct DatabasesScreen: View {
    let model: Model
    @State private var servers: [DBServer] = []
    @State private var info: [String: DBInfo] = [:]
    @State private var usage: [ProjectDB] = []
    @State private var loaded = false
    @State private var busy: Set<String> = []
    @State private var problem: String?
    var body: some View {
        Group {
            if !loaded { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if servers.isEmpty {
                Empty(title: "No database servers", icon: "cylinder.split.1x2", text: DBngin.installed ? "DBngin has no servers yet." : "PostgreSQL, MySQL and Redis servers appear here when they run. DBngin servers can be started from here.")
            } else {
                Screen {
                    if let problem { Notice(symbol: "exclamationmark.triangle", tone: .critical, title: "DBngin reported a problem", text: problem).card(Theme.critical) }
                    ScreenNote("\(servers.filter(\.running).count) of \(servers.count) running\(DBngin.installed ? " · managed by DBngin" : "") · project links come from DB_* settings in each project's .env")
                    CardGrid(count: servers.count, minimum: 400) {
                        ForEach(servers) { card($0) }
                    }
                }
            }
        }
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(15)) } }
    }

    private func load() async {
        if Demo.on { servers = Demo.databases.map(\.0); info = Dictionary(uniqueKeysWithValues: Demo.databases.map { ($0.0.id, $0.1) }); usage = Demo.projectDBs; loaded = true; return }
        let procs = model.live.snapshot?.procs ?? [], scope = model.registry?.scope ?? NSHomeDirectory() + "/dev"
        let r = await Task.detached { () -> ([DBServer], [String: DBInfo], [ProjectDB]) in
            var list = DBngin.servers() ?? []
            let names = ["postgres": "PostgreSQL", "mysqld": "MySQL", "mariadbd": "MariaDB", "redis-server": "Redis", "mongod": "MongoDB"]
            for p in procs where names[p.name] != nil && !p.listeners.isEmpty {
                let port = p.listeners.map(\.port).min()!
                if let i = list.firstIndex(where: { $0.port == port }) { list[i].running = true; continue }
                let bin = ((p.path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                list.append(DBServer(id: "pid:\(p.pid)", name: names[p.name]!, type: names[p.name]!, version: "", port: port, running: true, managed: false, binaries: bin))
            }
            var info: [String: DBInfo] = [:]
            for s in list where s.running { info[s.id] = DBProbe.info(s) }
            return (list.sorted { ($0.running ? 0 : 1, $0.port) < ($1.running ? 0 : 1, $1.port) }, info, ProjectDB.scan(scope))
        }.value
        servers = r.0; info = r.1; usage = r.2; loaded = true
    }

    @ViewBuilder private func card(_ s: DBServer) -> some View {
        let i = info[s.id], users = usage.filter { $0.engine == s.engine || ($0.engine == "mysql" && s.engine == "mariadb") }.filter { $0.port == s.port }
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: s.type, detail: "\(s.version) · :\(String(s.port))") {
                Pill(busy.contains(s.id) ? "Working…" : s.running ? "Running" : "Stopped", busy.contains(s.id) ? .info : s.running ? .good : .neutral)
            }
            if s.managed { Text(s.name).font(.caption).foregroundStyle(.secondary) }
            if let i {
                HStack(spacing: 18) {
                    if let c = i.connections { KeyValue("Connections", "\(c)") }
                    if !i.databases.isEmpty { KeyValue("Databases", "\(i.databases.count)") }
                    if let m = i.memory { KeyValue("Memory", Format.memory(m)) }
                    let total = i.databases.compactMap(\.bytes).reduce(0, +)
                    if total > 0 { KeyValue("Size", Format.memory(total)) }
                }
                if let p = i.problem { Text(p).font(.caption).foregroundStyle(.secondary) }
                if !i.databases.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(i.databases.prefix(10)) { d in
                            HStack {
                                Text(d.name).lineLimit(1)
                                let who = users.filter { $0.database == d.name }.map(\.project)
                                if !who.isEmpty { Text(who.joined(separator: ", ")).font(.caption).foregroundStyle(Color(nsColor: Theme.cpu)).lineLimit(1) }
                                Spacer()
                                if let b = d.bytes { Text(Format.memory(b)).monospacedDigit().foregroundStyle(.secondary) }
                            }.font(.callout)
                        }
                        if i.databases.count > 10 { Text("and \(i.databases.count - 10) more").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            if !users.isEmpty { Text("Used by " + Set(users.map(\.project)).sorted().joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            CardActions {
                if let u = tablePlus(s), s.running { IconButton("tablecells", "Open in TablePlus") { NSWorkspace.shared.open(u) } }
                if s.managed { IconButton("text.alignleft", "Logs") { model.showLogs(s.name, extra: logs(s)) } }
            } trailing: {
                if s.managed {
                    if s.running { Button("Stop…") { stop(s, users) }.secondaryAction() } else { Button("Start") { perform(s, start: true) }.primaryAction() }
                }
            }.disabled(busy.contains(s.id))
        }.card(s.running ? Theme.disk : nil, fill: true)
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
        let folder = s.engine == "postgresql" ? "postgresql" : s.engine
        let d = NSHomeDirectory() + "/Library/Application Support/com.tinyapp.DBngin/Engines/\(folder)/\(s.id)"
        return ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".log") || $0.hasSuffix(".err") }
            .sorted { LogFinderDates.modified(d + "/" + $0) > LogFinderDates.modified(d + "/" + $1) }.map { LogSource(name: $0, path: d + "/" + $0) }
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
            let err = await Task.detached { start ? DBngin.start(s.id) : DBngin.stop(s.id) }.value
            busy.remove(s.id)
            if let err { problem = "\(s.type): \(err)" }
            await load(); model.tick(full: true)
        }
    }
}

enum LogFinderDates { static func modified(_ p: String) -> Date { ((try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date) ?? .distantPast } }

// MARK: Herd sites

struct SitesScreen: View {
    let model: Model
    @State private var sites: [HerdSite] = []
    @State private var php: String?
    var body: some View {
        let q = model.query.lowercased(), list = sites.filter { q.isEmpty || $0.name.contains(q) || $0.path.lowercased().contains(q) }
        let running = model.live.snapshot?.procs.contains { $0.name == "Herd" } ?? false
        Screen {
            ScreenBar {
                InfoRow(tone: running ? .good : .neutral, symbol: running ? "checkmark.circle" : "pause.circle",
                        title: (running ? "Herd is running" : "Herd isn't running") + (php.map { " · default PHP \($0)" } ?? "") + " · \(sites.count) site\(sites.count == 1 ? "" : "s")")
                    .fixedSize()
            } trailing: {
                Button("Herd Logs") { model.showLogs("Herd", extra: Herd.logs) }.secondaryAction()
                if let h = Integrations.others.first(where: { $0.name == "Herd" }) { Button("Open Herd") { Integrations.launch(h) }.secondaryAction() }
            }
            if list.isEmpty { Empty(title: "No sites", icon: "globe", text: "Link a folder with `herd link` or park one with `herd park` and it appears here.").frame(height: 220) }
            CardGrid(count: list.count, minimum: 380) {
                ForEach(list) { s in
                    VStack(alignment: .leading, spacing: Metrics.inner) {
                        CardHeader(title: "\(s.name).\(s.tld)") { Pill("PHP \(s.php ?? php ?? "default")", s.php == nil ? .neutral : .info) }
                        InfoRow(tone: s.secure ? .good : .neutral, symbol: s.secure ? "lock.fill" : "lock.open",
                                title: (s.path as NSString).abbreviatingWithTildeInPath, value: (s.secure ? "HTTPS" : "HTTP") + (s.linked ? " · linked" : " · parked"))
                        CardActions {
                            FolderButtons(folder: s.path)
                            IconButton("text.alignleft", "Logs") { model.showLogs("\(s.name).\(s.tld)", root: s.path, extra: Herd.logs) }
                        } trailing: {
                            if !s.secure { Button("Copy Secure Command") { Format.copy("herd secure \(s.name)") }.secondaryAction().help("herd secure \(s.name)") }
                            if let u = s.url { Button("Open") { NSWorkspace.shared.open(u) }.primaryAction() }
                        }
                    }.card(nil, fill: true)
                }
            }
        }
        .task {
            if Demo.on { sites = Demo.sites; php = "8.4"; return }
            let r = await Task.detached { (Herd.sites(), Herd.defaultPHP()) }.value; sites = r.0; php = r.1
        }
    }
}

// MARK: Network

struct NetworkScreen: View {
    let model: Model
    @ObservedObject var store: NetStore
    @State private var selected: Int32?
    @State private var peers: [(host: String, port: UInt16)] = []
    var body: some View {
        let byPid = Dictionary((model.live.snapshot?.procs ?? []).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let q = model.query.lowercased()
        let rows = store.rates.filter { $0.down + $0.up > 0 || $0.totalIn + $0.totalOut > 1_000_000 }
            .filter { q.isEmpty || $0.name.lowercased().contains(q) || (byPid[$0.pid]?.project ?? "").lowercased().contains(q) }.prefix(40)
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: Metrics.inner) {
                ScreenNote(store.rates.isEmpty ? "Measuring…" : "Traffic per process, refreshed every 2 seconds while this screen is open")
                    .padding(.horizontal, Metrics.page).padding(.top, Metrics.page)
                Table(Array(rows), selection: $selected) {
                    TableColumn("Process") { r in
                        HStack(spacing: 8) {
                            Image(nsImage: byPid[r.pid].map(Icons.icon) ?? Icons.symbol("gearshape")).frame(width: Metrics.icon, height: Metrics.icon)
                            Text(byPid[r.pid]?.label ?? r.name).lineLimit(1)
                        }
                    }.width(min: 160, ideal: 260)
                    TableColumn("Project") { r in Text(byPid[r.pid]?.project ?? "").foregroundStyle(.secondary) }.width(min: 90, ideal: 160)
                    TableColumn("Down") { r in Text(Format.rate(r.down)).monospacedDigit().foregroundStyle(r.down >= 1000 ? Color(nsColor: Theme.network) : .secondary).frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 70, ideal: 90)
                    TableColumn("Up") { r in Text(Format.rate(r.up)).monospacedDigit().foregroundStyle(r.up >= 1000 ? Color(nsColor: Theme.network2) : .secondary).frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 70, ideal: 90)
                    TableColumn("Received") { r in Text(Format.traffic(r.totalIn)).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 70, ideal: 90)
                    TableColumn("Sent") { r in Text(Format.traffic(r.totalOut)).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 70, ideal: 90)
                }
                // Same look as the process tables: inset rows, no stripes.
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .scrollContentBackground(.hidden)
            }
            if let pid = selected {
                Divider()
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top) {
                        InspectorHeader(icon: byPid[pid].map(Icons.icon), title: byPid[pid]?.label ?? "PID \(pid)", subtitle: "PID \(pid)\(byPid[pid]?.project.map { " · \($0)" } ?? "")")
                        Spacer()
                        IconButton("xmark", "Close") { selected = nil }
                    }
                    InspectorSection(title: "Connected to") {
                        if peers.isEmpty { Text("No outside connections right now.").font(.callout).foregroundStyle(.secondary) }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(peers.enumerated()), id: \.offset) { _, p in InfoRow(title: p.host, value: ":\(p.port)").textSelection(.enabled) }
                            }
                        }
                    }
                    if let p = byPid[pid] { Button("Inspect Process") { model.inspect(p.key) }.controlSize(.small).secondaryAction() }
                }.padding(Metrics.page).frame(width: 340)
                .task(id: pid) {
                    while !Task.isCancelled {
                        let list = await Task.detached { Remote.peers(pid: pid).map { (Remote.name($0.0), $0.1) } }.value
                        var seen = Set<String>()
                        peers = list.filter { seen.insert("\($0.0):\($0.1)").inserted }.map { (host: $0.0, port: $0.1) }.sorted { $0.host < $1.host }
                        try? await Task.sleep(for: .seconds(4))
                    }
                }
            }
        }
        .onAppear { store.begin() }.onDisappear { store.end() }
    }
}

// MARK: Homebrew services

struct BrewScreen: View {
    let model: Model
    @ObservedObject var live: Live
    @State private var services: [BrewService] = []
    @State private var loaded = false
    @State private var busy: Set<String> = []
    @State private var problem: String?
    var body: some View {
        let q = model.query.lowercased()
        let list = services.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        Group {
            if !loaded { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if services.isEmpty { Empty(title: "No Homebrew services", icon: "mug", text: "Formulas with a service, such as postgresql, redis or nginx, appear here once installed.") }
            else if list.isEmpty { Empty(title: "No matches", icon: "mug", text: "No Homebrew service matches this search.") }
            else {
                Screen {
                    if let problem { Notice(symbol: "exclamationmark.triangle", tone: .critical, title: "Homebrew reported a problem", text: problem).card(Theme.critical) }
                    ScreenNote("\(services.filter(\.running).count) of \(services.count) running · from brew services")
                    CardGrid(count: list.count, minimum: 360) {
                        ForEach(list) { card($0) }
                    }
                }
            }
        }
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(15)) } }
    }

    private func load() async {
        if Demo.on { if !loaded { services = Demo.brew; loaded = true }; return }
        let r = await Task.detached { Brew.services() }.value
        if let r { services = r } else if services.isEmpty { problem = "brew services could not be listed." }
        loaded = true
    }

    @ViewBuilder private func card(_ s: BrewService) -> some View {
        let procs = live.snapshot?.procs ?? []
        let root = s.pid.flatMap { pid in procs.first { $0.pid == pid } }
        let tree = root.map { ProcTree.subtree(of: $0.key, in: procs) } ?? []
        let ports = Set(tree.flatMap(\.listeners).map(\.port)).sorted()
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: s.name, detail: ports.isEmpty ? nil : ports.map { ":\($0)" }.joined(separator: " ")) {
                Pill(busy.contains(s.id) ? "Working…" : status(s), busy.contains(s.id) ? .info : s.running ? .good : s.failed ? .critical : .neutral)
            }
            if let root {
                HStack(spacing: 18) {
                    KeyValue("CPU", Format.cpu(tree.reduce(0) { $0 + ($1.cpu ?? 0) }))
                    KeyValue("Memory", Format.memory(tree.reduce(0) { $0 + ($1.memory ?? 0) }))
                    KeyValue("Up", Format.uptime(root.key))
                    if tree.count > 1 { KeyValue("Processes", "\(tree.count)") }
                }
            }
            if let c = s.command { Text(c).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            if s.asRoot { Text("Started with sudo, so it can only be changed with sudo brew services in Terminal.").font(.caption).foregroundStyle(.secondary) }
            CardActions {
                let logs = logSources(s)
                if !logs.isEmpty { IconButton("text.alignleft", "Logs") { model.showLogs(s.name, extra: logs) } }
                if let root { IconButton("info.circle", "Inspect") { model.inspect(root.key) } }
            } trailing: {
                if s.running {
                    Button("Restart") { perform(s, .restart) }.secondaryAction()
                    Button("Stop…") { stop(s, ports) }.secondaryAction()
                } else { Button("Start") { perform(s, .start) }.primaryAction() }
            }.disabled(busy.contains(s.id) || s.asRoot)
        }.card(s.running ? Theme.disk : s.failed ? Theme.critical : nil, fill: true)
    }
    private func status(_ s: BrewService) -> String {
        if s.running { return "Running" }
        switch s.status {
        case "error": return s.exitCode.map { "Failed, exit \($0)" } ?? "Failed"
        case "none": return "Not started"
        case "stopped": return "Stopped"
        case "scheduled": return "Scheduled"
        default: return s.status.capitalized
        }
    }
    private func logSources(_ s: BrewService) -> [LogSource] {
        Array(Set([s.log, s.errorLog].compactMap { $0 })).sorted().filter { Demo.on || FileManager.default.fileExists(atPath: $0) }
            .map { LogSource(name: ($0 as NSString).lastPathComponent, path: $0) }
    }
    private func stop(_ s: BrewService, _ ports: [UInt16]) {
        let a = NSAlert(); a.messageText = "Stop \(s.name)?"
        a.informativeText = (ports.isEmpty ? "" : "It listens on \(ports.map { ":\($0)" }.joined(separator: " ")); apps using it will lose their connection. ")
            + "brew services stop also keeps it from starting at login."
        a.addButton(withTitle: "Stop"); a.addButton(withTitle: "Cancel")
        if model.ask(a) { perform(s, .stop) }
    }
    private func perform(_ s: BrewService, _ action: Brew.Action) {
        if Demo.on { problem = "Demo mode: services can't be changed."; return }
        busy.insert(s.id); problem = nil
        Task {
            let err = await Task.detached { Brew.perform(action, s.name) }.value
            busy.remove(s.id)
            if let err { problem = "\(s.name): \(err)" }
            await load(); model.tick(full: true)
        }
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
                                IconButton("eject", "Unload \(m.name) to free its memory") { unload(m) }.buttonStyle(.borderless).disabled(busy.contains(m.id))
                            }.font(.callout)
                        }
                        if let problem { Text(problem).font(.caption).foregroundStyle(Color(nsColor: Theme.critical)) }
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
