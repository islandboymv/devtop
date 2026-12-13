import AppKit
import Engine
import SwiftUI

/// The servers in ~/.ssh/config, whether each answers, and tunnels to them.
@MainActor final class SSHStore: ObservableObject {
    static let shared = SSHStore()
    @Published private(set) var hosts: [SSHHost] = []
    /// Milliseconds to open a connection; nil = didn't answer. Absent = not checked yet.
    @Published private(set) var reach: [String: Double?] = [:]
    @Published private(set) var keys: [(name: String, path: String, comment: String)] = []
    @Published private(set) var checking = false

    func load() {
        if Demo.on { hosts = Self.demo; reach = ["web": 38, "staging": 112, "db-main": nil]; keys = [("id_ed25519", "", "me@laptop"), ("deploy", "", "deploy key")]; return }
        Task {
            let (h, k) = await Task.detached { (SSHConfig.hosts(), SSHConfig.publicKeys()) }.value
            hosts = h; keys = k
            await check()
        }
    }
    func check() async {
        guard !Demo.on, !checking else { return }
        checking = true
        await withTaskGroup(of: (String, Double?).self) { g in
            for h in hosts { g.addTask { (h.alias, SSHConfig.reach(h).map { $0 * 1000 }) } }
            for await (alias, ms) in g { reach[alias] = .some(ms) }
        }
        checking = false
    }

    static let demo: [SSHHost] = [
        SSHHost(alias: "web", hostName: "203.0.113.5", user: "deploy", forwards: [SSHForward(local: 5433, remotePort: 5432)]),
        SSHHost(alias: "staging", hostName: "staging.example.com", user: "forge"),
        SSHHost(alias: "db-main", hostName: "10.0.0.4", user: "admin", jump: "web"),
    ]
}

/// A tunnel that is open now: one Devtop runs as part of a project, or an ssh started elsewhere.
struct OpenTunnel: Identifiable {
    let host: String, forward: SSHForward
    let proc: Proc?
    let stack: Stack?, part: StackPart?
    var id: String { "\(host)|\(forward.local)|\(part?.name ?? "")" }
}

struct SSHScreen: View {
    let model: Model
    @ObservedObject var store = SSHStore.shared
    @ObservedObject var stacks: StackStore
    @State private var forwarding: SSHHost?

    var body: some View {
        let procs = model.live.snapshot?.procs ?? []
        let tunnels = openTunnels(procs)
        let parts = tunnelParts
        Screen {
            summary(tunnels, parts: parts)
            if store.hosts.isEmpty {
                SectionCard("Servers") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No servers in ~/.ssh/config yet. Add one there (Host, HostName, User) and it shows here, with whether it answers, one click into a terminal, and tunnels to its databases.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        ActionButton("Open ~/.ssh/config", symbol: "doc.text") { openConfig() }.controlSize(.small)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
                }
            } else {
                servers(tunnels)
            }
            tunnelsCard(tunnels, parts: parts, procs: procs)
            keysCard
        }
        .onAppear { store.load() }
        .sheet(item: $forwarding) { h in ForwardSheet(host: h, model: model, stacks: stacks) }
    }

    private func summary(_ tunnels: [OpenTunnel], parts: [(Stack, StackPart)]) -> some View {
        let answering = store.reach.values.compactMap { $0 }.count
        return HStack(spacing: 0) {
            SummaryFigure(icon: "server.rack", title: "Servers", value: "\(store.hosts.count)", "in ~/.ssh/config", Theme.network)
            SummaryFigure(icon: "bolt.horizontal", title: "Answering", value: store.reach.isEmpty ? "…" : "\(answering)",
                          store.hosts.isEmpty ? "nothing to check" : "of \(store.hosts.count) on their SSH port", Theme.cpu)
            SummaryFigure(icon: "arrow.left.arrow.right", title: "Tunnels", value: "\(tunnels.count)", tunnels.isEmpty ? "none open" : "open now", Theme.memory)
            SummaryFigure(icon: "folder", title: "In projects", value: "\(parts.count)", parts.isEmpty ? "start with a project" : "start with their project", Theme.disk)
        }.card()
    }

    private func servers(_ tunnels: [OpenTunnel]) -> some View {
        SectionCard(title: "Servers", detail: "\(store.hosts.count)") {
            ActionButton("Check Again", symbol: "arrow.clockwise") { Task { await store.check() } }.controlSize(.small).disabled(store.checking)
            MoreMenu { Button("Open ~/.ssh/config") { openConfig() } }
        } content: {
            VStack(spacing: 0) {
                ColumnHeader(columns: [.init(title: "Server"), .init(title: "Answers", width: 150), .init(title: "Tunnels", width: 200)], trailing: 120)
                ForEach(Array(store.hosts.enumerated()), id: \.element.id) { i, h in
                    HoverRow(last: i == store.hosts.count - 1) {
                        Image(systemName: "server.rack").foregroundStyle(.secondary).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.alias).fontWeight(.medium)
                            Text(h.summary + (h.jump.map { " · through \($0)" } ?? "")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        reachTag(h).frame(width: 150, alignment: .leading)
                        HStack(spacing: 4) {
                            let open = tunnels.filter { $0.host == h.alias }
                            ForEach(open.prefix(2)) { t in Chip("arrow.left.arrow.right", "\(t.forward.local)", .good, help: "\(t.forward.phrase), open") }
                            ForEach(h.forwards.filter { f in !open.contains { $0.forward.local == f.local } }.prefix(2), id: \.local) { f in
                                Chip("", "\(f.local)", .neutral, help: "In your SSH config: \(f.phrase), open while ssh \(h.alias) is connected")
                            }
                            if open.isEmpty && h.forwards.isEmpty { Text("None").foregroundStyle(.tertiary) }
                        }.font(.callout).frame(width: 200, alignment: .leading)
                        HStack(spacing: 6) {
                            ActionButton("Forward", symbol: "arrow.left.arrow.right") { forwarding = h }
                                .help("Reach one of its ports, such as its database, from this Mac")
                            SquareIconButton("terminal", "Connect in \(Integrations.terminal?.name ?? "Terminal")") { connect(h) }
                            MoreMenu {
                                Button("Copy SSH Command") { Format.copy("ssh \(h.alias)") }
                                Button("Copy Address") { Format.copy(h.address) }
                                Divider()
                                Button("Show in SSH Config") { openConfig(h.file) }
                            }
                        }.controlSize(.small).frame(width: 120, alignment: .trailing)
                    }
                }
            }
        }
    }

    @ViewBuilder private func reachTag(_ h: SSHHost) -> some View {
        if let jump = h.jump { Text("Through \(jump)").foregroundStyle(.secondary).help("Behind another server: only ssh itself can check it") }
        else if let r = store.reach[h.alias] {
            if let ms = r { StatusTag("\(Int(ms.rounded())) ms", .good) } else { StatusTag("No answer", .warning).help("Nothing answered on port \(h.port ?? 22) within 3 seconds") }
        } else { ProgressView().controlSize(.small) }
    }

    private func tunnelsCard(_ tunnels: [OpenTunnel], parts: [(Stack, StackPart)], procs: [Proc]) -> some View {
        // Tunnels saved in projects show even while stopped, so they can be started from here.
        let stopped = parts.filter { s, p in !tunnels.contains { $0.part?.name == p.name && $0.stack?.root == s.root } }
        return SectionCard(title: "Tunnels", detail: tunnels.isEmpty ? nil : "\(tunnels.count) open") {
            EmptyView()
        } content: {
            if tunnels.isEmpty && stopped.isEmpty {
                Text("A tunnel brings a port on a server to this Mac, so your tools reach a staging database as localhost:5433. Choose Forward on a server; saved in a project, it starts and stops with the project.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    let rows = tunnels.map { ($0, true) } + stopped.compactMap { s, p in SSHConfig.tunnel(in: p.command).map { (OpenTunnel(host: $0.host, forward: $0.forward, proc: nil, stack: s, part: p), false) } }
                    ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, r in
                        let (t, up) = r
                        HoverRow(last: i == rows.count - 1) {
                            Dot(tone: up ? .good : .neutral)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("localhost:\(String(t.forward.local)) → \(t.host)").fontWeight(.medium)
                                Text("\(t.forward.remoteHost):\(String(t.forward.remotePort)) on the server").font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if let s = t.stack { Chip("folder", s.name, .neutral, help: "Part \(t.part?.name ?? "") of \(s.name): starts and stops with it") }
                            else { Text("Started outside Devtop").font(.caption).foregroundStyle(.secondary) }
                            HStack(spacing: 6) {
                                if let s = t.stack, let p = t.part {
                                    if up { SquareIconButton("stop.fill", "Stop", tone: .critical) { stacks.stop(s, parts: [p], model: model) } }
                                    else { SquareIconButton("play.fill", "Start", tone: .good) { stacks.start(s, parts: [p], procs: procs) } }
                                    MoreMenu {
                                        Button("Show Logs") { model.showLogs("\(s.name) · \(p.name)", extra: [LogSource(name: "Output of \(p.name)", path: StackRunner.logPath(s.root, p.name))]) }
                                        Button("Copy Command") { Format.copy(p.command) }
                                        Button("Open Project") { model.openProject(s.root) }
                                    }
                                } else if let pr = t.proc {
                                    SquareIconButton("stop.fill", "Close this tunnel", tone: .critical) { model.stop([pr], what: "the tunnel to \(t.host)", force: false) }
                                }
                            }.controlSize(.small).frame(width: 70, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var keysCard: some View {
        SectionCard(title: "Keys", detail: store.keys.isEmpty ? nil : "\(store.keys.count)") {
            EmptyView()
        } content: {
            if store.keys.isEmpty {
                Text("No public keys in ~/.ssh. Make one in Terminal with ssh-keygen -t ed25519.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.keys.enumerated()), id: \.element.name) { i, k in
                        HoverRow(last: i == store.keys.count - 1) {
                            Image(systemName: "key").foregroundStyle(.secondary).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(k.name).fontWeight(.medium)
                                Text(k.comment).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            ActionButton("Copy Public Key", symbol: "doc.on.doc") {
                                if let t = try? String(contentsOfFile: k.path, encoding: .utf8) { Format.copy(t.trimmingCharacters(in: .whitespacesAndNewlines)) }
                            }
                            .controlSize(.small).help("For a server's authorized_keys or a Git host. Only the public half is read.")
                        }
                    }
                }
            }
        }
    }

    /// Tunnel parts saved in projects.
    private var tunnelParts: [(Stack, StackPart)] {
        stacks.stacks.flatMap { s in s.parts.filter { SSHConfig.tunnel(in: $0.command) != nil }.map { (s, $0) } }
    }
    private func openTunnels(_ procs: [Proc]) -> [OpenTunnel] {
        procs.compactMap { p in
            guard p.name == "ssh", let t = SSHConfig.tunnel(in: p.command) else { return nil }
            let owner = tunnelParts.first { s, part in
                if case .ours(let st) = stacks.state(part, s.root, procs: procs) { return ProcTree.subtree(of: st.key, in: procs).contains { $0.pid == p.pid } || st.pid == p.pid }
                return false
            }
            return OpenTunnel(host: t.host, forward: t.forward, proc: p, stack: owner?.0, part: owner?.1)
        }
        + (Demo.on ? [OpenTunnel(host: "web", forward: SSHForward(local: 5433, remotePort: 5432), proc: nil, stack: stacks.stacks.first, part: nil)] : [])
    }

    private func connect(_ h: SSHHost) {
        Integrations.run("ssh \(Shell.quote(h.alias))", in: Integrations.terminal, name: "ssh-\(h.alias)")
    }
    private func openConfig(_ file: String = SSHConfig.path) {
        if !FileManager.default.fileExists(atPath: file) {
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            FileManager.default.createFile(atPath: file, contents: Data(), attributes: [.posixPermissions: 0o600])
        }
        if let e = Integrations.editor { Integrations.open(file, in: e) } else { NSWorkspace.shared.open(URL(fileURLWithPath: file)) }
    }
}

/// Bringing one of a server's ports to this Mac, saved as a part of a project so it starts and stops with it.
struct ForwardSheet: View {
    let host: SSHHost
    let model: Model
    @ObservedObject var stacks: StackStore
    @Environment(\.dismiss) private var dismiss
    enum Kind: String, CaseIterable { case postgres = "PostgreSQL", mysql = "MySQL or MariaDB", redis = "Redis", other = "Another port" }
    @State private var kind = Kind.postgres
    @State private var remoteHost = "localhost"
    @State private var remotePort = "5432"
    @State private var localPort = ""
    @State private var project = ""
    @State private var startNow = true

    var body: some View {
        let f = forward
        SheetFrame(title: "Forward a Port from \(host.alias)", symbol: "arrow.left.arrow.right",
                   subtitle: "Reach a port on \(host.alias), or on a machine it can see, as a port on this Mac. ssh keeps it open and reconnects with the project.") {
            Form {
                LabeledContent("Service") {
                    MenuPicker(options: Kind.allCases, selection: Binding(get: { kind }, set: { kind = $0; preset() })) { $0.rawValue }.fixedSize()
                }
                TextField("On the server", text: $remoteHost, prompt: Text("localhost"))
                    .help("localhost is the server itself; a name or address reaches a database behind it, such as an RDS endpoint")
                TextField("Its port", text: $remotePort)
                TextField("Port on this Mac", text: $localPort)
                    .help("Free now, and not in your port registry or used by another project")
                LabeledContent("Part of") {
                    MenuPicker(options: [""] + stacks.stacks.map(\.root), selection: $project) { $0.isEmpty ? "Choose a project" : ($0 as NSString).lastPathComponent }.fixedSize()
                }
                Toggle("Start it now", isOn: $startNow)
                if let f {
                    LabeledContent("Then use") { Text(verbatim: "127.0.0.1:\(f.local)").font(.body.monospaced()).textSelection(.enabled) }
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).frame(height: 360)
        } footer: {
            Button("Copy Command") { if let f { Format.copy(SSHConfig.tunnelCommand(host: host.alias, f)) } }.secondaryAction().disabled(f == nil)
                .help("To run it yourself in a terminal instead")
            Spacer()
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Add to Project") { add() }.primaryAction().keyboardShortcut(.defaultAction).disabled(f == nil || project.isEmpty)
        }
        .frame(width: 560)
        .settingsPage()
        .onAppear { preset(); project = stacks.stacks.first?.root ?? "" }
    }

    private var forward: SSHForward? {
        guard let r = UInt16(remotePort), let l = UInt16(localPort), !remoteHost.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return SSHForward(local: l, remoteHost: remoteHost.trimmingCharacters(in: .whitespaces), remotePort: r)
    }

    /// The service's usual port on the server, and the first free one on this Mac from the range Devtop keeps for
    /// extra database ports (5433…, 3310…, 6382…), skipping the registry, saved projects and Devtop's own.
    private func preset() {
        let (remote, from): (UInt16, UInt16) = switch kind {
        case .postgres: (5432, 5433)
        case .mysql: (3306, 3310)
        case .redis: (6379, 6382)
        case .other: (UInt16(remotePort) ?? 8080, 8140)
        }
        remotePort = "\(remote)"
        let taken = model.takenPorts.union(SavedPorts.others(stacks.stacks, besides: "")).union(DevtopPorts.own)
        let free = (from...from + 200).first { !taken.contains($0) && model.registry?.owner($0) == nil } ?? from
        localPort = "\(free)"
    }

    private func add() {
        guard let f = forward, var stack = stacks.stacks.first(where: { $0.root == project }) else { return }
        var name = "tunnel-\(host.alias)"
        if stack.parts.contains(where: { $0.name == name }) { name += "-\(f.local)" }
        let part = StackPart(name: name, command: SSHConfig.tunnelCommand(host: host.alias, f), port: f.local)
        stack.parts.append(part)
        stacks.save(stack)
        if startNow { stacks.start(stack, parts: [part], procs: model.live.snapshot?.procs ?? []) }
        dismiss()
    }
}
