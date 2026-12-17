import AppKit
import Engine
import SwiftUI

/// Domains: names such as shop.test with HTTPS for your projects, served by Devtop on this Mac. Four views: the domains,
/// HTTPS (the certificate authority and certificates), Setup (checks with a fix for each) and Activity (requests).
struct DomainsScreen: View {
    @State private var setupWidth: CGFloat = 0
    @State private var toolsWidth: CGFloat = 0
    @State private var showAdvanced = false
    enum Tab: String, CaseIterable { case domains = "Domains", https = "HTTPS", setup = "Setup", activity = "Activity" }
    @ObservedObject var model: Model
    @ObservedObject var store: LocalDomainsStore
    @ObservedObject var found: DomainStore
    @ObservedObject var live: Live
    @AppStorage("domainsTab") private var tabName = Tab.domains.rawValue
    @State private var editing: DomainRoute?
    @State private var deleting: DomainRoute?
    @State private var filter = ""
    @State private var liveLog = true
    @State private var errorsOnly = false
    @State private var inspected: AccessEntry?
    @State private var composing: SavedRequest?
    @State private var keyRow: Int? // the request row chosen with the arrow keys
    @AppStorage("demoInspect") private var demoInspect = false
    @State private var removeEverything = false
    @State private var confirmRemove = false
    @State private var draft = LocalDomainsSettings()

    private var tab: Tab { Tab(rawValue: tabName) ?? .domains }
    private var procs: [Proc] { live.snapshot?.procs ?? [] }

    var body: some View {
        Screen {
            summary
            if let w = store.working {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(w).foregroundStyle(.secondary) }.card()
            }
            if let p = store.problem {
                Notice(symbol: "exclamationmark.triangle.fill", tone: .critical, title: "That didn't work", text: p) {
                    Button("Dismiss") { store.problem = nil }
                }.card()
            }
            ScreenBar {
                Segments(Tab.allCases, selection: Binding(get: { tab }, set: { tabName = $0.rawValue }), width: 82) { $0.rawValue }
            } trailing: {
                if tab == .domains && store.installed { Button { editing = DomainRoute(domain: "", target: "http://127.0.0.1:3000") } label: { Label("Add Domain", systemImage: "plus") }.primaryAction() }
            }
            if !store.installed && tab != .setup { intro } else {
                switch tab {
                case .domains: domains
                case .https: https
                case .setup: setup
                case .activity: activity
                }
            }
        }
        .fadesBetweenStates(tab)
        .task(id: tab) {
            store.refresh(logs: true)
            draft = store.settings
            // Activity follows requests while it is open; the other views look again every few seconds.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(tab == .activity && liveLog ? 2 : 6))
                store.refresh(logs: true)
            }
        }
        .sheet(item: $editing) { DomainEditor(route: $0, store: store, stacks: model.stacks) }
        .sheet(item: $store.test) { DomainTestSheet(test: $0, store: store, model: model) { tabName = Tab.setup.rawValue } }
        .confirmationDialog(deleting.map { "Remove \($0.domain)?" } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { r in
            Button("Remove \(r.domain)", role: .destructive) { store.remove(r) }
        } message: { r in
            Text(r.project.map { "The project \(($0 as NSString).lastPathComponent) and its files stay as they are." } ?? "The app it reaches keeps running.")
        }
    }

    // MARK: Summary

    private var summary: some View {
        let secure = store.routes.filter(\.secure).count
        let answering = store.routes.filter { r in r.enabled && (r.localPort.map { p in procs.contains { $0.listeners.contains { $0.port == p } } } ?? true) }.count
        let off = store.routes.filter { !$0.enabled }.count
        let recent = store.logs.filter { $0.time > Date() - 3600 }
        let failing = store.checks.filter { $0.state != .ok }.count
        return FigureStrip {
            SummaryFigure(icon: "link", title: "Domains", value: "\(store.routes.count)", secure == 0 ? "none with HTTPS" : "\(secure) with HTTPS", Theme.network)
            SummaryFigure(icon: "bolt.horizontal", title: "Answering", value: "\(answering)", store.routes.isEmpty ? "nothing set up" : "of \(store.routes.count)" + (off > 0 ? ", \(off) off" : ""), Theme.cpu)
            SummaryFigure(icon: "arrow.left.arrow.right", title: "Requests", value: "\(recent.count)", recent.isEmpty ? "in the last hour" : "in the last hour, \(recent.filter(\.failed).count) failed", Theme.memory)
            SummaryFigure(icon: store.ready ? "checkmark.seal" : "wrench.and.screwdriver", title: "Setup", value: !store.installed ? "Not set up" : failing == 0 ? "Ready" : "\(failing) to fix",
                          store.forwarded ? "on ports 80 and 443" : "addresses need a port", failing == 0 && store.installed ? Tone.good.color : Tone.warning.color)
        }
    }

    // MARK: Not set up yet

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "lock.shield").font(.system(size: 34)).foregroundStyle(Color(nsColor: Tone.good.color)).frame(width: 44)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Real addresses for your projects, with HTTPS").font(.title3.weight(.semibold))
                    Text("Open https://shop.test instead of localhost:4000. Devtop answers the names on this Mac, sends each one to its project's port, and signs a certificate for it that Safari and Chrome trust. Cookies, OAuth callbacks and subdomains then work as they do in production.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                InfoRow(symbol: "1.circle", title: "Starts Devtop's local proxy as a background item (it runs as you, not as root)")
                InfoRow(symbol: "2.circle", title: "Installs a small network helper: macOS asks for your password once")
                InfoRow(symbol: "3.circle", title: "Trusts Devtop's own certificate authority: macOS asks again")
            }
            Text("Herd, Valet, Caddy and anything else on ports 80 and 443 keep working: Devtop uses its own address, \(store.settings.address), and its own resolver file for each name.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Set Up Local Domains") { store.setUp() }.primaryAction().disabled(store.working != nil)
                Button("What It Changes") { tabName = Tab.setup.rawValue }.secondaryAction()
            }
        }.card()
    }

    // MARK: Domains

    @ViewBuilder private var domains: some View {
        if store.routes.isEmpty {
            Notice(symbol: "link.badge.plus", tone: .info, title: "No domains yet",
                   text: "Give a project a domain from its stack (Projects › Edit Stack), or add one here for any address: a local port, a container, or a staging server.") {
                Button("Add Domain") { editing = DomainRoute(domain: "", target: "http://127.0.0.1:3000") }
            }.card()
        } else {
            SectionCard("Domains", detail: "\(store.routes.count)") {
                VStack(spacing: 0) {
                    InSteps(items: store.routes) { r in
                        DomainCard(route: r, store: store, procs: procs, edit: { editing = $0 }, delete: { deleting = $0 }, starter: starter(r),
                                   built: r.localPort.flatMap { Frameworks.of(port: $0, part: r.part, project: r.project, stacks: model.stacks.stacks) }, part: r.part ?? model.stacks.stacks.first { $0.root == r.project }?.parts.first { p in r.localPort.map(p.ports.contains) ?? false }?.name,
                                   adder: adder(r), idle: idle(r))
                        if r.id != store.routes.last?.id { RowDivider() }
                    }
                }
            }
        }
        Later { rest }
    }
    @ViewBuilder private var rest: some View {
        suggestions
        let others = found.all.filter { $0.via != .devtop }
        if !others.isEmpty {
            SectionCard("Also on this Mac", detail: "\(others.count)") {
                VStack(spacing: 0) {
                    ForEach(Array(others.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { RowDivider() }
                        FoundDomainRow(domain: d).padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                    }
                }
            }
        }
    }

    /// Dev servers running now without a domain: one click gives each one, linked to its project.
    @ViewBuilder private var suggestions: some View {
        let taken = Set(store.routes.compactMap(\.localPort)) .union(found.all.compactMap(\.port))
        let servers = Server.all(procs).filter { s in
            DevServer.matches(s.proc) && !DevServer.isService(s.proc) && !DevServer.isContainerHost(s.proc) && ![80, 443].contains(s.port)
                && !taken.contains(s.port) && s.proc.projectRoot != nil && s.addresses.contains { DomainName.isLoopback($0) || $0 == "*" || $0 == "0.0.0.0" || $0 == "::" }
        }
        var seen = Set<UInt16>()
        let unique = servers.filter { seen.insert($0.port).inserted }
        let names = Self.suggestedNames(unique, taken: Set(store.routes.map(\.domain)), stacks: model.stacks.stacks)
        if !unique.isEmpty && store.running {
            SectionCard("Running without a domain", detail: "\(unique.count)") {
                VStack(spacing: 0) {
                    ForEach(Array(unique.prefix(8).enumerated()), id: \.element.id) { i, srv in
                        if i > 0 { RowDivider() }
                        suggestionRow(srv, name: names[srv.port] ?? DomainName.suggestion(srv.proc.projectRoot ?? ""))
                            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                    }
                }
            }
        }
    }
    /// One name per server: a project's frontend gets `name.test`, its API `api.name.test`, anything else `<part>.name.test`.
    static func suggestedNames(_ servers: [Server], taken: Set<String>, stacks: [Stack]) -> [UInt16: String] {
        let frontends: Set<String> = ["Next.js", "Nuxt", "Vite", "React", "Svelte", "SvelteKit", "Astro", "Remix", "Angular", "Expo", "Gatsby", "Qwik", "Solid", "Storybook"]
        let backends: Set<String> = ["Laravel", "Django", "Rails", "Express", "NestJS", "Fastify", "FastAPI", "Flask", "Phoenix", "Spring Boot", "ASP.NET Core", "Go", "Hono", "Koa", "AdonisJS", "Strapi"]
        var out: [UInt16: String] = [:], used = taken
        for (root, group) in Dictionary(grouping: servers, by: { $0.proc.projectRoot ?? "" }) {
            let base = String(DomainName.suggestion(root).dropLast(5)) // without ".test"
            let fw = { (s: Server) in MainActor.assumeIsolated { Frameworks.of(s.proc)?.name } ?? "" }
            let ordered = group.sorted { (frontends.contains(fw($0)) ? 0 : 1, $0.port) < (frontends.contains(fw($1)) ? 0 : 1, $1.port) }
            for (i, srv) in ordered.enumerated() {
                let part = stacks.first { $0.root == root }?.parts.first { $0.port == srv.port }?.name
                let role = backends.contains(fw(srv)) ? "api" : part ?? "app"
                var name = (i == 0 ? "" : role + ".") + base + ".test"
                if used.contains(name) { name = role + "." + base + ".test" }
                if used.contains(name) { name = role + "\(srv.port)." + base + ".test" }
                used.insert(name); out[srv.port] = name
            }
        }
        return out
    }

    private func suggestionRow(_ srv: Server, name: String) -> some View {
        let root = srv.proc.projectRoot ?? ""
        let part = model.stacks.stacks.first { $0.root == root }?.parts.first { $0.port == srv.port }?.name
        let route = DomainRoute(domain: name, target: "http://127.0.0.1:\(srv.port)", preserveHost: true, project: root, part: part)
        return HStack(spacing: 10) {
            Image(nsImage: Icons.icon(srv.proc, side: 22)).frame(width: 22, height: 22)
            Text(ProjectName.short(root)).fontWeight(.medium).lineLimit(1)
            PortTag(port: srv.port).help("\(srv.proc.label), PID \(srv.proc.pid)")
            Text(Frameworks.of(srv.proc)?.title ?? srv.proc.label).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
            Text("https://" + name).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            SquareIconButton("pencil", "Choose another name") { editing = route }
            Button("Add") { store.add(route) }.secondaryAction().controlSize(.small).disabled(store.working != nil)
        }
    }

    // MARK: HTTPS

    @ViewBuilder private var https: some View {
        let ca = store.status?.ca
        let (trustTone, trustTitle, trustDetail): (Tone, String, String) = switch store.trust {
        case .trusted: (.good, "Trusted", "Safari, Chrome and command-line tools that use macOS trust every Devtop domain.")
        case .notTrusted: (.critical, "Not trusted", "Browsers warn on Devtop's HTTPS domains until you trust it. macOS asks for your password.")
        case .noAuthority: (.neutral, "Not made yet", "It is made the first time local domains start.")
        }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: Icons.symbolTile(store.trust == .trusted ? "checkmark.shield" : "exclamationmark.shield", side: 44, color: trustTone.color))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) { Text(ca?.name ?? LocalDomainsConfig.caName).font(.title3.weight(.semibold)); Pill(trustTitle, trustTone) }
                    Text(trustDetail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if store.trust == .trusted { Button("Remove Trust") { store.removeTrust() }.destructiveAction() }
                else { Button("Trust") { store.trustAuthority() }.primaryAction().disabled(store.trust == .noAuthority || store.working != nil) }
            }
            if let ca {
                Divider()
                FlowChips {
                    Chip("calendar", "Valid until \(ca.notAfter.formatted(date: .abbreviated, time: .omitted))", .neutral, help: "Devtop's authority lasts 10 years.")
                    Chip("key.fill", "Private key stays on this Mac", .neutral, help: "In ~/Library/Application Support/Devtop/Domains/Certificates, readable only by you.")
                    Chip("person.fill", "Your user only", .neutral, help: "Trusted in your user's trust settings, not system-wide.")
                    Button { Format.copy(ca.sha256) } label: { Chip("number", "SHA-256 " + Self.fingerprint(ca.sha256), .neutral, help: "Click to copy the full fingerprint.") }
                        .buttonStyle(.plain)
                }
            }
        }.card()
        Block(title: "Other tools") {
            // Three across, the same height, filling the width; one above another when the window is narrow.
            Group {
                if toolsWidth == 0 || toolsWidth >= 760 { HStack(alignment: .top, spacing: 12) { toolTiles }.fixedSize(horizontal: false, vertical: true) }
                else { VStack(spacing: 12) { toolTiles } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolsWidth = $0 }
        }
        VStack(alignment: .leading, spacing: Metrics.inner) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Certificates").font(.title3.weight(.semibold))
                Text("\(store.certificates.count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Renew All") { store.renewCertificates() }.secondaryAction().controlSize(.small)
                    .disabled(!store.running || store.working != nil || store.certificates.isEmpty)
                    .help("Make new certificates for every local-HTTPS domain. Devtop also renews each one 30 days before it expires.")
            }
            VStack(spacing: 0) {
                if store.certificates.isEmpty {
                    Text("No HTTPS domains yet. Domains you add get a certificate automatically.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(Array(store.certificates.enumerated()), id: \.element.domain) { i, c in
                    if i > 0 { Divider().padding(.vertical, 8) }
                    CertificateRow(cert: c, route: store.routes.first { $0.domain == c.domain })
                }
            }.card()
        }
    }

    @ViewBuilder private var toolTiles: some View {
        let file = LocalDomainsConfig.caCertificate
        ActionTile(icon: Icons.symbolTile("flame.fill", side: 30, color: .systemOrange), name: "Firefox",
                 detail: "Keeps its own list. Settings › Privacy & Security › Certificates › Import, then pick the file.") {
            Button("Show File") { NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "") }.secondaryAction().controlSize(.small)
        }
        ActionTile(icon: Icons.logoTile("nodedotjs", side: 30), name: "Node.js", detail: "Add it to your shell profile, so fetch and axios trust Devtop's domains.") {
            Button("Copy export") { Format.copy("export NODE_EXTRA_CA_CERTS=\(Shell.quote(file))") }.secondaryAction().controlSize(.small)
                .help("export NODE_EXTRA_CA_CERTS=…/devtop-local-ca.pem")
        }
        ActionTile(icon: Icons.logoTile("python", side: 30), name: "Python", detail: "For requests and anything else that reads REQUESTS_CA_BUNDLE.") {
            Button("Copy export") { Format.copy("export REQUESTS_CA_BUNDLE=\(Shell.quote(file))") }.secondaryAction().controlSize(.small)
                .help("export REQUESTS_CA_BUNDLE=…/devtop-local-ca.pem")
        }
    }

    static func fingerprint(_ hex: String) -> String {
        let h = hex.filter(\.isHexDigit).uppercased()
        return stride(from: 0, to: min(16, h.count), by: 4).map { i in
            String(h[h.index(h.startIndex, offsetBy: i)..<h.index(h.startIndex, offsetBy: min(i + 4, h.count))])
        }.joined(separator: " ") + "…"
    }

    // MARK: Setup

    @ViewBuilder private var setup: some View {
        let wide = setupWidth == 0 || setupWidth >= 900
        let bad = store.checks.filter { $0.state != .ok }
        let failed = bad.contains { $0.state == .failed }
        let tone: Tone = bad.isEmpty ? .good : failed ? .critical : .warning
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: Icons.symbolTile(bad.isEmpty ? "checkmark.seal" : "exclamationmark.triangle", side: 44, color: tone.color))
                VStack(alignment: .leading, spacing: 3) {
                    Text(!store.installed ? "Local domains aren't set up" : bad.isEmpty ? "Local domains are ready" : bad.count == 1 ? "One thing needs attention" : "\(bad.count) things need attention")
                        .font(.title3.weight(.semibold))
                    Text(!store.installed ? "Set Up starts devtopd, installs the network helper and trusts Devtop's certificates. macOS asks for your password twice."
                         : bad.isEmpty ? "Names like https://shop.test reach your apps without a port, with trusted certificates."
                         : bad.map(\.detail).first ?? "")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                IconButton("arrow.clockwise", "Check again") { store.refresh(logs: true) }
                IconButton("stethoscope", "Test \(LocalDomainsConfig.statusDomain) end to end") { store.runTest(LocalDomainsConfig.statusDomain) }.disabled(!store.running)
                if !bad.isEmpty { Button(store.installed ? "Fix All" : "Set Up") { store.setUp() }.primaryAction().disabled(store.working != nil) }
            }
            if let w = store.working {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(w).font(.callout).foregroundStyle(.secondary) }
            }
            // The chain a request follows, one row per check: rows fill any width without gaps.
            VStack(spacing: 0) {
                ForEach(store.checks) { c in
                    SetupStep(check: c, symbol: Self.stepSymbol(c.id)) { fixButton(c.fix) }
                    if c.id != store.checks.last?.id { RowDivider() }
                }
            }
        }
        .card()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { setupWidth = $0 }

        // devtopd itself.
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: Icons.symbolTile("server.rack", side: 40, color: (store.running ? Tone.good : store.installed ? .warning : .neutral).color))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("devtopd").font(.headline.monospaced())
                        Pill(store.running ? "Running" : store.installed ? "Stopped" : "Not installed", store.running ? .good : store.installed ? .warning : .neutral)
                    }
                    Text(serviceLine).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 12)
                IconButton("doc.text.magnifyingglass", "Open devtopd's log") { model.showLogs("devtopd", extra: [LogSource(name: "devtopd", path: LocalDomainsConfig.log)]) }
                if store.running {
                    Button("Restart") { store.restartService() }.secondaryAction()
                    Button("Stop") { store.stopService() }.destructiveAction()
                } else if store.installed { Button("Start") { store.start() }.startAction() }
            }
            Divider()
            FlowChips {
                let st = store.settings, fwd = store.forwarded
                Chip("arrow.right", fwd ? "\(st.address):80 → :\(st.httpPort)" : "HTTP :\(st.httpPort)", .neutral, help: "Plain HTTP. devtopd listens on 127.0.0.1:\(st.httpPort)\(fwd ? "; port 80 on \(st.address) is forwarded to it" : "").")
                Chip("lock.fill", fwd ? "\(st.address):443 → :\(st.httpsPort)" : "HTTPS :\(st.httpsPort)", .neutral, help: "HTTPS. devtopd listens on 127.0.0.1:\(st.httpsPort)\(fwd ? "; port 443 on \(st.address) is forwarded to it" : "").")
                Chip("network", "DNS :\(st.dnsPort)", .neutral, help: "macOS asks devtopd on 127.0.0.1:\(st.dnsPort) about Devtop's names only.")
                Chip("arrow.uturn.right", st.upstreams.isEmpty ? "Other names: macOS DNS" : "Other names: \(st.upstreams.joined(separator: ", "))", .neutral)
                Chip("person.fill", "Runs as you, not root", .neutral)
            }
        }.card()

        // Rarely changed, so folded away.
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy) { showAdvanced.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(showAdvanced ? 90 : 0)).foregroundStyle(.secondary)
                    Text("Addresses and ports").font(.headline)
                    Text("Change these only if another tool already uses them.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if showAdvanced {
                let problems = LocalDomainsHelper.problems(HelperState(address: draft.address, httpTarget: draft.httpPort, httpsTarget: draft.httpsPort, dnsPort: draft.dnsPort, resolvers: []))
                FlowLayout(spacing: 14) {
                    field("Loopback address") { TextInput("127.77.0.1", text: $draft.address, monospaced: true).frame(width: 150) }
                    field("HTTP port") { port($draft.httpPort) }
                    field("HTTPS port") { port($draft.httpsPort) }
                    field("DNS port") { port($draft.dnsPort) }
                    field("Other names go to") {
                        TextInput("the DNS servers macOS uses", text: Binding(get: { draft.upstreams.joined(separator: ", ") },
                                                                             set: { draft.upstreams = $0.split(whereSeparator: { ", ".contains($0) }).map(String.init) }), monospaced: true).frame(width: 280)
                    }
                }
                Text("Ports 80 and 443 on the loopback address are forwarded to the HTTP and HTTPS ports, so addresses need no port.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let p = problems.first { Text(p.prefix(1).uppercased() + p.dropFirst() + ".").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                CardActions { EmptyView() } trailing: {
                    Button("Use Defaults") { draft = LocalDomainsSettings() }.secondaryAction().disabled(draft == LocalDomainsSettings())
                    Button(store.installed ? "Save and Restart" : "Save") { store.save(draft) }.primaryAction().disabled(draft == store.settings || !problems.isEmpty)
                }
            }
        }.card()

        let side = wide && store.installed
        let cli = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: Icons.symbolTile("terminal", side: 30, color: Tone.info.color))
                Text("Command line").font(.headline)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(["devtop domains", "devtop domains add shop.test 4000", "devtop domains test shop.test", "devtop domains setup"], id: \.self) { c in
                    HStack(spacing: 6) {
                        Text(c).font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1)
                        Spacer(minLength: 6)
                        IconButton("doc.on.doc", "Copy") { Format.copy(c) }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
        let remove = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: Icons.symbolTile("trash", side: 30, color: Tone.critical.color))
                Text("Remove from this Mac").font(.headline)
            }
            Text("Takes away the resolver files, the forwarding, the helper, the trust setting and devtopd. Your projects aren't touched.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Also delete the domains and certificates", isOn: $removeEverything).toggleStyle(.checkbox).font(.callout)
            Spacer(minLength: 0)
            HStack { Spacer(); Button("Remove Local Domains") { confirmRemove = true }.destructiveAction().disabled(store.working != nil) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
        .confirmationDialog("Remove local domains from this Mac?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { store.removeAll(everything: removeEverything) }
        } message: { Text(removeEverything ? "Your domains and Devtop's certificate authority are deleted too. This can't be undone." : "Your domains are kept, so setting up again brings them back.") }
        if side {
            HStack(alignment: .top, spacing: 12) { cli; remove }.fixedSize(horizontal: false, vertical: true)
        } else {
            cli
            if store.installed { remove }
        }
    }

    private var serviceLine: String {
        guard let s = store.status else {
            return store.installed ? "Installed but not answering. Start it, or look at its log." : "Serves your domains. Set Up installs it as a login item that runs as you."
        }
        let up = Date().timeIntervalSince(s.started)
        let since = up < 3600 ? "\(max(1, Int(up / 60))) min" : up < 86400 ? "\(Int(up / 3600)) h" : "\(Int(up / 86400)) days"
        return "Version \(s.version) · PID \(s.pid) · up \(since). Starts at login and keeps your domains working when Devtop is closed, including stacks marked \u{201C}Start when I log in\u{201D}."
    }

    static func stepSymbol(_ id: String) -> String {
        switch id {
        case "service": "server.rack"
        case "helper": "wrench.and.screwdriver.fill"
        case "ports": "arrow.left.arrow.right"
        case "dns": "network"
        case "trust": "lock.shield"
        default: "circle"
        }
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary); content() }
    }

    private func port(_ b: Binding<UInt16>) -> some View {
        TextField("", value: b, format: .number.grouping(.never)).inputField().frame(width: 90)
    }

    @ViewBuilder private func fixButton(_ f: SetupCheck.Fix) -> some View {
        switch f {
        case .setUp: Button("Set Up") { store.setUp() }.secondaryAction().controlSize(.small)
        case .startService: Button("Start") { store.start() }.secondaryAction().controlSize(.small)
        case .installHelper: Button("Install") { store.setUp() }.secondaryAction().controlSize(.small)
        case .trust: Button("Trust") { store.trustAuthority() }.secondaryAction().controlSize(.small)
        case .none: EmptyView()
        }
    }

    // MARK: Activity

    @ViewBuilder private var activity: some View {
        let q = filter.lowercased()
        let rows = store.logs.reversed().filter { e in
            (q.isEmpty || (e.domain + " " + e.path + " " + e.method).lowercased().contains(q)) && (!errorsOnly || e.status >= 400 || e.error != nil)
        }
        HStack(spacing: 10) {
            TextInput("Filter by domain or path", text: $filter).frame(maxWidth: 280)
            Toggle("Live", isOn: $liveLog).toggleStyle(.checkbox)
            Toggle("Problems only", isOn: $errorsOnly).toggleStyle(.checkbox)
            Spacer()
            Button("New Request…") { composing = SavedRequest(name: "New request", method: "GET", url: store.routes.first.map { "https://\($0.sampleHost)/" } ?? "https://", headers: "Accept: application/json", body: "") }.secondaryAction()
            Button("devtopd Log") { model.showLogs("devtopd", extra: [LogSource(name: "devtopd", path: LocalDomainsConfig.log)]) }.secondaryAction()
        }
        .sheet(item: $composing) { r in RequestComposer(saved: store.savedRequests, request: r, onSent: { store.refresh(logs: true) }) }
        SavedRequestsList(saved: store.savedRequests, onSent: { store.refresh(logs: true) })
        if rows.isEmpty {
            Notice(symbol: "arrow.left.arrow.right", tone: .neutral, title: q.isEmpty ? "No requests yet" : "Nothing matches",
                   text: "Requests through your domains show here as they happen: what was asked, what answered and how long it took. Devtop keeps the last 1,000 in memory only.").card()
        } else {
            let shown = Array(rows.prefix(300))
            SectionCard("Requests", detail: "\(rows.count)") {
                VStack(spacing: 0) {
                    ColumnHeader(columns: [ColumnSpec(title: "Time", width: 74), ColumnSpec(title: "Status", width: 56), ColumnSpec(title: "Method", width: 56),
                                           ColumnSpec(title: "Request"), ColumnSpec(title: "Time taken", width: 80, alignment: .trailing)], trailing: 16)
                    ForEach(Array(shown.enumerated()), id: \.offset) { i, e in
                        HoverRow(selected: keyRow == i, last: i == shown.count - 1, action: { keyRow = i; inspected = e }) {
                            Text(e.time.formatted(date: .omitted, time: .standard)).monospacedDigit().foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                            StatusTag("\(e.status)", e.status >= 500 ? .critical : e.status >= 400 ? .warning : e.status >= 300 ? .info : .good).frame(width: 56, alignment: .leading)
                            Text(e.method).font(.callout.monospaced()).frame(width: 56, alignment: .leading)
                            HStack(spacing: 8) {
                                if e.tunnel == true { Image(systemName: "globe").foregroundStyle(Color.accentColor).help("Came in through a public link") }
                                Text(e.domain).fontWeight(.medium).lineLimit(1)
                                Text(e.path).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                if let err = e.error { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color(nsColor: Tone.warning.color)).help(err) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(e.millis) ms").monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).frame(width: 16)
                        }
                        .font(.callout)
                        .help("Inspect headers and bodies")
                        .contextMenu {
                            Button("Inspect…") { inspected = e }
                            Button("Copy") { Format.copy("\(e.time) \(e.method) \(e.secure ? "https" : "http")://\(e.domain)\(e.path) → \(e.status) in \(e.millis) ms\(e.error.map { " (\($0))" } ?? "")") }
                            Button("Show Only \(e.domain)") { filter = e.domain }
                        }
                    }
                }
            }
            // ↑ ↓ choose a request, Return or Space inspects it.
            .tableKeys(Array(shown.indices), selection: $keyRow, open: { inspected = shown[$0] })
            .onAppear { if Demo.on && demoInspect { inspected = shown.first { $0.method == "GET" && $0.path.hasPrefix("/api") } } }
            .sheet(item: Binding(get: { inspected.map(Inspected.init) }, set: { if $0 == nil { inspected = nil } })) { x in RequestInspector(entry: x.entry, store: store) }
        }
    }
}

extension DomainsScreen {
    /// The project's saved stack (or its suggested one, or a new one) with a part on the domain's port, for the editor.
    func adder(_ r: DomainRoute) -> (() -> Void)? {
        guard let port = r.localPort, let root = r.project, starter(r) == nil else { return nil }
        return { [model] in
            var st = model.stacks.stacks.first { $0.root == root } ?? model.stacks.suggestions.first { $0.root == root } ?? Stack(root: root, parts: [])
            let name = r.domain.split(separator: ".").first.map(String.init) ?? "web"
            if !st.parts.contains(where: { $0.port == port }) { st.parts.append(StackPart(name: st.parts.contains { $0.name == name } ? "\(name)-\(port)" : name, command: "", port: port)) }
            model.show(.projects); model.stackRequest = st
        }
    }

    /// What to say of a domain whose port nothing listens on. Its project being stopped is no problem: the address stays
    /// and answers again when the project starts. A crash, or a part that runs without opening its port, is one.
    func idle(_ r: DomainRoute) -> (String, Tone) {
        for st in model.stacks.stacks {
            guard let p = st.parts.first(where: { r.localPort.map($0.ports.contains) ?? false }) else { continue }
            if model.stacks.runner.started(st.root, p.name) != nil { return ("Not answering", .warning) }
            if model.stacks.crashes[st.root + "|" + p.name] != nil { return ("Crashed", .critical) }
        }
        return ("Stopped", .neutral)
    }

    /// The saved stack with a part on the domain's port, to start when nothing answers there.
    func starter(_ r: DomainRoute) -> (name: String, start: () -> Void)? {
        guard let port = r.localPort, let st = model.stacks.stacks.first(where: { $0.parts.contains { $0.ports.contains(port) } }) else { return nil }
        let procs = model.live.snapshot?.procs ?? []
        return (st.name, { [model] in model.stacks.start(st, procs: procs) })
    }
}

/// A request picked for the inspector (AccessEntry has no identity of its own).
struct Inspected: Identifiable { let entry: AccessEntry; var id: String { entry.id ?? "\(entry.time.timeIntervalSince1970)\(entry.path)" } }

extension AccessEntry {
    /// Asked while the app was stopped, as a tab left open does, isn't a failure of the app.
    var failed: Bool { (status >= 500 || error != nil) && error?.hasPrefix("Nothing is listening on port") != true }
}

/// One domain, drawn as the trip a request takes: the address you open, Devtop, and the app that answers, with chips for
/// what a developer checks first (HTTPS and its certificate, whether the address needs a port, wildcards and paths) and
/// what the domain has been doing.
struct DomainCard: View {
    let route: DomainRoute
    @ObservedObject var store: LocalDomainsStore
    let procs: [Proc]
    let edit: (DomainRoute) -> Void
    let delete: (DomainRoute) -> Void
    /// The saved project that answers on this domain's port, when it isn't running: one click starts it.
    var starter: (name: String, start: () -> Void)? = nil
    /// What answers here once it runs, from the project's files.
    var built: Framework? = nil
    /// The project's part on this port, for a domain that was linked to the project without one.
    var part: String? = nil
    /// When no saved part starts on the port: opens the project's stack with a new part on it, to say how.
    var adder: (() -> Void)? = nil
    /// Shown while nothing listens on the port.
    var idle: (String, Tone) = ("Stopped", .neutral)
    @State private var width: CGFloat = 0

    var body: some View {
        let r = route, url = store.url(r)
        let app = r.localPort.flatMap { p in procs.first { $0.listeners.contains { $0.port == p } } }
        // A full-width row when there is room; stacked when the window is narrow.
        Group {
            if width == 0 || width >= 1000 { wide(r, url: url, app: app) } else { compact(r, url: url, app: app) }
        }
        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contextMenu {
            Button("Open \(r.sampleHost)") { URL(string: url).map { _ = NSWorkspace.shared.open($0) } }
            Button("Copy Address") { Format.copy(url) }
            Button("Copy Target") { Format.copy(r.target) }
            Button("Test") { store.runTest(r.domain) }
            Button("Edit…") { edit(r) }
            Divider()
            Button("Remove…", role: .destructive) { delete(r) }
        }
    }

    private func state(_ r: DomainRoute, _ app: Proc?) -> (String, Tone) {
        return !r.enabled ? ("Off", .neutral) : r.localPort != nil && app == nil ? idle : ("Answering", .good)
    }

    private func wide(_ r: DomainRoute, url: String, app: Proc?) -> some View {
        let (text, tone) = state(r, app)
        return HStack(alignment: .center, spacing: 16) {
            identity(r, app).frame(width: 280, alignment: .leading)
            target(r, app).frame(width: 260, alignment: .leading)
            chips(r).frame(maxWidth: .infinity, alignment: .leading)
            activity(r, short: true).fixedSize()
            StatusTag(text, tone).frame(width: 110, alignment: .trailing)
            actions(r, url: url).fixedSize()
        }
        .opacity(r.enabled ? 1 : 0.7)
    }

    /// Where it goes, in one line: ":4000 next dev" or the remote host.
    private func target(_ r: DomainRoute, _ app: Proc?) -> some View {
        let where_ = r.localPort.map { ":" + String($0) } ?? URLComponents(string: r.target)?.host ?? r.target
        let cert = store.certificates.first { $0.domain == r.domain }
        let days = cert.map { Int($0.notAfter.timeIntervalSinceNow / 86400) }
        let hits = store.logs.filter { $0.route == r.id && $0.time > Date() - 3600 }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                Text(where_).font(.callout.monospacedDigit().weight(.medium)).lineLimit(1)
                Text(r.localPort == nil ? "remote" : app?.label ?? "nothing listening").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            FactLine([("", r.secure ? "HTTPS" : "HTTP"),
                      ("Cert", r.secure ? days.map { $0 < 0 ? "expired" : "\($0) days" } ?? "" : ""),
                      ("Last", hits.last.map { "\($0.time.formatted(.relative(presentation: .numeric))) · \($0.status)" } ?? "")])
        }
        .help("\(r.domain) → Devtop (\(store.forwarded ? (r.secure ? "port 443" : "port 80") : ":\(r.secure ? store.settings.httpsPort : store.settings.httpPort)")) → \(r.target)")
    }

    private func compact(_ r: DomainRoute, url: String, app: Proc?) -> some View {
        let (text, tone) = state(r, app)
        return VStack(alignment: .leading, spacing: 12) {
            HStack { identity(r, app); Spacer(minLength: 8); Pill(text, tone) }
            target(r, app)
            chips(r)
            activity(r)
            actions(r, url: url)
        }
    }

    private func identity(_ r: DomainRoute, _ app: Proc?) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(nsImage: app.map { Icons.icon($0, side: 34) } ?? built?.logo.flatMap { Icons.logoTile($0, side: 34) } ?? Icons.symbolTile(r.localPort != nil ? "shippingbox" : "globe", side: 34, color: Tone.info.color))
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Image(systemName: r.secure ? "lock.fill" : "lock.open").font(.caption)
                        .foregroundStyle(Color(nsColor: (!r.enabled ? Tone.neutral : r.secure ? Tone.good : Tone.warning).color))
                    Text(r.domain).font(.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(r.enabled ? Color.primary : .secondary)
                }
                Text(subtitle(app)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func actions(_ r: DomainRoute, url: String) -> some View {
        HStack(spacing: 6) {
            Toggle("On", isOn: Binding(get: { r.enabled }, set: { store.setEnabled(r, $0) })).toggleStyle(.switch).labelsHidden().controlSize(.mini).padding(.trailing, 4)
                .help(r.enabled ? "Switch off: keep the settings, stop answering" : "Switch on")
            let idle = r.enabled && (r.localPort.map { p in !procs.contains { $0.listeners.contains { $0.port == p } } } ?? false)
            if idle, let s = starter {
                SquareIconButton("play.fill", "Start \(s.name)", tone: .good) { s.start() }
            } else if idle, let add = adder {
                SquareIconButton("plus", "Nothing saved starts on :\(r.localPort.map(String.init) ?? ""). Add it to \(store.project(r) ?? "the project")'s stack…") { add() }
            } else {
                SquareIconButton("safari", "Open \(r.sampleHost)") { URL(string: url).map { _ = NSWorkspace.shared.open($0) } }
                    .disabled(!r.enabled)
            }
            MoreMenu(help: "More actions") {
                Button("Copy Address") { Format.copy(url) }
                Button("Test DNS, Certificate and App") { store.runTest(r.domain) }.disabled(!store.running)
                Button("Edit…") { edit(r) }
                Divider()
                Button("Remove…", role: .destructive) { delete(r) }
            }
        }
        .controlSize(.small)
    }

    private func subtitle(_ app: Proc?) -> String {
        let owner = store.project(route).map { "\($0)\((part ?? route.part).map { " › \($0)" } ?? "")" }
        let what = app.map { Frameworks.of($0)?.title ?? $0.label } ?? built?.title
        return [owner ?? (route.localPort == nil ? "Remote target" : "Standalone domain"), what].compactMap { $0 }.joined(separator: " · ")
    }

    /// address → Devtop → app, each a small labelled step.
    private func flow(_ r: DomainRoute, url: String, app: Proc?) -> some View {
        let target = URLComponents(string: r.target)
        let where_ = r.localPort.map { ":\($0)" } ?? target?.host ?? r.target
        let on = r.enabled
        return HStack(spacing: 6) {
            step(r.secure ? "lock.fill" : "globe", !on ? .neutral : r.secure ? Tone.good : Tone.warning, title: url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""),
                 caption: r.secure ? "HTTPS" : "HTTP", link: on ? url : nil)
            arrow
            step(on ? "arrow.triangle.branch" : "pause.circle", on ? .info : .neutral, title: "Devtop",
                 caption: !on ? "not answering" : store.forwarded ? (r.secure ? "port 443" : "port 80") : ":\(r.secure ? store.settings.httpsPort : store.settings.httpPort)")
            arrow
            step(r.localPort == nil ? "network" : (app == nil ? "pause.circle" : "server.rack"), app == nil && r.localPort != nil ? .warning : .good,
                 title: where_, caption: r.localPort == nil ? (target?.scheme?.uppercased() ?? "Remote") : (app?.label ?? "nothing listening"))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .well()
        .opacity(on ? 1 : 0.55)
        .saturation(on ? 1 : 0)
    }
    private var arrow: some View { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary) }
    private func step(_ symbol: String, _ tone: Tone, title: String, caption: String, link: String? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.callout).foregroundStyle(Color(nsColor: tone.color)).frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                if let link {
                    Button(title) { URL(string: link).map { _ = NSWorkspace.shared.open($0) } }.buttonStyle(.link).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                } else { Text(title).font(.callout.weight(.medium).monospacedDigit()).lineLimit(1).truncationMode(.middle) }
                Text(caption).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .layoutPriority(link == nil ? 0 : 1)
    }

    /// What a developer checks first, as chips.
    @ViewBuilder private func chips(_ r: DomainRoute) -> some View {
        let cert = store.certificates.first { $0.domain == r.domain }
        let days = cert.map { Int($0.notAfter.timeIntervalSinceNow / 86400) }
        FlowChips {
            if !r.enabled { Chip("pause.circle.fill", "Off · settings kept", .neutral, help: "Devtop isn't answering \(r.domain) and has removed its resolver file. Switch it on to use it again.") }
            // Switched off, the rest doesn't apply until it is on again.
            if r.enabled {
            // Only what needs attention: a trusted certificate with months left and no port in the address is the normal case.
            switch r.tls {
            case .none: Chip("lock.open", "HTTP only", .warning, help: "No HTTPS. Turn it on in Edit for cookies marked Secure and OAuth callbacks.")
            case .local: if store.trust != .trusted { Chip("exclamationmark.shield", "Certificate not trusted", .critical, help: "Trust Devtop's authority in Domains › HTTPS") }
            case .custom: Chip("doc.badge.gearshape", "Your certificate", .info, help: r.certPath ?? "")
            }
            if let days, r.secure, days < 30 { Chip("calendar", days < 0 ? "Expired" : "\(days) days left", days < 0 ? .critical : .warning, help: "Certificate expires \(cert!.notAfter.formatted(date: .abbreviated, time: .omitted)); Devtop renews its own 30 days before") }
            if !store.forwarded { Chip("number", "Needs :\(r.secure ? store.settings.httpsPort : store.settings.httpPort)", .warning, help: "Install the network helper in Setup to drop the port") }
            if r.isWildcard { Chip("asterisk", "Any subdomain", .info, help: "\(r.domain) covers \(r.sampleHost) and any other one-label name") }
            if !r.paths.isEmpty { Chip("arrow.triangle.branch", r.paths.count == 1 ? "\(r.paths[0].prefix) → \(URLComponents(string: r.paths[0].target)?.port.map { ":\($0)" } ?? r.paths[0].target)" : "\(r.paths.count) paths", .info,
                                       help: r.paths.map { "\($0.prefix) → \($0.target)" }.joined(separator: "\n")) }
            if r.insecureUpstream { Chip("exclamationmark.shield", "Any target certificate", .warning, help: "Devtop accepts the target's certificate without checking it") }
            }
        }
    }

    /// The last hour of requests: how many, the last one, and any problems.
    @ViewBuilder private func activity(_ r: DomainRoute, short: Bool = false) -> some View {
        let hits = store.logs.filter { $0.route == r.id && $0.time > Date() - 3600 }
        let problems = hits.filter(\.failed).count
        if short {
            HStack(spacing: 4) {
                Image(systemName: "waveform.path.ecg")
                Text("\(hits.count)")
                if problems > 0 { Text("· \(problems) failed").foregroundStyle(Color(nsColor: Tone.critical.color)) }
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .help(hits.last.map { "\(hits.count) requests in the last hour · last \($0.time.formatted(.relative(presentation: .named))) · \($0.status)" } ?? "No requests in the last hour")
        } else {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg").font(.caption).foregroundStyle(.secondary)
            if let last = hits.last {
                Text("\(hits.count) request\(hits.count == 1 ? "" : "s") in the last hour · last \(last.time.formatted(.relative(presentation: .named))) · \(last.status)")
                if problems > 0 { Text("· \(problems) failed").foregroundStyle(Color(nsColor: Tone.critical.color)) }
            } else { Text("No requests in the last hour") }
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// One step of the chain local domains need, with its state and the fix when it isn't right.
struct SetupStep<Fix: View>: View {
    let check: SetupCheck, symbol: String
    @ViewBuilder var fix: Fix
    var body: some View {
        let c = check, tone: Tone = c.state == .ok ? .good : c.state == .warning ? .warning : .critical
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: Icons.symbolTile(symbol, side: 28, color: tone.color))
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(c.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            fix
            Image(systemName: c.state == .ok ? "checkmark.circle.fill" : c.state == .warning ? "exclamationmark.triangle.fill" : "xmark.circle.fill")
                .foregroundStyle(Color(nsColor: tone.color))
                .accessibilityLabel(c.state == .ok ? "Working" : c.state == .warning ? "Needs a look" : "Not working")
        }
        .padding(.vertical, Metrics.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(c.detail)
    }
}

/// One served certificate: whose it is, and how long it has left.
struct CertificateRow: View {
    let cert: CertificateInfo
    let route: DomainRoute?
    var body: some View {
        let c = cert, days = Int(c.notAfter.timeIntervalSinceNow / 86400), ours = c.issuer == LocalDomainsConfig.caName
        let tone: Tone = days < 0 ? .critical : days < 30 ? .warning : .good
        HStack(spacing: 12) {
            Image(nsImage: Icons.symbolTile(days < 0 ? "lock.slash.fill" : "lock.fill", side: 30, color: tone.color))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(c.domain).font(.body.monospaced().weight(.medium)).lineLimit(1)
                    if route?.enabled == false { Chip("power", "Off", .neutral) }
                }
                Text(ours ? "Devtop Local CA · renews by itself 30 days before it expires" : "Your own certificate from \(c.issuer) · replace it before it expires")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 5) {
                Text(days < 0 ? "Expired" : days == 1 ? "1 day left" : "\(days) days left").font(.callout.weight(.medium)).monospacedDigit()
                    .foregroundStyle(days < 30 ? Color(nsColor: tone.color) : .primary)
                FillBar(fraction: Double(max(0, days)) / 365, color: tone.color).frame(width: 120)
                Text(c.notAfter.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.tertiary)
            }
            .help("Valid until \(c.notAfter.formatted(date: .long, time: .shortened))")
        }
        .contextMenu {
            Button("Copy Domain") { Format.copy(c.domain) }
            if let path = c.path { Button("Show in Finder") { NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "") } }
        }
    }
}

/// A name another tool on this Mac answers (Caddy, Traefik, Herd, the hosts file), with its logo.
struct FoundDomainRow: View {
    let domain: LocalDomain
    var body: some View {
        let d = domain
        HStack(spacing: 10) {
            Image(nsImage: Self.icon(d)).frame(width: 22, height: 22)
            Image(systemName: d.secure ? "lock.fill" : "lock.open").font(.caption)
                .foregroundStyle(Color(nsColor: (d.secure ? Tone.good : Tone.neutral).color))
            Button(d.name) { URL(string: d.url).map { _ = NSWorkspace.shared.open($0) } }.buttonStyle(.link).lineLimit(1).help(d.url)
            if !d.resolves { Chip("exclamationmark.triangle", "Doesn't resolve", .warning, help: "This Mac doesn't find \(d.name) yet") }
            Spacer(minLength: 8)
            if let p = d.port { Chip("arrow.right", ":\(p)", .neutral, help: "Reaches port \(p) on this Mac") }
            Text(d.source).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            IconButton("safari", "Open \(d.url)") { URL(string: d.url).map { _ = NSWorkspace.shared.open($0) } }
        }
    }
    static func icon(_ d: LocalDomain) -> NSImage {
        let slug: String? = switch d.via { case .caddy: "caddy"; case .traefik: "traefikproxy"; case .herd: "laravel"; case .devtop, .hosts: nil }
        if d.container != nil, d.via != .caddy && d.via != .traefik, let w = Icons.logoTile("docker", side: 22) { return w }
        return slug.flatMap { Icons.logoTile($0, side: 22) } ?? Icons.symbolTile(d.via == .hosts ? "doc.text" : "link", side: 22, color: Tone.info.color)
    }
}

/// Adding or changing one domain.
struct DomainEditor: View {
    @State var route: DomainRoute
    @ObservedObject var store: LocalDomainsStore
    @ObservedObject var stacks: StackStore
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?
    @State private var advanced = false
    private var isNew: Bool { !store.routes.contains { $0.id == route.id } }

    /// Project parts with a port, for "Goes to".
    private var parts: [(label: String, root: String, part: String, port: UInt16)] {
        stacks.stacks.flatMap { s in s.parts.compactMap { p in p.port.map { (label: "\(s.name) › \(p.name) :\($0)", root: s.root, part: p.name, port: $0) } } }
    }

    var body: some View {
        let problems = route.problems()
        SheetFrame(title: isNew ? "Add Domain" : "Edit \(route.domain)", symbol: "link",
                   subtitle: "Devtop answers this name on this Mac and sends its traffic where you say. A wildcard such as *.shop.test covers one more label, like tenant.shop.test.") {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Domain")
                    TextInput("shop.test", text: Binding(get: { route.domain }, set: { route.domain = $0.lowercased().trimmingCharacters(in: .whitespaces) }), monospaced: true)
                }
                GridRow {
                    Text("Goes to")
                    HStack {
                        TextInput("http://127.0.0.1:3000", text: $route.target, monospaced: true)
                        if !parts.isEmpty {
                            Menu("Project") {
                                ForEach(parts, id: \.label) { p in
                                    Button(p.label) {
                                        route.target = "http://127.0.0.1:\(p.port)"; route.project = p.root; route.part = p.part; route.preserveHost = true
                                        if route.domain.isEmpty { route.domain = DomainName.suggestion(p.root) }
                                    }
                                }
                                if route.project != nil { Divider(); Button("Not Linked to a Project") { route.project = nil; route.part = nil } }
                            }.menuButton()
                        }
                    }
                }
                if let p = route.project {
                    GridRow { Text(""); Text("Linked to \((p as NSString).lastPathComponent)\(route.part.map { " › \($0)" } ?? ""): the domain shows on its card.").font(.caption).foregroundStyle(.secondary) }
                }
                GridRow {
                    Text("Security")
                    MenuPicker(options: TLSMode.allCases, selection: $route.tls) { $0.title }
                }
                if route.tls == .custom {
                    GridRow { Text("Certificate"); file(Binding(get: { route.certPath ?? "" }, set: { route.certPath = $0 }), "cert.pem or fullchain.pem") }
                    GridRow { Text("Key"); file(Binding(get: { route.keyPath ?? "" }, set: { route.keyPath = $0 }), "key.pem") }
                }
            }
            DisclosureGroup("More options", isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Send the domain as the Host header (local targets always get it)", isOn: $route.preserveHost)
                    Toggle("Accept any certificate from an HTTPS target (self-signed staging servers)", isOn: $route.insecureUpstream)
                    Toggle("On", isOn: $route.enabled)
                    Text("Paths: send part of the site elsewhere, such as /api to another port. The longest match wins.").font(.caption).foregroundStyle(.secondary)
                    ForEach(route.paths.indices, id: \.self) { i in
                        HStack {
                            TextInput("/api", text: $route.paths[i].prefix, monospaced: true).frame(width: 120)
                            TextInput("http://127.0.0.1:8100", text: $route.paths[i].target, monospaced: true)
                            IconButton("minus.circle", "Remove path") { route.paths.remove(at: i) }
                        }
                    }
                    Button { route.paths.append(PathRoute(prefix: "/api", target: "http://127.0.0.1:8100")) } label: { Label("Add Path", systemImage: "plus") }.secondaryAction().controlSize(.small)
                }.toggleStyle(.checkbox).padding(.top, 6)
            }
            if !route.domain.isEmpty, let p = problems.first { Text(p).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
            if let error { Text(error).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true) }
        } footer: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button(busy ? "Saving…" : isNew ? "Add" : "Save") { save() }.keyboardShortcut(.defaultAction).primaryAction().disabled(!problems.isEmpty || busy)
        }
        .frame(width: 600)
        .onAppear { advanced = !route.paths.isEmpty || route.insecureUpstream || !route.enabled }
    }

    private func file(_ b: Binding<String>, _ prompt: String) -> some View {
        HStack {
            TextInput(prompt, text: b, monospaced: true)
            Button("Choose…") {
                let p = NSOpenPanel(); p.canChooseDirectories = false; p.allowsMultipleSelection = false
                if p.runModal() == .OK, let u = p.url { b.wrappedValue = u.path }
            }.secondaryAction()
        }
    }

    private func save() {
        busy = true; error = nil
        let done: (String?) -> Void = { e in busy = false; if let e { error = e } else { dismiss() } }
        if isNew { store.add(route, done: done) } else { store.update(route, done: done) }
    }
}

/// The result of testing a domain, check by check, with the fix for the first problem.
struct DomainTestSheet: View {
    let test: DomainTest
    @ObservedObject var store: LocalDomainsStore
    let model: Model
    let openSetup: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "Test \(test.domain)", symbol: "stethoscope", subtitle: test.ok ? "Everything works." : test.fix ?? "Something needs attention.") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(test.checks) { c in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: c.state == .ok ? "checkmark.circle.fill" : c.state == .skipped ? "minus.circle" : "xmark.circle.fill")
                            .foregroundStyle(Color(nsColor: (c.state == .ok ? Tone.good : c.state == .skipped ? .neutral : .critical).color)).frame(width: Metrics.icon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).fontWeight(.medium)
                            Text(c.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            if c.state == .failed, let f = c.fix { Text(f).font(.callout).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                }
            }.card()
        } footer: {
            Button("Copy Report") { Format.copy(test.report) }.secondaryAction()
            if !test.ok {
                if let r = store.routes.first(where: { $0.domain == test.domain }), let root = r.project, let s = model.stacks.stacks.first(where: { $0.root == root }) {
                    Button("Start \(s.name)") { model.stacks.start(s, procs: model.live.snapshot?.procs ?? []); dismiss() }.startAction()
                }
                Button("Open Setup") { openSetup(); dismiss() }.secondaryAction()
            }
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).primaryAction()
        }
        .frame(width: 560)
    }
}

extension DomainTest: Identifiable { public var id: String { domain + checks.map(\.message).joined() } }
