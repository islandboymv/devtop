import Darwin
import Foundation

/// A request and its reply over a Unix socket: write everything, close the writing side, read until the other end closes.
public enum UnixSocket {
    public enum Failure: Error, Equatable { case path, connect(Int32), io(Int32), timeout }

    /// `halfClose` ends the request by closing our side, for servers that read until then (the network helper);
    /// devtopd speaks HTTP, so it gets no half-close and the reply's Content-Length says when it is all in.
    public static func exchange(_ path: String, _ request: Data, timeout: TimeInterval = 10, halfClose: Bool = true) throws -> Data {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.io(errno) }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw Failure.path }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in buf.copyBytes(from: bytes + [0]) }
        let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard r == 0 else { throw Failure.connect(errno) }
        var sent = 0
        try request.withUnsafeBytes { raw in
            while sent < raw.count {
                let n = write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n <= 0 { throw errno == EAGAIN ? Failure.timeout : Failure.io(errno) }
                sent += n
            }
        }
        // devtopd closed the connection on a half-close before a long reply (over 8 KB) was all written.
        if halfClose { shutdown(fd, SHUT_WR) }
        var out = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n == 0 { break }
            if n < 0 { throw errno == EAGAIN ? Failure.timeout : Failure.io(errno) }
            out.append(buf, count: n)
            if out.count > 32 << 20 { throw Failure.io(EFBIG) }
            if let want = complete(out), out.count >= want { break }
        }
        return out
    }
    /// The full size of an HTTP reply, once its head has arrived and says its length.
    static func complete(_ d: Data) -> Int? {
        guard let split = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: d[..<split.lowerBound], as: UTF8.self).lowercased()
        guard let line = head.split(separator: "\r\n").first(where: { $0.hasPrefix("content-length:") }),
              let n = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) else { return nil }
        return split.upperBound - d.startIndex + n
    }
}

/// Talks to devtopd over its socket with small HTTP/1.1 requests carrying JSON. The socket is readable only by this user.
public struct DaemonClient: Sendable {
    public enum Failure: Error, LocalizedError, Equatable {
        case offline
        case server(Int, String)
        case bad
        public var errorDescription: String? {
            switch self {
            case .offline: "Local domains aren't running. Start them from Domains › Setup."
            case .server(_, let m): m
            case .bad: "devtopd sent a reply Devtop couldn't read."
            }
        }
    }
    public var socket: String
    public init(socket: String = LocalDomainsConfig.socket) { self.socket = socket }

    public var reachable: Bool { (try? status()) != nil }

    public func request(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 10) throws -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: devtopd\r\nConnection: close\r\nAccept: application/json\r\n"
        if let body { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        var req = Data((head + "\r\n").utf8)
        if let body { req.append(body) }
        let raw: Data
        do { raw = try UnixSocket.exchange(socket, req, timeout: timeout, halfClose: false) } catch UnixSocket.Failure.timeout { throw Failure.server(504, "devtopd took too long to answer.") } catch { throw Failure.offline }
        guard let split = raw.range(of: Data("\r\n\r\n".utf8)),
              let line = String(data: raw[..<split.lowerBound], encoding: .utf8)?.split(separator: "\r\n").first,
              let code = line.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else { throw Failure.bad }
        let payload = raw[split.upperBound...]
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: payload) as? [String: Any])?["error"] as? String
            throw Failure.server(code, msg ?? "devtopd answered \(code).")
        }
        return Data(payload)
    }
    func get<T: Decodable>(_ path: String, timeout: TimeInterval = 10) throws -> T {
        do { return try JSONDecoder.devtop.decode(T.self, from: try request("GET", path, timeout: timeout)) } catch let e as Failure { throw e } catch { throw Failure.bad }
    }
    func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, _ body: B) throws -> T {
        let d = try JSONEncoder.devtop.encode(body)
        do { return try JSONDecoder.devtop.decode(T.self, from: try request(method, path, body: d)) } catch let e as Failure { throw e } catch { throw Failure.bad }
    }
    static func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~*"))) ?? s }

    public func status() throws -> DaemonStatus { try get("/status", timeout: 2) }
    public func routes() throws -> [DomainRoute] { try get("/routes") }
    public func add(_ r: DomainRoute) throws -> DomainRoute { try send("POST", "/routes", r) }
    public func update(_ r: DomainRoute) throws -> DomainRoute { try send("PUT", "/routes/\(Self.escape(r.id))", r) }
    public func remove(_ id: String) throws { _ = try request("DELETE", "/routes/\(Self.escape(id))") }
    public func test(_ domain: String) throws -> DomainTest { try get("/test/\(Self.escape(domain))", timeout: 20) }
    public func logs(limit: Int = 200, domain: String? = nil) throws -> [AccessEntry] {
        try get("/logs?limit=\(limit)" + (domain.map { "&domain=\(Self.escape($0))" } ?? ""))
    }
    /// One request in full (headers and bodies), while devtopd still keeps it.
    public func exchange(_ id: String) throws -> Exchange { try get("/logs/\(Self.escape(id))") }
    public func certificates() throws -> [CertificateInfo] { try get("/certificates") }
    /// Makes certificates again for every local-HTTPS domain, for example after the authority was replaced.
    public func renew() throws { _ = try request("POST", "/certificates/renew") }
    public func reload() throws { _ = try request("POST", "/reload") }
    /// Opens a route on the local network over HTTPS, with a certificate for these addresses.
    public func lanOpen(_ id: String, ips: [String]) throws -> LanShare {
        let d = try request("POST", "/lan/\(Self.escape(id))?ips=\(ips.joined(separator: ","))")
        return try JSONDecoder.devtop.decode(LanShare.self, from: d)
    }
    public func lanClose(_ id: String) throws { _ = try request("DELETE", "/lan/\(Self.escape(id))") }
    public func shutdown() throws { _ = try request("POST", "/shutdown") }
}

// MARK: The root helper

/// What the helper sets up as root. The app sends the whole wanted state and the helper makes the system match it.
public struct HelperState: Codable, Hashable, Sendable {
    /// The loopback address Devtop's names resolve to (added to lo0 as an alias).
    public var address: String
    /// devtopd's HTTP and HTTPS ports (it listens on 127.0.0.1 and on `address`); ports 80 and 443 on `address` are
    /// forwarded to them on `address`. nil = no forwarding.
    public var httpTarget: UInt16?
    public var httpsTarget: UInt16?
    /// devtopd's DNS port on 127.0.0.1, written into each resolver file.
    public var dnsPort: UInt16
    /// One resolver file per name: `/etc/resolver/<name>`.
    public var resolvers: [String]
    public init(address: String, httpTarget: UInt16?, httpsTarget: UInt16?, dnsPort: UInt16, resolvers: [String]) {
        self.address = address; self.httpTarget = httpTarget; self.httpsTarget = httpsTarget; self.dnsPort = dnsPort; self.resolvers = resolvers
    }
}

public struct HelperReply: Codable, Hashable, Sendable {
    public var ok: Bool
    public var error: String?
    public var version: Int
    public var state: HelperState?
    /// The alias is on lo0 and the pf rules are loaded right now (not just remembered).
    public var aliased: Bool
    public var forwarding: Bool
    /// Names whose resolver file belongs to something else (Herd, Valet, a VPN), which the helper leaves alone.
    public var conflicts: [String]
    public init(ok: Bool, error: String? = nil, version: Int, state: HelperState?, aliased: Bool, forwarding: Bool, conflicts: [String]) {
        self.ok = ok; self.error = error; self.version = version; self.state = state; self.aliased = aliased; self.forwarding = forwarding; self.conflicts = conflicts
    }
}

public struct HelperRequest: Codable, Sendable {
    public enum Op: String, Codable, Sendable { case status, apply, clear }
    public var op: Op
    public var state: HelperState?
    public init(op: Op, state: HelperState? = nil) { self.op = op; self.state = state }
}

public enum LocalDomainsHelper {
    public static let version = 3
    public static let socket = "/var/run/\(LocalDomainsConfig.helperLabel).sock"
    public static let binary = "/Library/PrivilegedHelperTools/\(LocalDomainsConfig.helperLabel)"
    public static let plist = "/Library/LaunchDaemons/\(LocalDomainsConfig.helperLabel).plist"
    public static let folder = "/Library/Application Support/Devtop"
    public static let config = folder + "/helper.json"
    public static let stateFile = folder + "/helper-state.json"
    public static let log = "/Library/Logs/Devtop/helper.log"
    /// macOS's own pf.conf loads every anchor under com.apple/, so pf.conf is never edited.
    public static let anchor = "com.apple/250.DevtopForwarding"
    public static let anchorFile = "/etc/pf.anchors/\(LocalDomainsConfig.helperLabel)"
    /// The first line of every resolver file Devtop writes; only files that start with it are ever changed or removed.
    public static let marker = "# Added by Devtop"

    public static var installed: Bool { FileManager.default.fileExists(atPath: socket) }

    public static func send(_ r: HelperRequest, socket path: String = socket) throws -> HelperReply {
        let data = try UnixSocket.exchange(path, try JSONEncoder().encode(r), timeout: 15)
        return try JSONDecoder().decode(HelperReply.self, from: data)
    }
    public static func status() throws -> HelperReply { try send(.init(op: .status)) }

    /// The resolver file for a name.
    public static func resolverFile(_ name: String, dnsPort: UInt16) -> String {
        "\(marker) for \(name). Devtop removes it when the domain is removed.\nnameserver 127.0.0.1\nport \(dnsPort)\n"
    }
    /// The pf rules: only the alias address is forwarded, so 127.0.0.1:80 stays with whatever owns it. The ports go to
    /// devtopd on the alias too, not on 127.0.0.1: macOS's pf loses the replies to direct connections to a port that
    /// is the target of a loopback redirect, so 127.0.0.1:<http> would hang for anything dialling it straight (tunnels,
    /// the link gate, a browser). devtopd listens on both addresses.
    public static func rules(address: String, http: UInt16, https: UInt16) -> String {
        """
        # Added by Devtop: ports 80 and 443 on Devtop's own loopback address go to devtopd, which runs without root.
        rdr pass on lo0 inet proto tcp from any to \(address) port 80 -> \(address) port \(http)
        rdr pass on lo0 inet proto tcp from any to \(address) port 443 -> \(address) port \(https)

        """
    }
    /// Whether a state is safe to apply: a loopback alias that isn't 127.0.0.1, unprivileged targets, plain domain names.
    public static func problems(_ s: HelperState) -> [String] {
        var out: [String] = []
        let parts = s.address.split(separator: ".").compactMap { UInt8($0) }
        if parts.count != 4 || parts[0] != 127 || s.address == "127.0.0.1" || s.address.split(separator: ".").count != 4 { out.append("address must be a 127.x.x.x address other than 127.0.0.1") }
        for p in [s.httpTarget, s.httpsTarget].compactMap({ $0 }) where p < 1024 { out.append("forwarding targets must be 1024 or above") }
        if (s.httpTarget == nil) != (s.httpsTarget == nil) || (s.httpTarget != nil && s.httpTarget == s.httpsTarget) { out.append("forwarding needs two different targets") }
        if s.dnsPort < 1024 { out.append("the DNS port must be 1024 or above") }
        for r in s.resolvers where !DomainName.valid(r) || r.contains("/") || r.hasPrefix(".") { out.append("\(r) is not a domain name") }
        if s.resolvers.count > 2000 { out.append("too many domains") }
        return out
    }
}
