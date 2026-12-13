import AppKit
import SwiftUI
import Engine

/// Local domains and the ports they reach. Reads the hosts file, Herd's proxies and the Docker labels Caddy and Traefik route by;
/// asks a running Caddy or Traefik for its routes on 127.0.0.1 only. At most every 15 seconds, while Overview or Ports is open.
@MainActor final class DomainStore: ObservableObject {
    @Published private(set) var all: [LocalDomain] = []
    /// A Caddy with its admin API on 127.0.0.1:2019 is running, so routes can be added straight away.
    @Published private(set) var caddyAPI = false
    /// Devtop's own domains (devtopd), merged in with the ones found elsewhere.
    var devtop: () -> [LocalDomain] = { [] }
    /// Devtop's local domains are set up, so a new name goes to devtopd, with HTTPS.
    var devtopReady: () -> Bool = { false }
    var addDevtop: (String, UInt16, @escaping (String?) -> Void) -> Void = { _, _, done in done("Local domains aren't set up.") }
    private var last = Date.distantPast, busy = false
    private var hostsText = ""
    private var procs: [Proc] = [], containers: [Container] = []
    /// Looks again straight after a change.
    func reload() { last = .distantPast; refresh(procs, containers: containers, force: true) }
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 1.5; c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    func on(_ port: UInt16) -> [LocalDomain] { Domains.on(port, all) }

    func refresh(_ procs: [Proc], containers: [Container], every s: Double = 15, force: Bool = false) {
        if Demo.on { if all != Demo.domains { all = Demo.domains }; caddyAPI = true; return }
        self.procs = procs; self.containers = containers
        guard !busy, force || -last.timeIntervalSinceNow >= s else { return }
        busy = true; last = Date()
        let caddy = procs.contains { $0.name.lowercased() == "caddy" && $0.listeners.contains { $0.port == 2019 } }
        let native: [UInt16] = procs.filter { $0.name.lowercased() == "traefik" }
            .flatMap { $0.listeners.map(\.port) }.filter { $0 != 80 && $0 != 443 }
        let docked: [UInt16] = containers.filter { $0.running && $0.image.lowercased().contains("traefik") }
            .compactMap { $0.published[8080] }
        let traefik = Set(native + docked)
        let mine = devtop()
        Task {
            let (text, files) = await Task.detached {
                let text = (try? String(contentsOfFile: Hosts.path, encoding: .utf8)) ?? ""
                let files = Domains.fromContainers(containers) + Domains.herdProxies(Herd.base + "/config/valet/Nginx")
                    + Domains.herdProxies(NSHomeDirectory() + "/.config/valet/Nginx")
                return (text, files)
            }.value
            var routes = files + mine
            if caddy, let d = await get(CaddyAdmin.address + "/config/") { routes += Domains.caddyConfig(d) }
            for p in traefik.sorted() {
                guard let r = await get("http://127.0.0.1:\(p)/api/http/routers"), let s = await get("http://127.0.0.1:\(p)/api/http/services") else { continue }
                routes += Domains.traefikAPI(routers: r, services: s); break
            }
            let merged = Domains.merge(hosts: Hosts.local(text), tlds: Domains.resolverTLDs(), routes: routes)
            hostsText = text
            if merged != all { all = merged }
            if caddyAPI != caddy { caddyAPI = caddy }
            busy = false
        }
    }

    private func get(_ url: String) async -> Data? {
        guard let u = URL(string: url), let (d, r) = try? await session.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }
    private func send(_ method: String, _ path: String, _ body: Any? = nil) async -> Bool {
        guard let u = URL(string: CaddyAdmin.address + path) else { return false }
        var r = URLRequest(url: u); r.httpMethod = method
        if let body { r.httpBody = try? JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        guard let (_, resp) = try? await session.data(for: r) else { return false }
        return (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // MARK: Adding and removing

    enum Plan { case devtop, caddy, labels(String, file: String?, proxy: String), hosts }

    /// How a name for this port would be set up, given what is running.
    func plan(_ name: String, server: Server, container: Container?, containers: [Container]) -> Plan {
        if devtopReady() { return .devtop }
        if caddyAPI { return .caddy }
        let n = name.lowercased(), running = containers.filter(\.running)
        let inner = container.flatMap { c in c.published.first { $0.value == server.port }?.key }
        let id = n.replacingOccurrences(of: ".", with: "-")
        if let proxy = running.first(where: { $0.image.lowercased().contains("caddy") }) {
            if let c = container, let inner {
                return .labels("labels:\n  caddy: http://\(n)\n  caddy.reverse_proxy: \"{{upstreams \(inner)}}\"", file: c.composeFile, proxy: "Caddy")
            }
            let used = Set(proxy.labels.keys.compactMap { k in k.hasPrefix("caddy_") ? Int(k.dropFirst(6).prefix { $0.isNumber }) : nil })
            let i = (0...).first { !used.contains($0) }!
            return .labels("labels:\n  caddy_\(i): http://\(n)\n  caddy_\(i).reverse_proxy: host.docker.internal:\(server.port)", file: proxy.composeFile, proxy: "Caddy")
        }
        if let proxy = running.first(where: { $0.image.lowercased().contains("traefik") }) {
            if let c = container, let inner {
                return .labels("labels:\n  traefik.enable: \"true\"\n  traefik.http.routers.\(id).rule: Host(`\(n)`)\n  traefik.http.routers.\(id).service: \(id)\n  traefik.http.services.\(id).loadbalancer.server.port: \"\(inner)\"", file: c.composeFile, proxy: "Traefik")
            }
            return .labels("http:\n  routers:\n    \(id):\n      rule: Host(`\(n)`)\n      service: \(id)\n  services:\n    \(id):\n      loadBalancer:\n        servers:\n          - url: http://host.docker.internal:\(server.port)", file: proxy.composeFile, proxy: "Traefik")
        }
        return .hosts
    }

    func resolves(_ name: String) -> Bool {
        Domains.resolves(name, hosts: Set(Hosts.local(hostsText).keys), tlds: Domains.resolverTLDs())
    }

    /// Adds the name: to the hosts file when this Mac doesn't resolve it yet, and as a Caddy route when Caddy's API is there.
    /// Returns what went wrong, or nil.
    func add(_ name: String, port: UInt16) async -> String? {
        let n = name.lowercased()
        guard Hosts.valid(n) else { return "\(name) isn't a valid host name." }
        if Demo.on { return "Demo mode: domains can't be changed." }
        if devtopReady() {
            let e: String? = await withCheckedContinuation { k in addDevtop(n, port) { k.resume(returning: $0) } }
            reload()
            return e
        }
        if !resolves(n) {
            let text = (try? String(contentsOfFile: Hosts.path, encoding: .utf8)) ?? hostsText
            if let e = await Self.writeHosts(Hosts.adding(n, port: port, to: text), reason: "add \(n) to /etc/hosts") { return e }
        }
        if caddyAPI {
            guard let config = await get(CaddyAdmin.address + "/config/") else { return "\(n) was added to /etc/hosts, but Caddy's admin API didn't answer." }
            let ok: Bool
            if let srv = CaddyAdmin.server(config) {
                ok = await send("PUT", "/config/apps/http/servers/\(srv)/routes/0", CaddyAdmin.route(n, port: port))
            } else {
                ok = await send("POST", "/config/apps/http/servers/devtop", ["listen": [":80"], "routes": [CaddyAdmin.route(n, port: port)]])
            }
            if !ok { return "\(n) was added to /etc/hosts, but Caddy didn't accept the route." }
        }
        reload()
        return nil
    }

    /// Takes away what Devtop added for the name: its Caddy route and its hosts-file lines.
    func remove(_ d: LocalDomain) async -> String? {
        if Demo.on { return "Demo mode: domains can't be changed." }
        if d.via == .caddy, d.ours, !(await send("DELETE", "/id/\(CaddyAdmin.id(d.name))")) { return "Caddy didn't remove the route for \(d.name)." }
        let text = (try? String(contentsOfFile: Hosts.path, encoding: .utf8)) ?? hostsText
        let without = Hosts.removing(d.name, from: text)
        if without != text, let e = await Self.writeHosts(without, reason: "remove \(d.name) from /etc/hosts") { return e }
        reload()
        return nil
    }

    /// Writes the hosts file through macOS's administrator prompt, then clears the DNS cache. Nil when it worked.
    static func writeHosts(_ text: String, reason: String) async -> String? {
        let tmp = NSTemporaryDirectory() + "devtop-hosts-\(UUID().uuidString)"
        guard (try? text.write(toFile: tmp, atomically: true, encoding: .utf8)) != nil else { return "Couldn't prepare the new hosts file." }
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let script = "do shell script \"/bin/cat \" & quoted form of \"\(tmp)\" & \" > /etc/hosts && /usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder\" with administrator privileges with prompt \"Devtop wants to \(reason).\""
        return await Task.detached {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", script]
            let err = Pipe(); p.standardError = err; p.standardOutput = Pipe()
            guard (try? p.run()) != nil else { return "Couldn't ask for permission to change /etc/hosts." }
            p.waitUntilExit()
            if p.terminationStatus == 0 { return nil }
            let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return e.contains("-128") ? "Nothing was changed." : "/etc/hosts wasn't changed: \(e.trimmingCharacters(in: .whitespacesAndNewlines))"
        }.value
    }

    /// A name to start from: the project's (or container's) name with the top-level domain the hosts file uses most.
    func suggestion(_ server: Server, container: Container?) -> String {
        let base = (container?.name ?? server.proc.project ?? server.proc.name).lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { $0.append($1) }.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let tlds = Hosts.local(hostsText).keys.compactMap { $0.split(separator: ".").last.map(String.init) }
        var counts: [String: Int] = [:]
        for t in tlds { counts[t, default: 0] += 1 }
        let tld = devtopReady() ? "test" : counts.max { $0.value < $1.value }?.key ?? "localhost"
        return (base.isEmpty ? "app" : base) + "." + tld
    }
}

/// The domains that reach one port, with adding and removing.
struct DomainSheet: View {
    let server: Server
    let model: Model
    @ObservedObject var store: DomainStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    @State private var note: String?
    var body: some View {
        let container = model.docker.container(server)
        let list = store.on(server.port)
        SheetFrame(title: "Domains for :\(server.port)", symbol: "link", subtitle: container?.name ?? server.proc.project ?? server.proc.label) {
            if list.isEmpty { Text("No local domain reaches this port yet.").foregroundStyle(.secondary) }
            else {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { Divider().padding(.vertical, 8) }
                        row(d)
                    }
                }.card()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Add a domain").font(.headline)
                HStack {
                    TextInput(store.devtopReady() ? "shop.test" : "shop.local", text: $name, onSubmit: add)
                    Button(busy ? "Adding…" : "Add", action: add).primaryAction().disabled(!Hosts.valid(name) || busy)
                }
                plan(container)
            }
            if let note { Text(note).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)).fixedSize(horizontal: false, vertical: true) }
        } footer: {
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        .frame(width: 540)
        .onAppear { if name.isEmpty { name = store.suggestion(server, container: container) } }
    }

    @ViewBuilder private func row(_ d: LocalDomain) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Button(d.url) { URL(string: d.url).map { _ = NSWorkspace.shared.open($0) } }.buttonStyle(.link).font(.body.monospaced())
                Text(d.source + (d.port == nil ? "" : d.port == server.port ? "" : " · reaches :\(d.port!)")).font(.caption).foregroundStyle(.secondary)
                if !d.resolves { Text("This Mac doesn't resolve this name yet.").font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
            }
            Spacer()
            if !d.resolves && d.via != .devtop {
                Button("Add to hosts") { run { await Self.fix(d, store) } }.secondaryAction().controlSize(.small).disabled(busy)
            }
            if d.ours && d.via != .devtop { Button("Remove") { run { await store.remove(d) } }.destructiveAction().controlSize(.small).disabled(busy) }
            if d.via == .devtop { Button("Manage") { dismiss(); model.show(.domains) }.secondaryAction().controlSize(.small) }
        }
    }
    private static func fix(_ d: LocalDomain, _ store: DomainStore) async -> String? {
        if Demo.on { return "Demo mode: domains can't be changed." }
        let text = (try? String(contentsOfFile: Hosts.path, encoding: .utf8)) ?? ""
        let e = await DomainStore.writeHosts(Hosts.adding(d.name, port: d.port, to: text), reason: "add \(d.name) to /etc/hosts")
        if e == nil { store.reload() }
        return e
    }

    @ViewBuilder private func plan(_ container: Container?) -> some View {
        let n = Hosts.valid(name) ? name.lowercased() : "the name"
        let hosts = Hosts.valid(name) && store.resolves(name) ? "" : "Adds \(n) to /etc/hosts (macOS asks for your password). "
        switch store.plan(name, server: server, container: container, containers: model.docker.containers) {
        case .devtop:
            caption("Devtop answers \(n) itself and sends it to :\(server.port), with HTTPS: https://\(n). Manage it in Domains.")
        case .caddy:
            caption(hosts + "Adds a route in the running Caddy, so http://\(n) opens :\(server.port). The route lasts until Caddy reloads its own config file.")
        case .hosts:
            caption(hosts + "No local proxy is running, so the address includes the port: http://\(n):\(server.port).")
        case let .labels(snippet, file, proxy):
            caption(hosts + "\(proxy) runs in Docker and routes by labels, which can't change on a running container. Add these\(snippet.hasPrefix("http:") ? " to Traefik's dynamic config file" : " to the compose file"), then run docker compose up -d:")
            Text(snippet).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .well()
            HStack {
                Button("Copy") { Format.copy(snippet) }.secondaryAction().controlSize(.small)
                if let file { Button("Open compose file") { NSWorkspace.shared.open(URL(fileURLWithPath: file)) }.secondaryAction().controlSize(.small) }
            }
        }
    }
    private func caption(_ t: String) -> some View { Text(t).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    private func add() {
        guard Hosts.valid(name), !busy else { return }
        let n = name, port = server.port
        run { await store.add(n, port: port) }
    }
    private func run(_ work: @escaping () async -> String?) {
        busy = true; note = nil
        Task { note = await work(); busy = false }
    }
}

/// The names on a server card, each opening in the browser, and a way to change them.
/// Ports with no name show "Add a domain" only when a name makes sense (dev servers and web ports, not databases).
struct DomainLine: View {
    let domains: [LocalDomain]
    var offerAdd = true
    let edit: () -> Void
    var body: some View {
        if let first = domains.first {
            HStack(spacing: 5) {
                Image(systemName: "link").font(.callout).foregroundStyle(Color.accentColor)
                ForEach(domains.prefix(2)) { d in
                    Button(d.name) { URL(string: d.url).map { _ = NSWorkspace.shared.open($0) } }
                        .buttonStyle(.link).font(.callout).lineLimit(1).help("\(d.url) · \(d.source)")
                }
                if domains.count > 2 { Text(verbatim: "+\(domains.count - 2)").font(.callout).foregroundStyle(.secondary).help(domains.dropFirst(2).map(\.name).joined(separator: ", ")) }
                if !first.resolves { Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)).help("This Mac doesn't resolve \(first.name) yet") }
                Spacer(minLength: 4)
                Button("Edit", action: edit).buttonStyle(.plain).font(.callout).foregroundStyle(.secondary).help("Domains for this port")
            }
        } else if offerAdd {
            Button(action: edit) { Label("Add a domain", systemImage: "link").font(.callout) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Give this port a name such as shop.local")
        } else {
            Color.clear.accessibilityHidden(true) // keeps the line's space, so every server card is the same height
        }
    }
}
