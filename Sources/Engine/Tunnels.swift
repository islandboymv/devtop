import Foundation

/// A tunnel that makes a local port reachable from the internet (ngrok, cloudflared, Expose, localtunnel).
public struct Tunnel: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case ngrok, cloudflared, expose, localtunnel }
    public let kind: Kind
    public let key: ProcKey
    /// The local port it forwards to, when the command line or the tunnel's API says.
    public var port: UInt16?
    /// The public address, when it can be known without reading the tunnel's output.
    public var url: String?
    /// The Host header the tunnel sends (`--host-header api.shop.test`), so a proxy that routes by name answers for
    /// that one site only.
    public var host: String?
    public var id: String { "\(key.pid):\(key.start):\(port ?? 0):\(url ?? "")" }
    public var name: String {
        switch kind {
        case .ngrok: "ngrok"
        case .cloudflared: "Cloudflare Tunnel"
        case .expose: "Expose"
        case .localtunnel: "localtunnel"
        }
    }
    public init(kind: Kind, key: ProcKey, port: UInt16? = nil, url: String? = nil) {
        self.kind = kind; self.key = key; self.port = port; self.url = url
    }
}

public enum Tunnels {
    /// Devtop's own shares: quick links it started, and the connector for permanent links. Devtop lists those itself
    /// (with their addresses), so they aren't reported as unknown tunnels.
    public static func ownedByDevtop(_ p: Proc) -> Bool {
        p.command.contains("/Devtop/permanent-tunnel.yml") || p.ppid == getpid() && Bundle.main.bundleIdentifier?.contains("devtop") == true
    }

    /// Which tunnel a process is, from its name and command line.
    public static func kind(_ p: Proc) -> Tunnel.Kind? {
        let name = p.name.lowercased()
        if name == "ngrok" { return ownedByDevtop(p) ? nil : .ngrok }
        if name == "cloudflared" { return args(p).contains("tunnel") && !ownedByDevtop(p) ? .cloudflared : nil }
        if name == "expose" { return .expose }
        // Nearly every process is ruled out here, before its command line is taken apart.
        guard name == "php" || RuntimeLabel.isRuntime(p.name) else { return nil }
        let a = args(p)
        // Expose is a PHP archive (also behind `herd share`); localtunnel's `lt` is a Node script.
        if name == "php", let script = a.dropFirst().first(where: { !$0.hasPrefix("-") }), (script as NSString).lastPathComponent == "expose" { return .expose }
        if RuntimeLabel.isRuntime(p.name), let script = a.dropFirst().first(where: { !$0.hasPrefix("-") }) {
            let file = (script as NSString).lastPathComponent
            if file == "lt" || file == "lt.js" || script.contains("/localtunnel/") { return .localtunnel }
        }
        return nil
    }

    /// Tunnels found from command lines alone. `known` holds what the tunnels' local APIs reported, by process.
    public static func find(_ procs: [Proc], known: [ProcKey: [Tunnel]] = [:]) -> [Tunnel] {
        procs.flatMap { p -> [Tunnel] in
            guard let k = kind(p) else { return [] }
            let parsed = parse(p, kind: k)
            if let reported = known[p.key], !reported.isEmpty { return reported.map { var t = $0; t.host = t.host ?? parsed.host; return t } }
            return [parsed]
        }
    }

    /// The port and, where the command line names it, the public address.
    static func parse(_ p: Proc, kind k: Tunnel.Kind) -> Tunnel {
        let a = args(p)
        var t = Tunnel(kind: k, key: p.key)
        switch k {
        case .ngrok:
            // ngrok http 4000 | ngrok http localhost:4000 | ngrok http https://localhost:3000 --url=foo.ngrok.app
            if let i = a.firstIndex(where: { ["http", "tls", "tcp"].contains($0) }), let target = positional(a, after: i) {
                t.port = port(target, scheme: a[i])
            }
            if let u = value(a, "--url") ?? value(a, "--domain") ?? value(a, "--hostname") { t.url = u.contains("://") ? u : "https://" + u }
            // "rewrite" sends the target's own host, "preserve" the public one: neither names a site.
            if let h = value(a, "--host-header"), !["rewrite", "preserve"].contains(h) { t.host = h }
        case .cloudflared:
            // cloudflared tunnel --url http://localhost:4000 (quick tunnel). Named tunnels route from a config file.
            if let u = value(a, "--url") { t.port = port(u, scheme: "http") }
            if let h = value(a, "--hostname") { t.url = "https://" + h }
            t.host = value(a, "--http-host-header")
        case .expose:
            // expose share http://localhost:8000 --subdomain=shop
            if let i = a.firstIndex(of: "share"), let target = positional(a, after: i) { t.port = port(target, scheme: "http") }
        case .localtunnel:
            // lt --port 4000 --subdomain shop
            if let v = value(a, "--port") ?? value(a, "-p") { t.port = UInt16(v) }
            if let s = value(a, "--subdomain") ?? value(a, "-s"), value(a, "--host") == nil, value(a, "-h") == nil { t.url = "https://\(s).loca.lt" }
        }
        return t
    }

    // MARK: Local APIs

    /// Ports on 127.0.0.1 where a tunnel process answers questions about itself: ngrok's inspector, cloudflared's metrics server.
    public static func apiPorts(_ p: Proc) -> [UInt16] {
        guard let k = kind(p), k == .ngrok || k == .cloudflared else { return [] }
        return Set(p.listeners.filter { $0.address.hasPrefix("127.") || $0.address == "::1" || $0.address == "*" }.map(\.port)).sorted()
    }
    /// The path to ask on one of `apiPorts`.
    public static func apiPath(_ k: Tunnel.Kind) -> String { k == .ngrok ? "/api/tunnels" : "/quicktunnel" }

    /// ngrok's `/api/tunnels`: each tunnel's public URL and the local address it forwards to.
    public static func ngrokTunnels(_ data: Data, key: ProcKey) -> [Tunnel] {
        struct Body: Decodable { struct T: Decodable { let public_url: String; let config: C? }; struct C: Decodable { let addr: String? }; let tunnels: [T] }
        guard let b = try? JSONDecoder().decode(Body.self, from: data) else { return [] }
        return b.tunnels.map { Tunnel(kind: .ngrok, key: key, port: $0.config?.addr.flatMap { port($0, scheme: "http") }, url: $0.public_url) }
            .sorted { ($0.port ?? 0, $0.url ?? "") < ($1.port ?? 0, $1.url ?? "") }
    }
    /// cloudflared's `/quicktunnel`: `{"hostname":"name.trycloudflare.com"}`.
    public static func cloudflaredURL(_ data: Data) -> String? {
        struct Body: Decodable { let hostname: String }
        guard let h = (try? JSONDecoder().decode(Body.self, from: data))?.hostname, !h.isEmpty else { return nil }
        return "https://" + h
    }

    // MARK: Helpers

    static func args(_ p: Proc) -> [String] { p.command.split(separator: " ").map(String.init) }

    /// The first argument after `i` that is neither a flag nor a flag's value (`--domain x.dev 8080` gives 8080).
    static func positional(_ a: [String], after i: Int) -> String? {
        var j = i + 1
        while j < a.count {
            let s = a[j]
            if s.hasPrefix("-") { j += s.contains("=") ? 1 : 2; continue }
            return s
        }
        return nil
    }

    /// `--flag value` or `--flag=value`.
    static func value(_ a: [String], _ flag: String) -> String? {
        for (i, s) in a.enumerated() {
            if s.hasPrefix(flag + "=") { return String(s.dropFirst(flag.count + 1)) }
            if s == flag, i + 1 < a.count, !a[i + 1].hasPrefix("-") { return a[i + 1] }
        }
        return nil
    }

    /// The port in "4000", "localhost:4000", "http://127.0.0.1:4000/" or "site.test" (80, or 443 for https).
    static func port(_ target: String, scheme: String) -> UInt16? {
        if let n = UInt16(target) { return n }
        let s = target.contains("://") ? target : "\(scheme == "tls" ? "https" : "http")://" + target
        guard let c = URLComponents(string: s), c.host?.isEmpty == false else { return nil }
        if let p = c.port { return UInt16(exactly: p) }
        return c.scheme == "https" ? 443 : 80
    }
}
