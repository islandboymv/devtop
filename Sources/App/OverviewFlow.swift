import Engine
import SwiftUI

/// The top of Overview: the path a request takes on this Mac. Each local address leads to the app that answers it,
/// and each app leads to the databases its .env points at. Lines carry moving dots while the app is busy.
struct FlowMap: View {
    let model: Model
    let digest: Digest
    @ObservedObject var domains: DomainStore
    @ObservedObject var traffic: TrafficStore
    /// The full map (Servers › Map): every app, localhost addresses for apps without a domain, and every database.
    var full = false
    /// One project's own map (its Traffic tab): its addresses, the app, and the data it uses.
    var only: String? = nil
    @State private var usage: [ProjectDB] = []
    /// Each running project's parts (portal-backend/, apps/web/…), so a monorepo shows one app per part.
    @State private var parts: [String: [ProjectPart]] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct App: Identifiable {
        let root: String, name: String
        var servers: [Server]
        var cpu: Double, memory: UInt64
        var working: Bool
        /// Set for one part of a project with several: its folder, and the databases its own .env names.
        var folder: String? = nil
        var databases: [ProjectDB]? = nil
        /// The addresses its settings point at, to link it to another app it calls.
        var calls: [ProjectPart.Call] = []
        var project: String { (root as NSString).lastPathComponent }
        /// The saved part it is, when the project is saved in Devtop (two parts can share a folder).
        var part: String? = nil
        var id: String { root + "|" + (folder ?? "") + "|" + (part ?? "") }
    }
    struct Address: Identifiable { let name: String, port: UInt16; var local = false; var url: URL? = nil; var id: String { name } }
    struct Service: Identifiable { let name: String, port: UInt16, server: Server; var id: UInt16 { port } }
    struct Edge: Hashable { let from: String, to: String, busy: Bool }


    @Environment(\.windowSize) private var windowSize
    /// Addresses and data narrow on a small window so the apps in the middle keep their names.
    private var sideColumn: CGFloat { only != nil || windowSize.width > 0 && windowSize.width < 1100 ? 140 : 210 } // a project's map sits in a narrower card
    /// Wide enough for the longest address (lock icon, name, arrow), within what the window leaves the apps.
    private func addressColumn(_ addresses: [Address]) -> CGFloat {
        let longest = addresses.map { ($0.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)]).width }.max() ?? 0
        let cap: CGFloat = windowSize.width > 0 && windowSize.width < 1100 ? 200 : 290
        return min(max(sideColumn, ceil(longest) + 82), cap)
    }

    var body: some View {
        let apps = split(Self.apps(digest).filter { only == nil || $0.root == only })
        let shown = full ? apps : Array(apps.prefix(6))
        let services = Self.services(digest)
        let addresses = addresses(shown)
        let used = full ? services : services.filter { s in shown.contains { a in links(a, s) } }
        let edges = edges(shown, addresses, used)
        SectionCard("Request flow", detail: only == nil ? summary(apps, addresses, used) : nil, link: full ? nil : "Full map", go: { model.showMap() }) {
            if apps.isEmpty {
                Text("Start a dev server and its path appears here: the address you open, the app that answers, the databases it uses.")
                    .foregroundStyle(.secondary).padding(Metrics.cardPadding)
            } else {
                HStack(alignment: .top, spacing: 40) {
                    column("Addresses", count: addresses.count) {
                        if addresses.isEmpty { hint("No local domains", "Add one in Domains") }
                        ForEach(addresses) { a in addressNode(a).anchorPreference(key: NodeAnchors.self, value: .bounds) { ["a:" + a.name: $0] } }
                    }
                    .frame(width: addressColumn(addresses))
                    column("Apps", count: apps.count) {
                        ForEach(groups(shown), id: \.first!.id) { g in
                            if g.count > 1 { projectGroup(g, all: shown) } else { appNode(g[0]).anchorPreference(key: NodeAnchors.self, value: .bounds) { ["p:" + g[0].id: $0] } }
                        }
                        if apps.count > shown.count {
                            Button("\(apps.count - shown.count) more on the full map") { model.showMap() }.linkAction().font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    column("Data", count: used.count) {
                        if used.isEmpty { hint("No databases in use", "Read from each project's .env") }
                        ForEach(used) { s in serviceNode(s, users: shown.filter { links($0, s) }.count).opacity(shown.contains { links($0, s) } ? 1 : 0.6).anchorPreference(key: NodeAnchors.self, value: .bounds) { ["s:\(s.port)": $0] } }
                    }
                    .frame(width: sideColumn)
                }
                .padding(Metrics.cardPadding)
                .overlayPreferenceValue(NodeAnchors.self) { anchors in
                    GeometryReader { g in
                        let lines = edges.compactMap { e -> (CGPoint, CGPoint, Bool)? in
                            guard let a = anchors[e.from], let b = anchors[e.to] else { return nil }
                            let ra = g[a], rb = g[b]
                            return (CGPoint(x: ra.maxX, y: ra.midY), CGPoint(x: rb.minX, y: rb.midY), e.busy)
                        }
                        FlowLines(lines: lines, animate: !reduceMotion)
                    }
                    .allowsHitTesting(false)
                }
                legend(shown, addresses, edges)
            }
        }
        .task(id: digest.projects.map(\.root)) { await loadUsage() }
    }

    /// Public links first (what the internet can reach), then local domains, then on the full map localhost for the rest.
    private func addresses(_ shown: [App]) -> [Address] {
        let links = PublicLinks.links(digest.tunnels, model.shares)
        var out: [Address] = []
        func add(_ a: Address) { if !out.contains(where: { $0.name == a.name }) { out.append(a) } }
        for a in shown {
            for p in Set(a.servers.map(\.port)).sorted() {
                for l in links where l.port == p && (l.url != nil || !l.ours) { // a share still resolving isn't reachable yet
                    let name: String = l.url?.host ?? "\(l.kind) · :\(p)"
                    add(Address(name: name, port: p, url: l.url ?? URL(string: "about:blank")))
                }
            }
        }
        for a in shown {
            for p in Set(a.servers.map(\.port)).sorted() {
                // Devtop's own domains directly too: the shared list only picks them up on its next refresh.
                let own = Module.domains.isOn ? model.localDomains.asLocalDomains.filter { $0.port == p } : []
                let named = domains.on(p) + own.filter { o in !domains.on(p).contains { $0.name == o.name } }
                for d in named { add(Address(name: d.name, port: p)) }
                if named.isEmpty && (full || only != nil) { add(Address(name: "localhost:\(p)", port: p, local: true)) }
            }
        }
        return out
    }

    // MARK: Columns and nodes

    private func column<C: View>(_ title: String, count: Int, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
                Text("\(count)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
            }
            .padding(.leading, 2)
            content()
        }
    }

    private func hint(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(detail).font(.caption).foregroundStyle(.tertiary)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color(nsColor: Theme.border), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private func node<C: View>(accent: Color, action: @escaping () -> Void, @ViewBuilder _ content: () -> C) -> some View {
        Button(action: action) {
            content().padding(.leading, 13).padding(.trailing, 10).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(alignment: .leading) { accent.frame(width: 3) }
            .background(Color.primary.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func addressNode(_ a: Address) -> some View {
        if let u = a.url {
            return AnyView(node(accent: Color(nsColor: Tone.critical.color), action: { if u.scheme == "https" { NSWorkspace.shared.open(u) } }) {
                HStack(spacing: 8) {
                    Image(systemName: "globe").font(.caption).frame(width: 16).foregroundStyle(Color(nsColor: Tone.critical.color))
                    Text(a.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    // On a narrow window the red globe and edge say it; the name keeps the room.
                    if sideColumn > 160 { Text("Public").font(.caption2.weight(.semibold)).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                }
            }
            .help("Reachable from the internet, forwarded to :\(a.port). Stop it in Servers › Public links."))
        }
        return AnyView(localAddressNode(a))
    }

    private func localAddressNode(_ a: Address) -> some View {
        node(accent: a.local ? Color(nsColor: Tone.neutral.color) : Color(nsColor: Tone.info.color), action: { URL(string: (a.local ? "http://" : "https://") + a.name).map { _ = NSWorkspace.shared.open($0) } }) {
            HStack(spacing: 8) {
                Image(systemName: a.local ? "laptopcomputer" : "lock.fill").font(.caption).frame(width: 16).foregroundStyle(a.local ? Color.secondary : Color(nsColor: Tone.good.color))
                Text(a.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .help(a.local ? "Open http://\(a.name). Add a domain in Domains for a name without a port." : "Open https://\(a.name), served by :\(a.port)")
    }

    private func appNode(_ a: App) -> some View {
        // The app's own server, not the Vite asset server a Laravel or Rails app runs beside it.
        let lead = a.servers.first { Frameworks.of($0.proc)?.name != "Vite" } ?? a.servers.first
        let tone: Tone = a.servers.contains(where: \.exposed) ? .warning : .good
        return node(accent: Color(nsColor: tone.color), action: { if let s = lead { model.inspect(s.proc.key, port: s.port) } }) {
            HStack(spacing: 10) {
                if let p = lead?.proc { Image(nsImage: Icons.icon(p, side: 24)).resizable().interpolation(.high).frame(width: 24, height: 24) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(a.name).font(.callout.weight(.semibold)).lineLimit(1).layoutPriority(1)
                        if let e = model.stacks.errors(a.root) {
                            Text("\(e.count)").font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Color(nsColor: Tone.critical.color))).fixedSize()
                                .help("\(e.count) \(e.count == 1 ? "error" : "errors") in its log: \(e.last)")
                        }
                        if a.working {
                            Image(systemName: "sparkles").font(.caption2).foregroundStyle(Color(nsColor: Theme.disk)).help("A coding agent is working here")
                        }
                    }
                    Text((lead.map { Frameworks.of($0.proc)?.name ?? $0.proc.label } ?? "") + (a.folder != nil ? " · \(a.project)" : ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }.layoutPriority(1)
                Spacer(minLength: 8)
                // Load and ports when there's room; on a narrow window, the first port only.
                let ports = Array(Set(a.servers.map(\.port)).sorted().prefix(3))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        FactLine([("", "\(Format.cpu(a.cpu)) · \(Format.memory(a.memory))")])
                        HStack(spacing: 4) { ForEach(ports, id: \.self) { PortTag(port: $0) } }
                    }
                    HStack(spacing: 4) { ForEach(ports, id: \.self) { PortTag(port: $0) } }
                    HStack(spacing: 4) { ForEach(ports.prefix(1), id: \.self) { PortTag(port: $0) } }
                }
                .help("\(Format.cpu(a.cpu)) CPU · \(Format.memory(a.memory))")
            }
        }
        .help(a.folder.map { a.root + "/" + $0 } ?? a.root)
    }

    /// What the colours on this map mean, listing only the ones it shows.
    private func legend(_ apps: [App], _ addresses: [Address], _ edges: [Edge]) -> some View {
        var keys: [(Color, String, String)] = []
        if addresses.contains(where: { $0.url != nil }) { keys.append((Color(nsColor: Tone.critical.color), "Public", "A public link: anyone on the internet can open it")) }
        if addresses.contains(where: { $0.url == nil && !$0.local }) { keys.append((Color(nsColor: Tone.info.color), "Local domain", "A domain Devtop serves on this Mac, with HTTPS")) }
        if addresses.contains(where: { $0.url == nil && $0.local }) { keys.append((Color(nsColor: Tone.neutral.color), "localhost", "A plain localhost address, no domain")) }
        if apps.contains(where: { !$0.servers.contains(where: \.exposed) }) { keys.append((Color(nsColor: Tone.good.color), "This Mac only", "The app listens on 127.0.0.1: nothing else can reach it")) }
        if apps.contains(where: { $0.servers.contains(where: \.exposed) }) { keys.append((Color(nsColor: Tone.warning.color), "Open to the network", "The app listens on every address: other devices on your network can reach it")) }
        let busy = edges.contains(where: \.busy)
        return HStack(spacing: 14) {
            ForEach(keys, id: \.1) { c, label, tip in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1.5).fill(c).frame(width: 3, height: 11)
                    Text(label)
                }
                .help(tip)
            }
            if busy {
                HStack(spacing: 5) {
                    Capsule().fill(Color(nsColor: Tone.good.color).opacity(0.7)).frame(width: 14, height: 2)
                    Text("Traffic now")
                }
                .help("Green lines carried requests in the last few seconds, or lead to a localhost app that is busy; grey ones are idle")
            }
            Spacer(minLength: 0)
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, Metrics.cardPadding).padding(.bottom, 12)
    }

    /// The parts of one project, boxed together under its name, each followed by the parts it calls.
    private func projectGroup(_ g: [App], all: [App]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.caption)
                Text(g[0].project).font(.caption.weight(.semibold))
                Text("\(g.count) running").font(.caption).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary).padding(.leading, 4)
            ForEach(Array(g.enumerated()), id: \.element.id) { i, a in
                appNode(a).anchorPreference(key: NodeAnchors.self, value: .bounds) { ["p:" + a.id: $0] }
                ForEach(callees(a, all), id: \.0.id) { b, call in
                    let next = i + 1 < g.count && g[i + 1].id == b.id
                    HStack(spacing: 6) {
                        Image(systemName: next ? "arrow.down" : "arrow.turn.down.right").font(.caption2.weight(.semibold))
                        Text("calls \(b.name)").font(.caption)
                        Text(call.key).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.secondary).padding(.leading, 14)
                    .help("\(a.name)'s \(call.key) points at \(call.host):\(call.port), where \(b.name) answers")
                }
            }
        }
        .padding(8)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: Theme.border)))
        .help("\(g[0].project): \(g.count) apps in one project")
    }

    /// Apps in the order shown, a project's parts kept together with the ones that call others first.
    private func groups(_ apps: [App]) -> [[App]] {
        var out: [[App]] = []
        for a in apps {
            if a.folder != nil, let i = out.firstIndex(where: { $0[0].root == a.root && $0[0].folder != nil }) { out[i].append(a) } else { out.append([a]) }
        }
        return out.map { g in
            g.sorted { x, y in
                let xy = !callees(x, g).filter { $0.0.id == y.id }.isEmpty, yx = !callees(y, g).filter { $0.0.id == x.id }.isEmpty
                return xy != yx ? xy : x.name < y.name
            }
        }
    }

    /// The other apps this one's settings point at: a local address on one of their ports, or one of their domains.
    private func callees(_ a: App, _ apps: [App]) -> [(App, ProjectPart.Call)] {
        apps.compactMap { b in
            guard b.id != a.id else { return nil }
            let ports = Set(b.servers.map(\.port))
            let names = Set(ports.flatMap { p in domains.on(p).map { $0.name.lowercased() } + (Module.domains.isOn ? model.localDomains.asLocalDomains.filter { $0.port == p }.map { $0.name.lowercased() } : []) })
            return a.calls.first { c in c.local ? ports.contains(c.port) : names.contains(c.host) }.map { (b, $0) }
        }
    }

    private func serviceNode(_ s: Service, users: Int) -> some View {
        // Neutral: the colours of the other columns carry meaning (reachable from where), a database's doesn't.
        node(accent: Color(nsColor: Tone.neutral.color).opacity(0.5), action: { model.show(.databases) }) {
            HStack(spacing: 8) {
                Image(nsImage: Icons.icon(s.server.proc, side: 20)).resizable().interpolation(.high).frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.name).font(.callout.weight(.medium)).lineLimit(1)
                    Text("\(users) \(users == 1 ? "app" : "apps")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if sideColumn > 160 { PortTag(port: s.port) } // on a narrow window the port is in the help
            }
        }
        .help("\(s.name) on :\(s.port)")
    }

    private func summary(_ apps: [App], _ addresses: [Address], _ used: [Service]) -> String {
        let busy = apps.filter { $0.cpu >= 1 }.count
        return "\(apps.count) \(apps.count == 1 ? "app" : "apps")" + (busy > 0 ? " · \(busy) busy" : "") + " · \(addresses.count) \(addresses.count == 1 ? "address" : "addresses")"
    }

    // MARK: Data

    private func links(_ a: App, _ s: Service) -> Bool {
        (a.databases ?? usage.filter { $0.project == a.project }).contains { u in u.port == s.port || (u.port == nil && s.name.lowercased().hasPrefix(u.engine.prefix(5))) }
    }

    /// A project with several parts becomes one app per part that has a server running. A saved project's parts say
    /// which ports are theirs, so each server goes to the saved part that owns its port; otherwise to the detected
    /// part whose folder holds its working directory (php artisan serve runs in public/, so the deepest match wins).
    private func split(_ apps: [App]) -> [App] {
        apps.flatMap { a -> [App] in
            let saved = (model.stacks.stacks.first { $0.root == a.root }?.parts ?? []).filter { !$0.ports.isEmpty }
            let ps = parts[a.root] ?? []
            let known = a.servers.filter { s in saved.contains { $0.ports.contains(s.port) } }
            let helpers = Set(a.servers.filter { Frameworks.of($0.proc)?.name == "Vite" }.map(\.port))
            /// Something else running in the folder (a script, a test's server): its own app, not another door into the
            /// saved one. Helpers of a part, such as the Vite beside a Laravel app, stay with it.
            func stranger(_ s: Server) -> Bool {
                guard !known.isEmpty, !known.contains(where: { $0.port == s.port }), !helpers.contains(s.port) else { return false }
                return !known.contains { k in k.proc.pid == s.proc.pid || k.proc.pid == s.proc.ppid || k.proc.ppid == s.proc.pid || (k.proc.ppid == s.proc.ppid && s.proc.ppid > 1) }
            }
            guard saved.count > 1 || ps.count > 1 || a.servers.contains(where: stranger) else { return [a] }
            func byFolder(_ s: Server) -> ProjectPart? {
                let cwd = s.proc.cwd
                return ps.filter { $0.folder.isEmpty ? cwd == a.root || cwd.hasPrefix(a.root + "/") : cwd == a.root + "/" + $0.folder || cwd.hasPrefix(a.root + "/" + $0.folder + "/") }
                    .max { $0.folder.count < $1.folder.count }
            }
            struct Group { let key: String, name: String, folder: String, part: String?, detected: ProjectPart?; var servers: [Server] }
            var groups: [Group] = []
            for s in a.servers {
                let g: Group
                if let sp = saved.first(where: { $0.ports.contains(s.port) }) {
                    g = Group(key: "s:" + sp.name, name: sp.name, folder: sp.folder, part: sp.name, detected: ps.first { $0.folder == sp.folder }, servers: [])
                } else if stranger(s) {
                    g = Group(key: "x:\(s.proc.pid)", name: s.proc.label, folder: "", part: s.proc.label + " \(s.proc.pid)", detected: nil, servers: [])
                } else if let p = byFolder(s) {
                    g = Group(key: "f:" + p.folder, name: p.folder.isEmpty ? a.name : p.name, folder: p.folder, part: nil, detected: p, servers: [])
                } else {
                    g = Group(key: "", name: a.name, folder: "", part: nil, detected: nil, servers: [])
                }
                if let i = groups.firstIndex(where: { $0.key == g.key }) { groups[i].servers.append(s) } else { var n = g; n.servers = [s]; groups.append(n) }
            }
            guard groups.count > 1 else { return [a] }
            return groups.map { g in
                var seen = Set<Int32>()
                let procs = g.servers.flatMap(\.procs).filter { seen.insert($0.pid).inserted }
                return App(root: a.root, name: g.name, servers: g.servers,
                           cpu: procs.reduce(0) { $0 + ($1.cpu ?? 0) }, memory: procs.reduce(0) { $0 + ($1.memory ?? 0) },
                           working: a.working, folder: g.folder, databases: g.detected?.databases, calls: g.detected?.calls ?? [], part: g.part)
            }
            .sorted { $0.name < $1.name }
        }
    }

    private func edges(_ apps: [App], _ addresses: [Address], _ services: [Service]) -> [Edge] {
        let asked = Set(traffic.entries.reversed().prefix { -$0.time.timeIntervalSinceNow < 15 }.map(\.asked))
        var out: [Edge] = []
        for a in apps {
            let ports = Set(a.servers.map(\.port))
            var busy = false
            for d in addresses where ports.contains(d.port) {
                // Devtop sees the requests to its domains and public links; behind localhost, only how hard the app works.
                let now = Demo.on || d.local ? a.cpu >= 1 : asked.contains(d.name)
                busy = busy || now
                out.append(Edge(from: "a:" + d.name, to: "p:" + a.id, busy: now))
            }
            for s in services where links(a, s) { out.append(Edge(from: "p:" + a.id, to: "s:\(s.port)", busy: busy)) }
        }
        return out
    }

    /// Running projects with servers, by name: a steady order, so the map doesn't reshuffle as CPU use moves.
    static func apps(_ d: Digest) -> [App] {
        d.projects.compactMap { p -> App? in
            let servers = d.servers.filter { $0.proc.projectRoot == p.root }
            guard !servers.isEmpty else { return nil }
            let working = d.agents.contains { $0.projectRoot == p.root && $0.working }
            // What its servers use, not everything else running in the folder (an editor, an agent, a build).
            var seen = Set<Int32>()
            let procs = servers.flatMap(\.procs).filter { seen.insert($0.pid).inserted }
            return App(root: p.root, name: p.name, servers: servers, cpu: procs.reduce(0) { $0 + ($1.cpu ?? 0) }, memory: procs.reduce(0) { $0 + ($1.memory ?? 0) }, working: working)
        }
        .sorted { ($0.name.lowercased(), $0.root) < ($1.name.lowercased(), $1.root) }
    }

    /// Databases and caches listening on this Mac, one per process.
    static func services(_ d: Digest) -> [Service] {
        var seen = Set<Int32>()
        return d.servers.filter { $0.proc.projectRoot == nil }.sorted { $0.port < $1.port }.compactMap { s in
            guard let f = Frameworks.of(s.proc), ["MySQL", "PostgreSQL", "Redis", "MongoDB", "MariaDB", "Elasticsearch", "Memcached"].contains(f.name),
                  seen.insert(s.proc.pid).inserted else { return nil }
            return Service(name: f.name, port: s.port, server: s)
        }
    }

    private func loadUsage() async {
        if Demo.on { usage = Demo.projectDBs; return }
        let roots = Array(Set(digest.projects.map(\.root)))
        parts = await Task.detached { Dictionary(uniqueKeysWithValues: roots.map { ($0, ProjectPart.read($0)) }) }.value
        guard Module.databases.isOn else { return }
        usage = await Task.detached { roots.flatMap { ProjectDB.read($0) } }.value
    }
}

private struct NodeAnchors: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// The connecting lines: soft curves, with dots travelling along the ones whose app is busy. Core Animation moves the
/// dots, so the map costs the app nothing between refreshes.
private struct FlowLines: NSViewRepresentable {
    let lines: [(CGPoint, CGPoint, Bool)]
    let animate: Bool
    func makeNSView(context: Context) -> FlowLinesView { FlowLinesView() }
    func updateNSView(_ v: FlowLinesView, context: Context) { v.set(lines.map { .init(from: $0.0, to: $0.1, busy: $0.2) }, animate) }
}

final class FlowLinesView: NSView {
    struct Line: Equatable { let from: CGPoint, to: CGPoint, busy: Bool }
    private var lines: [Line] = [], animate = false
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; setAccessibilityElement(false) }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func set(_ l: [Line], _ a: Bool) {
        guard l != lines || a != animate else { return }
        lines = l; animate = a; redraw()
    }
    private var drawn = CGSize.zero
    override func layout() { super.layout(); if bounds.size != drawn { redraw() } }
    override func viewDidChangeEffectiveAppearance() { redraw() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { redraw() } }

    private func redraw() {
        guard let layer, bounds.height > 0 else { return }
        drawn = bounds.size
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        let h = bounds.height
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for l in lines {
                // SwiftUI measures from the top, layers from the bottom.
                let a = CGPoint(x: l.from.x + 2, y: h - l.from.y), b = CGPoint(x: l.to.x - 2, y: h - l.to.y), mid = (b.x - a.x) / 2
                let tone = l.busy ? Tone.good.color : Tone.neutral.color
                let path = CGMutablePath()
                path.move(to: a)
                path.addCurve(to: b, control1: CGPoint(x: a.x + mid, y: a.y), control2: CGPoint(x: b.x - mid, y: b.y))
                let curve = CAShapeLayer()
                curve.path = path; curve.fillColor = nil; curve.lineWidth = 1.5
                curve.strokeColor = tone.withAlphaComponent(l.busy ? 0.55 : 0.3).cgColor
                layer.addSublayer(curve)
                for p in [a, b] { layer.addSublayer(dot(p, 6, tone.withAlphaComponent(0.8))) }
                guard l.busy, animate, window != nil else { continue }
                // Two dots a half-cycle apart, so a busy line always shows movement.
                for offset in [0.0, 0.5] {
                    let d = dot(a, 5, tone), m = CAKeyframeAnimation(keyPath: "position")
                    m.path = path; m.duration = 2.4; m.repeatCount = .infinity; m.calculationMode = .paced
                    m.beginTime = 0.001; m.timeOffset = offset * m.duration // counted from one fixed moment, so a redraw doesn't restart them
                    m.isRemovedOnCompletion = false
                    m.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
                    d.add(m, forKey: "travel"); layer.addSublayer(d)
                }
            }
        }
    }
    private func dot(_ p: CGPoint, _ size: CGFloat, _ c: NSColor) -> CALayer {
        let d = CALayer()
        d.bounds = CGRect(x: 0, y: 0, width: size, height: size); d.position = p; d.cornerRadius = size / 2; d.backgroundColor = c.cgColor
        return d
    }
}
