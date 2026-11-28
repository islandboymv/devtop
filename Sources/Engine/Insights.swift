import Foundation

public struct Insight: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case conflict, cpu, memory, orphan, duplicate, exposed, unregistered, runaway, leak, leftover, wrongPort }
    public let kind: Kind
    public let title: String
    public let text: String
    public let key: ProcKey
    public var port: UInt16 = 0
    public var id: String { "\(kind.rawValue):\(key.pid):\(key.start):\(port)" }
    public init(kind: Kind, title: String, text: String, key: ProcKey, port: UInt16 = 0) {
        self.kind = kind; self.title = title; self.text = text; self.key = key; self.port = port
    }
}

public enum DevServer {
    private static let services = ["postgres", "mysqld", "mariadbd", "redis-server", "mongod", "caddy", "nginx", "httpd", "java", "elasticsearch"]
    /// A listener a developer would think of as a server: project-owned, a language runtime, or a common local service.
    public static func matches(_ p: Proc) -> Bool {
        guard !p.listeners.isEmpty else { return false }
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
    public static func find(_ procs: [Proc], registry: PortRegistry? = nil) -> [Insight] {
        var out: [Insight] = []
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
        for p in dev where p.ppid == 1 && p.projectRoot != nil {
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
        for p in dev where p.projectRoot != nil && p.listeners.contains(where: { $0.address == "*" }) {
            out.append(.init(kind: .exposed, title: "\(p.project!) is open to the network",
                             text: "\(p.label) accepts connections from other devices on port \(ports(p)).", key: p.key))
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
    static func signIn(_ heading: String) -> Bool {
        let h = heading.lowercased()
        return ["redirect", "oauth", "oidc", "sso", "logto", "auth0", "keycloak", "sign-in", "login"].contains(where: h.contains)
    }
    private static func ports(_ p: Proc) -> String { Set(p.listeners.map(\.port)).sorted().map(String.init).joined(separator: ", ") }
}
