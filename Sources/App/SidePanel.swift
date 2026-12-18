import AppKit
import Engine
import SwiftUI

/// What the details panel shows beside a screen: a process, and the port when it was opened as a server, so the panel
/// can follow the server to its new process after a restart.
struct Peek: Equatable {
    var key: ProcKey
    var port: UInt16?
    let name: String, root: String?
}

extension EnvironmentValues {
    /// The process in the details panel, so its row stays highlighted.
    @Entry var peeked: Peek?
}

extension View {
    /// What's inside this view draws itself for a window narrower by `width`, the room the details panel takes.
    func narrowed(by width: CGFloat) -> some View {
        transformEnvironment(\.windowSize) { if $0.width > 0 { $0.width = max(1, $0.width - width) } }
    }
}

extension Model {
    /// Shows a process's details in a panel beside the current screen; again for the same one closes it. On Processes,
    /// which has its own inspector, the process is found in the list instead.
    func inspect(_ key: ProcKey, port: UInt16? = nil) {
        if section.isTable { return showInProcesses(key) }
        if let p = peek, p.key == key, p.port == port || port == nil { return closePeek() }
        let p = live.snapshot?.procs.first { $0.key == key }
        // Asked about a process that serves a port, the server is what matters.
        let serves = port ?? digests.digest.servers.first { $0.proc.key == key && !DevServer.isContainerHost($0.proc) }?.port
        peek = Peek(key: key, port: serves, name: p.map { $0.project ?? $0.label } ?? "This process", root: p?.projectRoot)
        select(key)
    }
    func closePeek() { guard peek != nil else { return }; peek = nil; select(nil) }

    /// One process in the full list, with the inspector open.
    func showInProcesses(_ key: ProcKey) { show(.processes, query: "pid:\(key.pid)"); inspector = true; select(key) }

    /// A server that restarted is a new process on the same port: the panel moves on to it.
    func followPeek() {
        guard let p = peek, let port = p.port, details.proc == nil,
              let s = digests.digest.servers.first(where: { $0.port == port && $0.proc.projectRoot == p.root && $0.proc.key != p.key }) else { return }
        peek?.key = s.proc.key; select(s.proc.key)
    }
}

/// The details panel: what the thing is, what you can do with it, how it is doing, and the process itself at the end.
struct SidePanel: View {
    let model: Model, peek: Peek
    @ObservedObject var store: DetailStore
    @ObservedObject var digests: DigestStore
    @ObservedObject var docker: DockerStore
    @ObservedObject var domains: DomainStore
    @ObservedObject var local: LocalDomainsStore
    @AppStorage("panelProcess") private var processOpen = false
    @State private var containerLogs: Container?
    @State private var shareRequest = false

    private var server: Server? { peek.port.flatMap { port in digests.digest.servers.first { $0.port == port && $0.proc.key == peek.key } } }

    /// The server's names: Devtop's own first, then those other proxies and the hosts file give it.
    private func names(_ port: UInt16) -> [(name: String, url: String)] {
        let own = !Module.domains.isOn ? [] : local.routes.filter { $0.enabled && !$0.domain.hasPrefix("*") && URL(string: $0.target)?.port == Int(port) }
            .map { (name: $0.domain, url: local.url($0)) }
        return own + domains.on(port).filter { d in !own.contains { $0.name == d.name } }.map { (name: $0.name, url: $0.url) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let p = store.proc {
                    if let s = server { serverDetails(s, p) } else { processDetails(p) }
                } else {
                    gone
                }
            }.padding(Metrics.page).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $containerLogs) { LogSheet(container: $0, store: docker) }
    }

    /// It ended while the panel was open.
    @ViewBuilder private var gone: some View {
        InspectorHeader(symbol: "stop.circle", title: peek.name, subtitle: peek.port.map { "Was on port \($0)" } ?? "PID \(peek.key.pid)")
        Notice(symbol: "stop.circle", tone: .neutral, title: "Stopped",
               text: peek.port == nil ? "This process is no longer running." : "Its details come back here if it starts again.") {
            if let root = peek.root { Button("Open Project") { model.openProject(root) } }
        }
    }

    // MARK: A server

    @ViewBuilder private func serverDetails(_ s: Server, _ p: Proc) -> some View {
        let container = docker.container(s), host = DevServer.isContainerHost(p)
        let f = Frameworks.of(p, container: container)
        let web = !DevServer.isService(p) || [80, 443, 8080].contains(s.port)
        let named = names(s.port), tunnel = digests.digest.tunnels.first { $0.port == s.port }
        let name = container?.name ?? (host ? docker.lastNames[s.port] : nil) ?? p.project ?? p.label
        InspectorHeader(icon: Icons.icon(p, side: 32, container: container), title: name,
                        subtitle: container.map { "Docker · \($0.image)" } ?? (host ? "Docker" : "\(f?.title ?? p.label) · up \(Format.uptime(p.key))"))
        // What you'd want to do with it, with its main action first.
        HStack(spacing: 6) {
            if web, let u = named.first.flatMap({ URL(string: $0.url) }) ?? s.url {
                ActionButton("Open", symbol: "safari", role: .primary) { NSWorkspace.shared.open(u) }
            } else if let u = Integrations.databaseURL(s) {
                ActionButton("TablePlus", symbol: "cylinder.split.1x2", role: .primary) { NSWorkspace.shared.open(u) }
            }
            if let container { ActionButton("Logs", symbol: "doc.text") { containerLogs = container } }
            else if !host { ActionButton("Logs", symbol: "doc.text") { model.showLogs(p.project.map { "\($0) :\(s.port)" } ?? p.label, proc: p, root: p.projectRoot) } }
            Spacer(minLength: 0)
            if let container { SquareIconButton("arrow.clockwise", "Restart \(container.name)…") { model.confirm(.restart, container) } }
            else if let (st, part) = model.stacks.part(of: p.key, procs: model.live.snapshot?.procs ?? []) {
                SquareIconButton("arrow.clockwise", "Restart \(part.name)") { model.stacks.restartRunning(st, part, model: model) }
            }
            if container != nil || !host { SquareIconButton("stop.fill", "Stop \(name)…", tone: .critical) { model.stopServer(s) } }
        }
        InspectorSection(title: "Address") {
            VStack(alignment: .leading, spacing: 8) {
                if web {
                    ForEach(named, id: \.name) { d in address(d.name, d.url) }
                    address("localhost:\(s.port)", s.url?.absoluteString ?? "http://localhost:\(s.port)")
                    if s.exposed, let ip = Integrations.lanAddress() {
                        address("\(ip):\(s.port)", "http://\(ip):\(s.port)", note: "Other devices on your network can open it here")
                    }
                } else {
                    address("localhost:\(s.port)", nil)
                }
                if let u = tunnel?.url { address(u.replacingOccurrences(of: "https://", with: ""), u, note: "Anyone on the internet can open it here", tone: .critical) }
                if web, container != nil || !host {
                    Button(tunnel?.url == nil ? "Share on a Public Link…" : "Add Another Public Link…") { shareRequest = true }.smallControls().secondaryAction()
                        .modifier(ShareFlow(port: s.port, what: "\(name) · :\(s.port)", shares: model.shares, request: $shareRequest))
                }
            }
        }
        if host {
            // Docker's own process is the whole virtual machine; only the container's figures mean anything here.
            if let c = container {
                FactGrid { Fact("CPU", Format.cpu(c.cpu)); Fact("Memory", Format.memory(c.memory)); Fact("Status", c.status); if let n = c.compose { Fact("Compose", n) } }
                if let folder = c.folder { FolderButtons(folder: folder) }
            } else { Text("Docker can't say which container this is right now.").font(.callout).foregroundStyle(.secondary) }
        } else {
            UsageGraphs(proc: p, detail: store.detail)
            if !s.workers.isEmpty {
                Text("\(Format.cpu(s.cpu)) · \(Format.memory(s.memory)) with its \(s.workers.count) \(s.workers.count == 1 ? "worker" : "workers")")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary).padding(.top, -8)
                    .help("This server answers with \(s.procs.count) processes on the same port. The graphs show the main one.")
            }
            around(p)
            process(p)
        }
    }

    private func address(_ text: String, _ url: String?, note: String = "", tone: Tone = .info) -> some View {
        HStack(spacing: 8) {
            if let url, let u = URL(string: url) {
                Link(destination: u) { Text(text).lineLimit(1).truncationMode(.middle).foregroundStyle(Color(nsColor: tone.color)) }.help(note.isEmpty ? "Open \(url)" : note)
            } else { Text(text).textSelection(.enabled) }
            Spacer(minLength: 0)
            IconButton("doc.on.doc", "Copy \(url ?? text)") { Format.copy(url ?? text) }
        }.font(.callout)
    }

    // MARK: Any other process

    @ViewBuilder private func processDetails(_ p: Proc) -> some View {
        let agent = digests.digest.agents.first { $0.proc.key == p.key }
        InspectorHeader(icon: Icons.icon(p, side: 32, framework: agent == nil), title: agent.map { $0.project ?? $0.tool } ?? p.label,
                        subtitle: "\(agent?.tool ?? p.project ?? p.name) · up \(Format.uptime(p.key))")
        ProcessNotices(proc: p)
        HStack(spacing: 6) {
            if agent == nil { ActionButton("Logs", symbol: "doc.text") { model.showLogs(p.label, proc: p, root: p.projectRoot) } }
            else if let root = agent?.projectRoot { ActionButton("Open Project", symbol: "folder", role: .primary) { model.openProject(root) } }
            Spacer(minLength: 0)
            SquareIconButton("stop.fill", "Stop it and what it started…", tone: .critical) { model.stopTree(p) }
        }
        UsageGraphs(proc: p, detail: store.detail)
        around(p)
        process(p)
    }

    /// Where it belongs: its project, what started it and what it started, each a click away.
    @ViewBuilder private func around(_ p: Proc) -> some View {
        let parent = store.ancestors.first.flatMap { $0.pid > 1 ? $0 : nil }
        let started = (model.live.snapshot?.procs ?? []).filter { $0.ppid == p.pid && $0.pid != p.pid }.sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }
        VStack(spacing: 0) {
            if let root = p.projectRoot {
                GlanceRow(symbol: "folder", title: "Project", value: (root as NSString).lastPathComponent, action: { model.openProject(root) })
                    .help("Open the project's page")
            }
            if let parent {
                if p.projectRoot != nil { RowDivider() }
                GlanceRow(symbol: "arrow.turn.left.up", title: "Started by", value: parent.label, action: { model.inspect(parent.key) }).help(parent.command)
            }
            ForEach(Array(started.prefix(4)), id: \.key) { c in
                if p.projectRoot != nil || parent != nil || c.key != started.first?.key { RowDivider() }
                GlanceRow(symbol: "arrow.turn.down.right", title: c.label, value: Format.memory(c.memory), action: { model.inspect(c.key) })
                    .help("Started by this process\n\(c.command)")
            }
            if started.count > 4 {
                Text("and \(started.count - 4) more it started").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
        }
    }

    /// The process behind it, folded away until it's wanted.
    @ViewBuilder private func process(_ p: Proc) -> some View {
        if p.cwd.count > 1 { FolderButtons(folder: p.projectRoot ?? p.cwd) }
        DisclosureGroup(isExpanded: $processOpen) {
            VStack(alignment: .leading, spacing: 16) { ProcessFacts(proc: p, store: store, startedBy: false) }.padding(.top, 10)
        } label: {
            Text("Process details").font(.subheadline.weight(.semibold)).contentShape(Rectangle()).onTapGesture { processOpen.toggle() }
        }
        Button("Show in Processes") { model.showInProcesses(p.key) }.smallControls().secondaryAction()
            .help("Find it in the full list of processes (PID \(p.pid))")
    }
}

// MARK: Parts shared with the inspector on Processes

struct ProcessNotices: View {
    let proc: Proc
    var body: some View {
        if proc.zombie { Notice(symbol: "exclamationmark.triangle", tone: .warning, title: "Exited", text: "Its parent has not collected it yet.") }
        else if proc.cpu == nil && proc.memory == nil { Notice(symbol: "lock", tone: .neutral, title: "Limited details", text: "Usage for other users' processes needs administrator access.") }
    }
}

/// CPU and memory over the last minutes.
struct UsageGraphs: View {
    let proc: Proc, detail: Detail?
    var body: some View {
        if let d = detail, d.memoryHistory.count > 1 {
            graph("CPU", Format.cpu(proc.cpu), d.cpuHistory, Color(nsColor: Theme.cpu))
            graph("Memory", Format.memory(proc.memory), d.memoryHistory, Color(nsColor: Theme.memory))
        }
    }
    private func graph(_ t: String, _ v: String, _ h: [Float], _ c: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(t).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }.font(.caption)
            Sparkline(values: h, color: c).frame(height: 40)
        }
    }
}

struct FactGrid<Rows: View>: View {
    @ViewBuilder var rows: Rows
    var body: some View { Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) { rows } }
}
struct Fact: View {
    let name: String, value: String
    init(_ name: String, _ value: String) { self.name = name; self.value = value }
    var body: some View {
        GridRow(alignment: .top) {
            Text(name).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.callout)
    }
}

/// Everything known about the process itself: figures, folder, command, ancestors, sockets and open files.
struct ProcessFacts: View {
    let proc: Proc
    @ObservedObject var store: DetailStore
    var startedBy = true
    var body: some View {
        let p = proc
        FactGrid {
            if !startedBy { Fact("PID", String(p.pid)) }
            Fact("Uptime", Format.uptime(p.key))
            Fact("User", Format.user(p.uid))
            if let x = p.diskRead, let w = p.diskWrite { Fact("Disk", "\(Format.rate(x)) read, \(Format.rate(w)) written") }
            if let t = store.detail?.threads { Fact("Threads", "\(t)") }
            if !p.listeners.isEmpty { Fact("Listening", p.listeners.map { "\($0.address):\($0.port)" }.joined(separator: "\n")) }
            if p.cwd.count > 1 { Fact("Folder", p.cwd) }
            if let env = RuntimeLabel.pythonEnvironment(path: p.path, command: p.command, cwd: p.cwd) { Fact("Python environment", env) }
        }
        block("Command", p.command.isEmpty ? [] : [p.command], copy: p.command)
        if startedBy { block("Started by", store.ancestors.map { "\($0.label) (\($0.pid))" }) }
        if let d = store.detail {
            list("Sockets", d.sockets)
            list("Open files", d.files)
        }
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
