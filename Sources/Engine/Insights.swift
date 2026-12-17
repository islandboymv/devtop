import Foundation

public struct Insight: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case conflict, cpu, memory, orphan, duplicate, exposed, unregistered, runaway, leak, leftover, wrongPort, tunnel }
    public let kind: Kind
    public let title: String
    public let text: String
    public let key: ProcKey
    public var port: UInt16 = 0
    /// What it is about when that is more than one process, such as a project: it stays the same note, and stays dismissed, across restarts.
    public var subject: String?
    public var id: String { subject.map { "\(kind.rawValue):\($0)" } ?? "\(kind.rawValue):\(key.pid):\(key.start):\(port)" }
    public init(kind: Kind, title: String, text: String, key: ProcKey, port: UInt16 = 0, subject: String? = nil) {
        self.kind = kind; self.title = title; self.text = text; self.key = key; self.port = port; self.subject = subject
    }
}

public enum DevServer {
    private static let services = ["postgres", "mysqld", "mariadbd", "redis-server", "mongod", "caddy", "nginx", "httpd", "java", "elasticsearch", "ollama"]
    /// A listener a developer would think of as a server: project-owned, a language runtime, or a common local service.
    public static func matches(_ p: Proc) -> Bool {
        guard !p.listeners.isEmpty, !Ollama.isRunner(p) else { return false } // each loaded model's runner listens on a random port
        if isContainerHost(p) || isService(p) || RuntimeLabel.isRuntime(p.name) { return true }
        return p.projectRoot != nil && !Stop.isInteractive(p)
    }
    /// Docker's own plumbing. Stopping it would take down every container.
    public static func isContainerHost(_ p: Proc) -> Bool {
        let n = p.name.lowercased()
        return n.hasPrefix("com.docker") || n.hasPrefix("docker desktop") || n.hasPrefix("orbstack") || n == "limactl" || n == "colima" || n == "vpnkit-bridge"
    }
    public static func isService(_ p: Proc) -> Bool { services.contains(p.name.lowercased()) }
}

public enum Insights {
    /// `started`: the parts Devtop runs. After Devtop itself restarts they have no parent, and are still where they belong.
    public static func find(_ procs: [Proc], registry: PortRegistry? = nil, tunnels: [Tunnel] = [], started: Set<ProcKey> = []) -> [Insight] {
        var out = tunnelInsights(tunnels, procs)
        if let registry {
            for p in procs where !p.listeners.isEmpty {
                for port in Set(p.listeners.map(\.port)).sorted() {
                    if case .conflict(let o) = registry.status(p, port: port) {
                        out.append(.init(kind: .conflict, title: "\(p.project!) is using \(o)'s port",
                                         text: "Port \(port) is registered to \(o), but \(p.label) is listening on it.", key: p.key, port: port))
                    }
                }
            }
        }
        for p in procs {
            if let c = p.cpuAverage, c > 80 {
                out.append(.init(kind: .cpu, title: "\(p.label) is keeping the CPU busy",
                                 text: "Averaging \(Int(c))% of a core\(p.project.map { " in \($0)" } ?? "") over the last minute.", key: p.key))
            }
            if let g = p.memoryGrowth, g > 300 << 20, let m = p.memory, Double(g) > Double(m) * 0.3 {
                out.append(.init(kind: .memory, title: "\(p.label) is using more and more memory",
                                 text: "Up \(g >> 20) MB since the start of its recent history\(p.project.map { " in \($0)" } ?? ""). It may be leaking.", key: p.key))
            }
        }
        let dev = procs.filter { DevServer.matches($0) && !DevServer.isService($0) }
        for p in dev where p.ppid == 1 && p.projectRoot != nil && !started.contains(p.key) {
            out.append(.init(kind: .orphan, title: "\(p.label) has no terminal",
                             text: "It still holds port \(ports(p)) for \(p.project!), but whatever started it has exited.", key: p.key))
        }
        for (_, g) in Dictionary(grouping: dev.filter { $0.projectRoot != nil }, by: { "\($0.projectRoot!)|\($0.cwd)|\($0.label)" }) where g.count > 1 {
            // A server and its own worker are not duplicates.
            let pids = Set(g.map(\.pid)), tops = g.filter { !pids.contains($0.ppid) }.sorted { $0.key.start < $1.key.start }
            if tops.count > 1, let old = tops.first {
                out.append(.init(kind: .duplicate, title: "\(tops.count) copies of \(old.label) in \(old.project!)",
                                 text: "The oldest is on port \(ports(old)). You may only need one.", key: old.key))
            }
        }
        // One note for a project, however many of its servers are open.
        let open = dev.filter { $0.projectRoot != nil && $0.listeners.contains { $0.address == "*" } }
        for (root, g) in Dictionary(grouping: open, by: { $0.projectRoot! }).sorted(by: { $0.key < $1.key }) {
            var servers: [UInt16: Proc] = [:]
            for p in g.sorted(by: { $0.key.start < $1.key.start }) { for l in p.listeners where l.address == "*" && servers[l.port] == nil { servers[l.port] = p } }
            let ports = servers.keys.sorted()
            let each = ports.map { port -> String in
                let p = servers[port]!, folder = p.cwd.hasPrefix(root + "/") ? " in " + p.cwd.dropFirst(root.count + 1) : ""
                return "\(p.label)\(folder) on \(port)"
            }
            out.append(.init(kind: .exposed, title: "\(g[0].project!) is open to the network on port\(ports.count == 1 ? "" : "s") \(list(ports.map(String.init)))",
                             text: "Other devices on your network can reach \(list(each)). A phone needs that; to keep a server to this Mac, have it listen on 127.0.0.1.",
                             key: servers[ports[0]]!.key, subject: "\(root):\(ports.map(String.init).joined(separator: ","))"))
        }
        if let registry {
            // Apps whose sign-in redirect (OAuth / OIDC) is registered for one port break when they run on another.
            // Such ports are listed under a registry heading that mentions the identity provider or redirects.
            for (root, g) in Dictionary(grouping: dev.filter { $0.projectRoot != nil }, by: { $0.projectRoot! }) {
                let folder = (root as NSString).lastPathComponent
                let frozen = registry.ports(for: folder).filter { $0.service == "frontend" && Self.signIn($0.group) }
                guard let want = frozen.first?.port else { continue }
                let listening = Set(g.flatMap(\.listeners).map(\.port))
                guard !listening.contains(want), let p = g.first(where: { q in q.listeners.contains { registry.status(q, port: $0.port) == .unregistered } }),
                      let wrong = p.listeners.map(\.port).first(where: { registry.status(p, port: $0) == .unregistered }) else { continue }
                out.append(.init(kind: .wrongPort, title: "Sign-in will fail for \(folder)",
                                 text: "It is running on port \(wrong), but its sign-in redirect is registered for \(want). Restart it on \(want).", key: p.key, port: wrong))
            }
            for p in dev { for port in Set(p.listeners.map(\.port)).sorted() where registry.status(p, port: port) == .unregistered {
                out.append(.init(kind: .unregistered, title: "Port \(port) is not registered",
                                 text: "\(p.label) in \(p.project!) is using it, but it is missing from the port registry.", key: p.key, port: port))
            } }
        }
        return out
    }
    /// Anything reachable from the internet is worth knowing about, so tunnels always get an insight.
    static func tunnelInsights(_ tunnels: [Tunnel], _ procs: [Proc]) -> [Insight] {
        tunnels.map { t in
            let target = t.port.flatMap { port in procs.first { $0.key != t.key && $0.listeners.contains { $0.port == port } } }
            let what = target.map { p in p.project.map { "\(p.label) in \($0)" } ?? p.label }
            let forwards = what.map { " forwards it to \($0)" } ?? " forwards it"
            // Through a proxy that routes by name (Devtop's local domains), only the named site is reachable.
            if let host = t.host {
                let site = target.flatMap(\.project).map { "\(host) (\($0))" } ?? host
                return Insight(kind: .tunnel, title: t.url.map { "\(site) is public at \($0)" } ?? "\(site) is open to the internet",
                               text: "\(t.name) sends \(host) only: other sites on port \(t.port.map(String.init) ?? "?") can't be reached through it. Stop the tunnel when you are done.",
                               key: t.key, port: t.port ?? 0)
            }
            switch (t.port, t.url) {
            case let (port?, url?):
                return Insight(kind: .tunnel, title: "Port \(port) is public at \(url)",
                               text: "\(t.name)\(forwards). Anyone with the address can reach it; stop the tunnel when you are done.", key: t.key, port: port)
            case let (port?, nil):
                return Insight(kind: .tunnel, title: "Port \(port) is open to the internet",
                               text: "\(t.name)\(forwards). Its public address is in the tunnel's output.", key: t.key, port: port)
            case let (nil, url?):
                return Insight(kind: .tunnel, title: "\(t.name) is public at \(url)",
                               text: "It forwards to a service on this Mac. Stop the tunnel when you are done.", key: t.key)
            case (nil, nil):
                return Insight(kind: .tunnel, title: "\(t.name) is running",
                               text: "It can make services on this Mac reachable from the internet.", key: t.key)
            }
        }
    }
    static func signIn(_ heading: String) -> Bool {
        let h = heading.lowercased()
        return ["redirect", "oauth", "oidc", "sso", "logto", "auth0", "keycloak", "sign-in", "login"].contains(where: h.contains)
    }
    private static func list(_ a: [String]) -> String { a.count < 2 ? a.first ?? "" : a.dropLast().joined(separator: ", ") + " and " + a.last! }
    private static func ports(_ p: Proc) -> String { Set(p.listeners.map(\.port)).sorted().map(String.init).joined(separator: ", ") }
}
