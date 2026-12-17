import Foundation

// Local domains: names such as `shop.test` that Devtop's own proxy (devtopd) answers, with HTTPS from Devtop's certificate
// authority. The types here are shared by the app, the command-line tool and devtopd; the networking lives in LocalDomains.

/// Where local domains keep their files and which addresses they use.
public enum LocalDomainsConfig {
    public static let label = "io.github.islandboymv.devtop.domains"
    public static let helperLabel = "io.github.islandboymv.devtop.helper"
    /// devtopd's own folder: routes, certificates, its socket and log. `DEVTOP_DOMAINS_DIR` moves it (tests, demo mode).
    public static var directory: String {
        ProcessInfo.processInfo.environment["DEVTOP_DOMAINS_DIR"] ?? Paths.support + "/Domains"
    }
    /// Unix socket paths are limited to 104 bytes, so tests with deep folders set `DEVTOP_DOMAINS_SOCKET`.
    public static var socket: String { ProcessInfo.processInfo.environment["DEVTOP_DOMAINS_SOCKET"] ?? directory + "/devtopd.sock" }
    public static var routesFile: String { directory + "/routes.json" }
    public static var settingsFile: String { directory + "/settings.json" }
    public static var certificates: String { directory + "/Certificates" }
    public static var caCertificate: String { certificates + "/devtop-local-ca.pem" }
    public static var caKey: String { certificates + "/devtop-local-ca-key.pem" }
    public static var log: String { Paths.logs + "/devtopd.log" }
    public static var agentPlist: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    public static let caName = "Devtop Local CA"
    /// A built-in name that always answers with a status page, used by Setup's checks.
    public static let statusDomain = "devtop.test"
}

/// Ports and addresses devtopd listens on. The defaults avoid the usual dev-server ranges; Settings can change them.
public struct LocalDomainsSettings: Codable, Hashable, Sendable {
    /// The loopback address Devtop's names resolve to. Ports 80 and 443 on it are forwarded to the proxy, so whatever already
    /// listens on 127.0.0.1:80 (Herd, Valet, a Caddy container) keeps working.
    public var address = "127.77.0.1"
    public var httpPort: UInt16 = 8180
    public var httpsPort: UInt16 = 8143
    public var dnsPort: UInt16 = 8153
    /// Extra DNS servers for names devtopd doesn't own; empty uses the ones in /etc/resolv.conf.
    public var upstreams: [String] = []
    public init() {}
    public static func load(_ path: String = LocalDomainsConfig.settingsFile) -> LocalDomainsSettings {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }
    public func save(_ path: String = LocalDomainsConfig.settingsFile) throws {
        try JSONFile.write(self, to: path)
    }
}

/// How a domain is served over HTTPS.
public enum TLSMode: String, Codable, Sendable, CaseIterable {
    /// HTTP only.
    case none
    /// A certificate from Devtop's own certificate authority, made and renewed automatically.
    case local
    /// A certificate and key the person chose (mkcert's, or a real one).
    case custom
    public var title: String {
        switch self { case .none: "HTTP only"; case .local: "Local HTTPS"; case .custom: "Your own certificate" }
    }
}

/// Part of a domain's traffic sent somewhere else, by path prefix: `/api` → `http://127.0.0.1:8100`.
public struct PathRoute: Codable, Hashable, Sendable {
    public var prefix: String
    public var target: String
    public init(prefix: String, target: String) { self.prefix = prefix; self.target = target }
}

/// One name Devtop answers, and where its traffic goes.
public struct DomainRoute: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// `shop.test`, `*.shop.test` (one extra label), or any other name such as `admin.example.com`.
    public var domain: String
    /// `http://127.0.0.1:4000`, `https://staging.example.com`, `http://192.168.1.20:9000`.
    public var target: String
    public var paths: [PathRoute]
    /// Off keeps the settings but stops answering for the name.
    public var enabled: Bool
    public var tls: TLSMode
    public var certPath: String?
    public var keyPath: String?
    /// Send the name the browser asked for as the Host header, instead of the target's host. Always on for local targets.
    public var preserveHost: Bool
    /// Accept any certificate from an HTTPS target (self-signed staging servers).
    public var insecureUpstream: Bool
    /// The project folder this domain belongs to, and which part of its stack it reaches; nil for a standalone domain.
    public var project: String?
    public var part: String?
    public var created: Date
    public var updated: Date

    public init(id: String = UUID().uuidString.lowercased(), domain: String, target: String, paths: [PathRoute] = [], enabled: Bool = true,
                tls: TLSMode = .local, certPath: String? = nil, keyPath: String? = nil, preserveHost: Bool = false,
                insecureUpstream: Bool = false, project: String? = nil, part: String? = nil, created: Date = Date(), updated: Date = Date()) {
        self.id = id; self.domain = DomainName.normalize(domain); self.target = target; self.paths = paths; self.enabled = enabled
        self.tls = tls; self.certPath = certPath; self.keyPath = keyPath; self.preserveHost = preserveHost
        self.insecureUpstream = insecureUpstream; self.project = project; self.part = part; self.created = created; self.updated = updated
    }

    public var secure: Bool { tls != .none }
    public var isWildcard: Bool { domain.hasPrefix("*.") }
    /// The name a browser opens: the domain itself, or `app.<suffix>` for a wildcard.
    public var sampleHost: String { isWildcard ? "app." + domain.dropFirst(2) : domain }
    /// The address to open, without a port when ports 80 and 443 are forwarded.
    public func url(_ s: LocalDomainsSettings, forwarded: Bool) -> String {
        let port = forwarded ? nil : (secure ? s.httpsPort : s.httpPort)
        return "\(secure ? "https" : "http")://\(sampleHost)\(port.map { ":\($0)" } ?? "")"
    }
    /// The port on this Mac the target is, when it is local.
    public var localPort: UInt16? {
        guard let u = URLComponents(string: target), let h = u.host, DomainName.isLoopback(h) else { return nil }
        return u.port.flatMap { UInt16(exactly: $0) } ?? (u.scheme == "https" ? 443 : 80)
    }
    /// The target for a request path: the longest matching path prefix, else the domain's own target.
    public func target(forPath path: String) -> String {
        let p = path.isEmpty ? "/" : path
        let m = paths.filter { r in r.prefix == "/" || p == r.prefix || p.hasPrefix(r.prefix.hasSuffix("/") ? r.prefix : r.prefix + "/") }
        return m.max { $0.prefix.count < $1.prefix.count }?.target ?? target
    }

    /// Everything wrong with the route, worded for people; empty when it can be saved.
    public func problems() -> [String] {
        var out: [String] = []
        if !DomainName.valid(domain, wildcard: true) { out.append("Enter a valid domain such as app.test or *.app.test.") }
        if !Self.validTarget(target) { out.append("Enter where traffic goes as an http:// or https:// address, such as http://127.0.0.1:3000.") }
        for p in paths {
            if !p.prefix.hasPrefix("/") || p.prefix.contains("?") || p.prefix.contains("#") { out.append("Path \(p.prefix) should start with / and have no ? or #.") }
            if !Self.validTarget(p.target) { out.append("Path \(p.prefix) needs an http:// or https:// address.") }
        }
        if tls == .custom && ((certPath ?? "").isEmpty || (keyPath ?? "").isEmpty) { out.append("Choose both the certificate and its key.") }
        return out
    }
    public static func validTarget(_ t: String) -> Bool {
        guard let u = URLComponents(string: t), let s = u.scheme?.lowercased(), s == "http" || s == "https", let h = u.host, !h.isEmpty else { return false }
        return true
    }
}

public enum DomainName {
    /// Lower case, no port, no trailing dot.
    public static func normalize(_ host: String) -> String {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.hasPrefix("[") { return h } // IPv6 literal
        if let c = h.lastIndex(of: ":") { h = String(h[..<c]) }
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }
    public static func isLoopback(_ h: String) -> Bool {
        let n = h.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return n == "localhost" || n == "::1" || n.hasPrefix("127.")
    }
    /// Two or more labels of letters, digits and hyphens; `*.` in front only when wildcards are allowed. IP addresses are refused.
    public static func valid(_ name: String, wildcard: Bool = false) -> Bool {
        var n = normalize(name)
        if wildcard, n.hasPrefix("*.") { n.removeFirst(2) }
        guard n.count <= 253, !n.contains("*"), n.split(separator: ".").count >= 2, !n.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return false }
        return n.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { l in
            !l.isEmpty && l.count <= 63 && !l.hasPrefix("-") && !l.hasSuffix("-") && l.allSatisfy { ($0.isLetter || $0.isNumber) && $0.isASCII || $0 == "-" }
        }
    }
    /// The route a host reaches: an exact name first, then a wildcard that covers exactly one more label.
    public static func match(_ host: String, in routes: [DomainRoute]) -> DomainRoute? {
        let h = normalize(host)
        let on = routes.filter(\.enabled)
        if let r = on.first(where: { $0.domain == h }) { return r }
        return on.filter(\.isWildcard).sorted { $0.domain < $1.domain }.first { r in
            let suffix = r.domain.dropFirst(1) // ".shop.test"
            guard h.hasSuffix(suffix) else { return false }
            let label = h.dropLast(suffix.count)
            return !label.isEmpty && !label.contains(".")
        }
    }
    /// The resolver file name that sends a domain to devtopd: the domain itself, or the part after `*.`.
    public static func resolverName(_ domain: String) -> String { domain.hasPrefix("*.") ? String(domain.dropFirst(2)) : domain }
    /// A suggestion for a project: its folder name, made into a label, with `.test`.
    public static func suggestion(_ folder: String, tld: String = "test") -> String {
        let base = (folder as NSString).lastPathComponent.lowercased()
        var label = String(base.map { $0.isLetter && $0.isASCII || $0.isNumber ? $0 : "-" })
        while label.contains("--") { label = label.replacingOccurrences(of: "--", with: "-") }
        label = label.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return (label.isEmpty ? "app" : String(label.prefix(63))) + "." + tld
    }
    /// Domains from free text: separated by spaces, commas, semicolons or new lines; lower case, without repeats.
    public static func list(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { " ,;\n\t".contains($0) }).map { normalize(String($0)) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// One request through the proxy, for Activity.
public struct AccessEntry: Codable, Hashable, Sendable {
    public var time: Date
    public var domain: String
    public var route: String?
    public var method: String
    public var path: String
    public var status: Int
    public var millis: Int
    public var error: String?
    public var secure: Bool
    /// Names the full exchange (headers and bodies) devtopd keeps for recent requests; nil from older daemons.
    public var id: String?
    /// It came in through a public link (Cloudflare or ngrok) rather than from this Mac.
    public var tunnel: Bool?
    /// The public address the visitor used, when the tunnel said it: shop.example.com.
    public var publicHost: String?
    /// What was asked for: the public address, or the local domain.
    public var asked: String { publicHost ?? domain }
    public init(time: Date, domain: String, route: String?, method: String, path: String, status: Int, millis: Int, error: String?, secure: Bool, id: String? = nil) {
        self.time = time; self.domain = domain; self.route = route; self.method = method; self.path = path
        self.status = status; self.millis = millis; self.error = error; self.secure = secure; self.id = id
    }
}

/// One request through the proxy in full, for the request inspector: both sets of headers and the start of each
/// body. Kept in devtopd's memory only, for the most recent requests.
public struct Exchange: Codable, Hashable, Sendable {
    public struct Body: Codable, Hashable, Sendable {
        public var text: String?      // when it reads as text
        public var bytes: Int         // the full size, even when only the start is kept
        public var contentType: String?
        public var truncated: Bool { text.map { $0.utf8.count < bytes } ?? false }
        public init(text: String?, bytes: Int, contentType: String?) { self.text = text; self.bytes = bytes; self.contentType = contentType }
    }
    public var entry: AccessEntry
    public var upstream: String?
    public var requestHeaders: [[String]]
    public var responseHeaders: [[String]]
    public var requestBody: Body?
    public var responseBody: Body?
    public init(entry: AccessEntry, upstream: String?, requestHeaders: [[String]], responseHeaders: [[String]], requestBody: Body?, responseBody: Body?) {
        self.entry = entry; self.upstream = upstream; self.requestHeaders = requestHeaders; self.responseHeaders = responseHeaders
        self.requestBody = requestBody; self.responseBody = responseBody
    }

    /// The request as a curl command, to run again from Terminal.
    public var curl: String {
        let scheme = entry.secure ? "https" : "http"
        var parts = ["curl", "-i"]
        if entry.method != "GET" { parts += ["-X", entry.method] }
        for h in requestHeaders where h.count == 2 && !["host", "content-length", "connection", "accept-encoding"].contains(h[0].lowercased()) {
            parts += ["-H", Self.quote("\(h[0]): \(h[1])")]
        }
        if let t = requestBody?.text, !t.isEmpty { parts += ["--data-raw", Self.quote(t)] }
        parts.append(Self.quote("\(scheme)://\(entry.domain)\(entry.path)"))
        return parts.joined(separator: " ")
    }
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Whether a content type is worth keeping as text.
    public static func textual(_ type: String?) -> Bool {
        guard let t = type?.lowercased() else { return false }
        return t.hasPrefix("text/") || ["json", "xml", "javascript", "x-www-form-urlencoded", "graphql", "yaml"].contains { t.contains($0) }
    }
}

/// The certificate authority devtopd made, as the app shows it.
public struct CAInfo: Codable, Hashable, Sendable {
    public var path: String
    public var name: String
    public var notAfter: Date
    public var sha256: String
    public init(path: String, name: String, notAfter: Date, sha256: String) { self.path = path; self.name = name; self.notAfter = notAfter; self.sha256 = sha256 }
}

/// A certificate devtopd serves, with its expiry.
public struct CertificateInfo: Codable, Hashable, Sendable {
    public var domain: String
    public var issuer: String
    public var notAfter: Date
    public var path: String?
    public init(domain: String, issuer: String, notAfter: Date, path: String?) { self.domain = domain; self.issuer = issuer; self.notAfter = notAfter; self.path = path }
}

public struct DaemonStatus: Codable, Hashable, Sendable {
    public var version: String
    public var pid: Int32
    public var started: Date
    public var settings: LocalDomainsSettings
    public var routes: Int
    public var ca: CAInfo?
    public init(version: String, pid: Int32, started: Date, settings: LocalDomainsSettings, routes: Int, ca: CAInfo?) {
        self.version = version; self.pid = pid; self.started = started; self.settings = settings; self.routes = routes; self.ca = ca
    }
}

/// The result of testing one domain end to end.
public struct DomainTest: Codable, Hashable, Sendable {
    public struct Check: Codable, Hashable, Sendable, Identifiable {
        public enum State: String, Codable, Sendable { case ok, failed, skipped }
        public var name: String
        public var state: State
        public var message: String
        public var fix: String?
        public var id: String { name }
        public init(_ name: String, _ state: State, _ message: String, fix: String? = nil) { self.name = name; self.state = state; self.message = message; self.fix = fix }
    }
    public var domain: String
    public var target: String?
    public var checks: [Check]
    public var ok: Bool { !checks.contains { $0.state == .failed } }
    public var fix: String? { checks.first { $0.state == .failed }?.fix }
    public init(domain: String, target: String?, checks: [Check]) { self.domain = domain; self.target = target; self.checks = checks }
    /// The localhost address (host:port) a redirect sends the browser to, or nil when it stays off this Mac's loopback.
    public static func loopbackRedirect(_ location: String) -> String? {
        guard let c = URLComponents(string: location), let h = c.host?.lowercased(),
              ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(h) || h.hasSuffix(".localhost") else { return nil }
        return h + (c.port.map { ":\($0)" } ?? "")
    }
    /// The Redirect check for where `host`'s front page sends the browser: a failure for localhost (the app still thinks it
    /// lives on its port); a line to note for another host, such as a sign-in redirect to another local domain (`local`
    /// says whether Devtop serves a name); nothing when it stays on the same host or doesn't redirect.
    public static func redirectCheck(_ location: String, host: String, local: (String) -> Bool) -> Check? {
        if let away = loopbackRedirect(location) {
            return Check("Redirect", .failed, "\(host)/ sends the browser to \(away), so whoever opens the domain ends up on localhost.",
                         fix: "Point the app's own URL settings (its base URL, issuer or endpoint) at https://\(host) and restart it.")
        }
        guard let c = URLComponents(string: location), let h = c.host.map(DomainName.normalize), !h.isEmpty, h != DomainName.normalize(host) else { return nil }
        // Where it goes, without the query (a sign-in redirect's state and nonce).
        var shown = "\(c.scheme ?? "https")://\(h)\(c.port.map { ":\($0)" } ?? "")"
        let path = c.percentEncodedPath
        shown += path.count > 1 ? (path.count > 48 ? String(path.prefix(48)) + "…" : path) : "/"
        if c.percentEncodedQuery != nil { shown += "?…" }
        return local(h)
            ? Check("Redirect", .ok, "\(host)/ sends visitors to \(shown), another of Devtop's local domains (a sign-in redirect for signed-out visitors is normal).")
            : Check("Redirect", .ok, "\(host)/ sends visitors to \(shown), outside Devtop's local domains.")
    }
    /// The port of the localhost address a failed Redirect check names.
    public var redirectPort: UInt16? {
        guard let m = checks.first(where: { $0.name == "Redirect" && $0.state == .failed })?.message,
              let r = m.range(of: #"(?<=:)[0-9]+(?=,)"#, options: .regularExpression) else { return nil }
        return UInt16(m[r])
    }
    /// Plain text to paste into an issue or a chat.
    public var report: String {
        var t = "Devtop domain test\nDomain: \(domain)\nResult: \(ok ? "passed" : "needs attention")\n"
        if let target { t += "Target: \(target)\n" }
        for c in checks { t += "\(c.state.rawValue.uppercased())  \(c.name): \(c.message)\(c.fix.map { " Fix: \($0)" } ?? "")\n" }
        return t
    }
}

public enum JSONFile {
    public static func write<T: Encodable>(_ value: T, to path: String) throws {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        let d = try e.encode(value)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = path + ".tmp"
        guard FileManager.default.createFile(atPath: tmp, contents: d, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(tmp, path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

public extension JSONDecoder {
    static var devtop: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
public extension JSONEncoder {
    static var devtop: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }
}

/// A route opened to the local network over HTTPS, for a phone.
public struct LanShare: Codable, Hashable, Sendable {
    public var route: String, port: Int, until: Date, addresses: [String]
    public init(route: String, port: Int, until: Date, addresses: [String]) { self.route = route; self.port = port; self.until = until; self.addresses = addresses }
}
