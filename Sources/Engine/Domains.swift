import Foundation

/// A local name such as `shop.local` or `mail.test` and the port it ends up at on this Mac.
/// Found in the hosts file, in a reverse proxy's routes (Caddy, Traefik, Herd) and in the Docker labels those proxies read.
public struct LocalDomain: Sendable, Hashable, Identifiable {
    public enum Via: String, Sendable { case hosts, caddy, traefik, herd, devtop }
    public let name: String
    public let via: Via
    /// The port on this Mac the name reaches in the end, when it is published or a local process.
    public var port: UInt16?
    /// The port the proxy listens on (80 or 443) when the name goes through one.
    public var proxyPort: UInt16?
    /// The container the route points at, for routes read from Docker labels.
    public var container: String?
    public var secure = false
    /// This Mac resolves the name to itself (hosts file, `.localhost`, or a resolver for its top-level domain).
    public var resolves = true
    /// Devtop added it, so Devtop can take it away again.
    public var ours = false
    public var id: String { "\(via.rawValue):\(name):\(port ?? 0):\(container ?? "")" }
    public var url: String {
        let p = proxyPort ?? port
        let plain = p == nil || p == 80 || (secure && p == 443)
        return "\(secure ? "https" : "http")://\(name)\(plain ? "" : ":\(p!)")"
    }
    public var source: String {
        switch via {
        case .hosts: "hosts file"
        case .caddy: container == nil ? "Caddy" : "Caddy label on \(container!)"
        case .traefik: container == nil ? "Traefik" : "Traefik label on \(container!)"
        case .herd: "Herd proxy"
        case .devtop: secure ? "Devtop, HTTPS" : "Devtop"
        }
    }
    public init(name: String, via: Via, port: UInt16? = nil, proxyPort: UInt16? = nil, container: String? = nil, secure: Bool = false, resolves: Bool = true, ours: Bool = false) {
        self.name = name; self.via = via; self.port = port; self.proxyPort = proxyPort; self.container = container
        self.secure = secure; self.resolves = resolves; self.ours = ours
    }
}

/// Reading and changing the hosts file. Devtop marks its own lines so it only ever removes those.
public enum Hosts {
    public static let path = "/etc/hosts"
    public static let marker = "# devtop"
    public struct Entry: Sendable, Equatable { public let address: String, names: [String], comment: String }

    public static func parse(_ text: String) -> [Entry] {
        text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            let parts = line.split(separator: "#", maxSplits: 1)
            guard let body = parts.first, !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") else { return nil }
            let words = body.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard words.count > 1 else { return nil }
            return Entry(address: words[0], names: words.dropFirst().map { $0.lowercased() }, comment: parts.count > 1 ? "#" + parts[1] : "")
        }
    }
    static func loopback(_ a: String) -> Bool { a.hasPrefix("127.") || a == "::1" }
    /// Names this Mac resolves to itself through the hosts file, with the port Devtop noted for its own entries.
    public static func local(_ text: String) -> [String: (ours: Bool, port: UInt16?)] {
        var out: [String: (ours: Bool, port: UInt16?)] = [:]
        for e in parse(text) where loopback(e.address) {
            let ours = e.comment.hasPrefix(marker)
            let port = ours ? e.comment.split(separator: ":").last.flatMap { UInt16($0.trimmingCharacters(in: .whitespaces)) } : nil
            for n in e.names where !["localhost", "broadcasthost", "ip6-localhost", "ip6-loopback"].contains(n) {
                if let o = out[n], o.ours, !ours { continue }
                out[n] = (ours, port ?? out[n]?.port)
            }
        }
        return out
    }
    /// The hosts file with `name` pointing at this Mac, for IPv4 and IPv6 (a `.local` name otherwise waits seconds for Bonjour).
    public static func adding(_ name: String, port: UInt16?, to text: String) -> String {
        let n = name.lowercased(), note = marker + (port.map { " :\($0)" } ?? "")
        var t = removing(n, from: text)
        if !t.hasSuffix("\n") && !t.isEmpty { t += "\n" }
        return t + "127.0.0.1\t\(n)\t\(note)\n::1\t\(n)\t\(note)\n"
    }
    /// The hosts file without the lines Devtop added for `name`. Other lines are left exactly as they were.
    public static func removing(_ name: String, from text: String) -> String {
        let n = name.lowercased()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            guard line.contains(marker), let e = parse(String(line)).first else { return true }
            return !(e.names == [n])
        }
        return lines.joined(separator: "\n")
    }
    /// Whether a name is a sensible local host name.
    public static func valid(_ name: String) -> Bool {
        let n = name.lowercased()
        guard n.count <= 253, n.contains("."), !n.hasPrefix("."), !n.hasSuffix(".") else { return false }
        return n.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { l in
            !l.isEmpty && l.count <= 63 && !l.hasPrefix("-") && !l.hasSuffix("-") && l.allSatisfy { $0.isLetter && $0.isASCII || $0.isNumber || $0 == "-" }
        }
    }
}

public enum Domains {
    /// Top-level domains this Mac sends to a local DNS server (`/etc/resolver/test` from Herd or Valet, for example).
    public static func resolverTLDs(_ dir: String = "/etc/resolver") -> Set<String> {
        let fm = FileManager.default
        return Set(((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { f in
            guard let t = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8) else { return false }
            return t.split(separator: "\n").contains { $0.hasPrefix("nameserver") && ($0.contains("127.0.0.1") || $0.contains("::1")) }
        }.map { $0.lowercased() })
    }
    public static func resolves(_ name: String, hosts: Set<String>, tlds: Set<String>) -> Bool {
        let n = name.lowercased()
        return hosts.contains(n) || n == "localhost" || n.hasSuffix(".localhost") || tlds.contains { n == $0 || n.hasSuffix("." + $0) }
    }

    // MARK: Docker labels

    /// A route read from one container's labels: the names, and either a port inside that container or an address on the Mac.
    public struct Route: Sendable, Equatable {
        public var names: [String], containerPort: UInt16?, hostPort: UInt16?, secure: Bool
    }
    static func port(in address: String) -> UInt16? { address.split(separator: ":").last.flatMap { UInt16($0.filter(\.isNumber)) } }
    static func hostTarget(_ address: String) -> Bool {
        ["host.docker.internal", "localhost", "127.0.0.1", "host.orb.internal", "host.lima.internal"].contains { address.contains($0) }
    }

    /// caddy-docker-proxy: `caddy: http://a.local, b.local` with `caddy.reverse_proxy: {{upstreams 8025}}`, also numbered as `caddy_1`.
    public static func caddyRoutes(_ labels: [String: String]) -> [Route] {
        let prefixes = labels.keys.filter { $0 == "caddy" || ($0.hasPrefix("caddy_") && !$0.dropFirst(6).contains(".")) }
        return prefixes.sorted().compactMap { pre in
            guard let site = labels[pre] else { return nil }
            let addresses = site.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let names = addresses.map { a -> String in
                var h = a.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: "")
                if let c = h.firstIndex(of: ":") { h = String(h[..<c]) }
                return h.lowercased()
            }.filter { !$0.isEmpty && !$0.hasPrefix("*") }
            guard !names.isEmpty else { return nil }
            let secure = !addresses.allSatisfy { $0.hasPrefix("http://") || $0.hasSuffix(":80") }
            var r = Route(names: names, containerPort: nil, hostPort: nil, secure: secure)
            if let up = labels[pre + ".reverse_proxy"] {
                if up.contains("{{") { r.containerPort = up.split(separator: " ").compactMap { UInt16($0.filter(\.isNumber)) }.first ?? 80 }
                else if hostTarget(up) { r.hostPort = port(in: up.split(separator: " ").first.map(String.init) ?? up) }
            }
            return r
        }
    }

    /// Traefik: `traefik.http.routers.<r>.rule: Host(`a.local`)` and `traefik.http.services.<s>.loadbalancer.server.port: 8080`.
    public static func traefikRoutes(_ labels: [String: String]) -> [Route] {
        guard labels["traefik.enable"]?.lowercased() != "false" else { return [] }
        let routers = Set(labels.keys.compactMap { k -> String? in
            guard k.hasPrefix("traefik.http.routers."), k.hasSuffix(".rule") else { return nil }
            return String(k.dropFirst("traefik.http.routers.".count).dropLast(".rule".count))
        })
        let services = Dictionary(labels.compactMap { k, v -> (String, UInt16)? in
            guard k.hasPrefix("traefik.http.services."), k.lowercased().hasSuffix(".loadbalancer.server.port"), let p = UInt16(v) else { return nil }
            return (String(k.dropFirst("traefik.http.services.".count).split(separator: ".").first ?? ""), p)
        }, uniquingKeysWith: { a, _ in a })
        return routers.sorted().compactMap { r in
            let names = hosts(inRule: labels["traefik.http.routers.\(r).rule"] ?? "")
            guard !names.isEmpty else { return nil }
            let entry = labels["traefik.http.routers.\(r).entrypoints"]?.lowercased() ?? ""
            let secure = labels["traefik.http.routers.\(r).tls"]?.lowercased() == "true" || entry.contains("websecure") || entry.contains("https")
            let svc = labels["traefik.http.routers.\(r).service"]
            return Route(names: names, containerPort: svc.flatMap { services[$0] } ?? (services.count == 1 ? services.first!.value : nil), hostPort: nil, secure: secure)
        }
    }
    /// The names in a Traefik rule such as ``Host(`a.local`) || Host(`b.local`, `c.local`)``.
    public static func hosts(inRule rule: String) -> [String] {
        var out: [String] = [], rest = Substring(rule)
        while let r = rest.range(of: "Host(") {
            let after = rest[r.upperBound...]
            guard let close = after.firstIndex(of: ")") else { break }
            out += after[..<close].split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " `\"'")).lowercased() }.filter { !$0.isEmpty }
            rest = after[close...]
        }
        return out
    }

    /// Routes from every running container's labels. A route to a container port lands on the port it's published on, if any;
    /// it always shows on the proxy's own port.
    public static func fromContainers(_ containers: [Container]) -> [LocalDomain] {
        let running = containers.filter(\.running)
        func proxy(_ match: (Container) -> Bool) -> (http: UInt16?, https: UInt16?) {
            guard let c = running.first(where: match) else { return (nil, nil) }
            return (c.published[80] ?? c.ports.first { $0 == 80 || $0 == 8080 }, c.published[443] ?? c.ports.first { $0 == 443 || $0 == 8443 })
        }
        let caddy = proxy { $0.image.lowercased().contains("caddy") }
        let traefik = proxy { $0.image.lowercased().contains("traefik") }
        var out: [LocalDomain] = []
        for c in running {
            for (via, routes, p) in [(LocalDomain.Via.caddy, caddyRoutes(c.labels), caddy), (.traefik, traefikRoutes(c.labels), traefik)] {
                for r in routes {
                    let target = r.hostPort ?? r.containerPort.flatMap { c.published[$0] }
                    for n in r.names {
                        out.append(LocalDomain(name: n, via: via, port: target, proxyPort: r.secure ? (p.https ?? p.http) : p.http, container: r.hostPort == nil ? c.name : nil, secure: r.secure))
                    }
                }
            }
        }
        return out
    }

    // MARK: Proxy APIs

    /// Routes from Caddy's admin API (`GET /config/`): host matchers and the local ports their reverse_proxy dials.
    public static func caddyConfig(_ data: Data) -> [LocalDomain] {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = ((j["apps"] as? [String: Any])?["http"] as? [String: Any])?["servers"] as? [String: Any] else { return [] }
        var out: [LocalDomain] = []
        for case let s as [String: Any] in servers.values {
            let listen = (s["listen"] as? [String] ?? []).compactMap { port(in: $0) }
            let httpOnly = !listen.isEmpty && listen.allSatisfy { $0 != 443 }
            func walk(_ routes: [[String: Any]], _ names: [String]) {
                for r in routes {
                    let here = (r["match"] as? [[String: Any]] ?? []).flatMap { $0["host"] as? [String] ?? [] }.map { $0.lowercased() }
                    let ns = here.isEmpty ? names : here
                    let ours = (r["@id"] as? String)?.hasPrefix("devtop-") == true
                    for h in r["handle"] as? [[String: Any]] ?? [] {
                        if h["handler"] as? String == "subroute" { walk(h["routes"] as? [[String: Any]] ?? [], ns) }
                        guard h["handler"] as? String == "reverse_proxy" else { continue }
                        let dials = (h["upstreams"] as? [[String: Any]] ?? []).compactMap { $0["dial"] as? String }
                        let target = dials.first { hostTarget($0) || !$0.contains(".") }.flatMap { port(in: $0) }
                        for n in ns where !n.hasPrefix("*") {
                            out.append(LocalDomain(name: n, via: .caddy, port: target, proxyPort: httpOnly ? listen.first : 443, secure: !httpOnly, ours: ours))
                        }
                    }
                }
            }
            walk(s["routes"] as? [[String: Any]] ?? [], [])
        }
        return out
    }

    /// Routes from Traefik's API (`/api/http/routers` and `/api/http/services`). Docker-provided routers are skipped:
    /// their labels say more (which container, which published port).
    public static func traefikAPI(routers: Data, services: Data) -> [LocalDomain] {
        guard let rs = try? JSONSerialization.jsonObject(with: routers) as? [[String: Any]] else { return [] }
        let ss = (try? JSONSerialization.jsonObject(with: services) as? [[String: Any]]) ?? []
        var target: [String: UInt16] = [:]
        for s in ss {
            guard let name = s["name"] as? String else { continue }
            let urls = ((s["loadBalancer"] as? [String: Any])?["servers"] as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }
            if let u = urls.first(where: hostTarget), let p = URLComponents(string: u)?.port.flatMap({ UInt16(exactly: $0) }) { target[name] = p }
        }
        return rs.flatMap { r -> [LocalDomain] in
            guard (r["provider"] as? String) != "docker", let rule = r["rule"] as? String, let svc = r["service"] as? String else { return [] }
            let key = svc.contains("@") ? svc : svc + "@" + (r["provider"] as? String ?? "")
            let secure = r["tls"] != nil
            return hosts(inRule: rule).map { LocalDomain(name: $0, via: .traefik, port: target[key] ?? target[svc], secure: secure) }
        }
    }

    /// Herd and Valet proxies (`herd proxy shop http://localhost:4000`): an nginx file per site whose proxy_pass names a local port.
    public static func herdProxies(_ dir: String) -> [LocalDomain] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted().compactMap { f in
            guard let t = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8),
                  let r = t.range(of: #"proxy_pass\s+https?://(127\.0\.0\.1|localhost|\[::1\]):(\d+)"#, options: .regularExpression),
                  let p = port(in: String(t[r])) else { return nil }
            let secure = t.contains("listen 443") || t.contains("listen 127.0.0.1:443")
            return LocalDomain(name: f.lowercased(), via: .herd, port: p, proxyPort: secure ? 443 : 80, secure: secure)
        }
    }

    /// Everything known, with hosts-file names that no route explains kept only when Devtop noted their port.
    public static func merge(hosts: [String: (ours: Bool, port: UInt16?)], tlds: Set<String>, routes: [LocalDomain]) -> [LocalDomain] {
        var out: [LocalDomain] = [], seen = Set<String>()
        for var d in routes {
            d.resolves = resolves(d.name, hosts: Set(hosts.keys), tlds: tlds)
            guard seen.insert(d.id).inserted else { continue }
            out.append(d)
        }
        let routed = Set(out.map(\.name))
        for (n, h) in hosts where h.ours && !routed.contains(n) {
            out.append(LocalDomain(name: n, via: .hosts, port: h.port, ours: true))
        }
        return out.sorted { ($0.name, $0.via.rawValue) < ($1.name, $1.via.rawValue) }
    }

    /// Domains that belong on a port's card: names that end at it first, then every name a proxy listening on it routes.
    public static func on(_ port: UInt16, _ all: [LocalDomain]) -> [LocalDomain] {
        var seen = Set<String>()
        return (all.filter { $0.port == port } + all.filter { $0.port != port && $0.proxyPort == port }).filter { seen.insert($0.name).inserted }
    }
}

/// Changing routes in a running Caddy through its admin API. Routes Devtop adds carry an `@id` starting with `devtop-`.
public enum CaddyAdmin {
    public static let address = "http://127.0.0.1:2019"
    public static func id(_ name: String) -> String { "devtop-" + name.lowercased().replacingOccurrences(of: ".", with: "-") }
    public static func route(_ name: String, port: UInt16) -> [String: Any] {
        ["@id": id(name), "match": [["host": [name.lowercased()]]], "terminal": true,
         "handle": [["handler": "reverse_proxy", "upstreams": [["dial": "127.0.0.1:\(port)"]]]]]
    }
    /// The server to add to: the one listening on port 80, else any.
    public static func server(_ config: Data) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: config) as? [String: Any],
              let servers = ((j["apps"] as? [String: Any])?["http"] as? [String: Any])?["servers"] as? [String: Any] else { return nil }
        let names = servers.keys.sorted()
        return names.first { n in ((servers[n] as? [String: Any])?["listen"] as? [String] ?? []).contains { Domains.port(in: $0) == 80 } } ?? names.first
    }
}
