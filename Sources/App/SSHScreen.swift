import AppKit
import Engine
import SwiftUI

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
    @ObservedObject private var links = ServerLinks.shared
    @State private var open: String?
    @State private var forwarding: Forwarding?
    @State private var adding: NewServer?
    @State private var everyKnown = false
    @AppStorage(SSHStore.hiddenKey) private var hidden = ""
    struct Forwarding: Identifiable { let host: SSHHost; var port: UInt16?; var id: String { host.alias } }

    var body: some View {
        let procs = model.live.snapshot?.procs ?? []
        let tunnels = openTunnels(procs), parts = tunnelParts
        let gone = Set(hidden.split(separator: "\n").map(String.init)), known = store.known.filter { !gone.contains($0.id) }
        Screen {
            summary(tunnels, known: known.count)
            servers(tunnels, known: known.count)
            if !tunnels.isEmpty || !parts.isEmpty { tunnelsCard(tunnels, parts: parts, procs: procs) }
            if !known.isEmpty { before(known) }
            if !store.keys.isEmpty { SSHKeysCard(model: model) }
        }
        .onAppear { store.load(); request() }
        .onChange(of: model.serverRequest) { request() }
        .onChange(of: store.loaded) { if UserDefaults.standard.bool(forKey: "demoOpenServer"), open == nil, let h = store.hosts.first { show(h) } }
        .sheet(item: $forwarding) { f in ForwardSheet(host: f.host, want: f.port, inProject: links.projects(on: f.host.alias).first, model: model, stacks: stacks) }
        .sheet(item: $adding) { n in AddServerSheet(new: n) { h in open = h.alias } }
    }
    /// A project's page asks for its server.
    private func request() {
        guard let want = model.serverRequest else { return }
        model.serverRequest = nil; open = want
        Task { if let h = store.host(want) { await store.look(h, again: false) } }
    }
    private func show(_ h: SSHHost) {
        withAnimation(Motion.content) { open = open == h.alias ? nil : h.alias }
        if open != nil { Task { await store.look(h, again: false) } }
    }

    private func summary(_ tunnels: [OpenTunnel], known: Int) -> some View {
        let answering = store.hosts.filter { store.reach[$0.alias]?.time != nil }.count
        let bad = store.hosts.filter { store.trouble[$0.alias] != nil || store.health[$0.alias]?.findings.isEmpty == false }.count
        let seen = store.hosts.filter { store.trouble[$0.alias] != nil || store.health[$0.alias] != nil }.count
        return HStack(spacing: 0) {
            SummaryFigure(icon: "server.rack", title: "Servers", value: "\(store.hosts.count)", known == 0 ? "saved" : "saved · \(known) more used before", Theme.network)
            SummaryFigure(icon: "bolt.horizontal", title: "Answering", value: store.reach.isEmpty && !store.hosts.isEmpty ? "…" : "\(answering)", store.hosts.isEmpty ? "nothing to check" : "of \(store.hosts.count)", Theme.cpu)
            SummaryFigure(icon: "stethoscope", title: "To look at", value: seen == 0 ? "–" : "\(bad)", seen == 0 ? "not checked yet" : bad == 0 ? "all healthy" : bad == 1 ? "server" : "servers", bad > 0 ? Tone.warning.color : Theme.memory)
            SummaryFigure(icon: "arrow.left.arrow.right", title: "Tunnels", value: "\(tunnels.count)", tunnels.isEmpty ? "none open" : "open now", Theme.disk)
        }.card()
    }

    private func servers(_ tunnels: [OpenTunnel], known: Int) -> some View {
        SectionCard(title: "Servers", detail: store.hosts.isEmpty ? nil : "\(store.hosts.count)") {
            HStack(spacing: 8) {
                if !store.hosts.isEmpty {
                    ActionButton(store.checking ? "Checking…" : "Check All", symbol: "stethoscope") { Task { await store.checkAll() } }.disabled(store.checking)
                        .help("Signs in to each with your own ssh setup and reads how it is doing. Nothing on them is changed.")
                }
                ActionButton("Add Server", symbol: "plus") { adding = NewServer() }
                MoreMenu { Button("Open ~/.ssh/config") { SSHOpen.config() } }
            }.controlSize(.small)
        } content: {
            if store.hosts.isEmpty {
                HStack(spacing: 12) {
                    Text(known > 0 ? "Save the servers you use below under a name, and see how each is doing." : "Add a server to see how it's doing, connect in one click and reach its database from this Mac.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.hosts) { h in
                        let last = h.id == store.hosts.last?.id, on = open == h.alias
                        row(h, open: on, last: last || on)
                        if on {
                            ServerDetail(host: h, model: model, forward: { forwarding = Forwarding(host: h, port: $0) })
                                .padding(.horizontal, Metrics.cardPadding).padding(.leading, 34).padding(.bottom, Metrics.cardPadding).padding(.top, 4)
                            if !last { RowDivider() }
                        }
                    }
                }
            }
        }
    }
    private func row(_ h: SSHHost, open on: Bool, last: Bool) -> some View {
        HoverRow(selected: on, last: last, action: { show(h) }) {
            Image(systemName: "server.rack").foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(h.alias).fontWeight(.medium)
                Text(h.summary + (h.jump.map { " · through \($0)" } ?? "")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            ForEach(links.projects(on: h.alias).prefix(3), id: \.self) { r in Chip("folder", (r as NSString).lastPathComponent, .neutral, help: "Deployed here") }
            Spacer(minLength: 8)
            if store.asking.contains(h.alias) { ProgressView().controlSize(.small) }
            else if let w = store.word(h) { StatusTag(w.text, w.tone).help(w.help) }
            HStack(spacing: 6) {
                SquareIconButton("terminal", "Connect in \(Integrations.terminal?.name ?? "Terminal")") { SSHOpen.connect(h) }
                MoreMenu {
                    Button("Forward a Port…") { forwarding = Forwarding(host: h) }
                    Button("Follow Its System Log") { SSHOpen.systemLog(h) }
                    Divider()
                    Button("Copy SSH Command") { Format.copy("ssh \(h.alias)") }
                    Button("Copy Address") { Format.copy(h.address) }
                    Divider()
                    Button("Show in SSH Config") { SSHOpen.config(h.file) }
                }
            }.controlSize(.small)
            Image(systemName: on ? "chevron.down" : "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).frame(width: 12)
        }.help(on ? "" : "Shows how it's doing")
    }

    /// Servers this Mac has connected to that have no name yet.
    private func before(_ known: [KnownServer]) -> some View {
        let shown = everyKnown ? known : Array(known.prefix(5))
        return SectionCard("Used before", detail: "\(known.count)") {
            VStack(spacing: 0) {
                ForEach(shown) { k in
                    HoverRow(last: k.id == shown.last?.id && known.count <= 5) {
                        Image(systemName: k.local ? "house" : "globe").foregroundStyle(.secondary).frame(width: 22).help(k.local ? "On your own network" : "On the internet")
                        Text(k.id).font(.body.monospaced()).lineLimit(1).textSelection(.enabled)
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            ActionButton("Save", symbol: "plus") { adding = NewServer(address: k.address, port: k.port) }.help("Give it a name, to see how it's doing and connect in one click")
                            MoreMenu {
                                Button("Copy Address") { Format.copy(k.address) }
                                Button("Hide") { hidden += (hidden.isEmpty ? "" : "\n") + k.id }
                            }
                        }.controlSize(.small)
                    }
                }
                if known.count > 5 { ShowAllButton(count: known.count, expanded: everyKnown) { everyKnown.toggle() } }
            }
        }
    }

    private func tunnelsCard(_ tunnels: [OpenTunnel], parts: [(Stack, StackPart)], procs: [Proc]) -> some View {
        // Tunnels saved in projects show even while stopped, so they can be started from here.
        let stopped = parts.filter { s, p in !tunnels.contains { $0.part?.name == p.name && $0.stack?.root == s.root } }
        return SectionCard(title: "Tunnels", detail: tunnels.isEmpty ? nil : "\(tunnels.count) open") {
            EmptyView()
        } content: {
            if !tunnels.isEmpty || !stopped.isEmpty {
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
}
