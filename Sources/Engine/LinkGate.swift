import Foundation
import Network

/// Sits between a public tunnel and a local server: asks for a password when one is set, counts visitors, and closes
/// each connection after one request so a tunnel's pooled connections can't carry an unchecked request.
public final class LinkGate: @unchecked Sendable {
    public let target: UInt16
    public let hostHeader: String?
    public private(set) var port: UInt16 = 0
    private let lock = NSLock()
    private var _password: String?
    public var password: String? {
        get { lock.lock(); defer { lock.unlock() }; return _password }
        set { lock.lock(); _password = newValue?.isEmpty == true ? nil : newValue; lock.unlock() }
    }
    public struct Counts: Sendable, Equatable { public var requests = 0, refused = 0, visitors = 0; public var last: Date?; public init() {} }
    private var counts = Counts()
    private var seen = Set<String>()
    public var counted: Counts { lock.lock(); defer { lock.unlock() }; return counts }
    private var listener: NWListener?
    private var _upstream: (host: String, port: UInt16)?
    /// Where requests go, worked out once (it probes addresses) and again after a connection to it fails.
    private var upstream: (host: String, port: UInt16) {
        lock.lock(); let u = _upstream; lock.unlock()
        if let u { return u }
        let found = ProjectService.loopback(target)
        lock.lock(); _upstream = found; lock.unlock()
        return found
    }
    private let queue = DispatchQueue(label: "devtop.gate", attributes: .concurrent)

    public init(target: UInt16, hostHeader: String?, password: String? = nil) {
        self.target = target; self.hostHeader = hostHeader; self._password = password?.isEmpty == true ? nil : password
    }

    /// Listens on a free port on 127.0.0.1 and returns it.
    public func start() throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { s in if case .ready = s { ready.signal() }; if case .failed = s { ready.signal() } }
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        guard let p = l.port?.rawValue, p != 0 else { l.cancel(); throw NSError(domain: "LinkGate", code: 1) }
        listener = l; port = p
        return p
    }
    public func stop() { listener?.cancel(); listener = nil }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        var buf = Data()
        func readHead() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
                guard let self else { c.cancel(); return }
                if let data { buf.append(data) }
                if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                    self.handle(c, head: buf[..<end.lowerBound], rest: buf[end.upperBound...])
                } else if done || err != nil || buf.count > 64 << 10 { c.cancel() }
                else { readHead() }
            }
        }
        readHead()
    }

    /// Checks the request, rewrites its head and joins the two connections.
    private func handle(_ c: NWConnection, head: Data, rest: Data) {
        var lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        guard !lines.isEmpty else { c.cancel(); return }
        func header(_ n: String) -> String? {
            lines.dropFirst().first { $0.lowercased().hasPrefix(n + ":") }.map { String($0.dropFirst(n.count + 1)).trimmingCharacters(in: .whitespaces) }
        }
        let visitor = header("cf-connecting-ip") ?? header("x-forwarded-for")?.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? "local"
        let allowed = Self.authorized(header("authorization"), password: password)
        lock.lock()
        counts.requests += 1; counts.last = Date()
        if !allowed { counts.refused += 1 } else if seen.insert(visitor).inserted { counts.visitors += 1 }
        lock.unlock()
        guard allowed else {
            let body = "This link is protected. Ask whoever shared it for the password."
            let r = "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"Shared from Devtop\", charset=\"UTF-8\"\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
            c.send(content: Data(r.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            return
        }
        let upgrade = header("upgrade") != nil
        lines = [lines[0]] + lines.dropFirst().filter { l in
            let n = l.lowercased()
            if n.hasPrefix("authorization:") && password != nil { return false }
            if n.hasPrefix("host:") && hostHeader != nil { return false }
            if n.hasPrefix("connection:") && !upgrade { return false }
            return true
        }
        if let h = hostHeader { lines.insert("Host: \(h)", at: 1) }
        if !upgrade { lines.append("Connection: close") }
        let to = upstream
        let up = NWConnection(host: NWEndpoint.Host(to.host), port: NWEndpoint.Port(rawValue: to.port)!, using: .tcp)
        up.stateUpdateHandler = { [weak self] s in
            switch s {
            case .ready:
                up.send(content: Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + rest, completion: .contentProcessed { _ in })
                Self.pipe(c, up); Self.pipe(up, c)
            case .failed, .cancelled:
                c.cancel()
            case .waiting:
                if let self { self.lock.lock(); self._upstream = nil; self.lock.unlock() }
                let r = "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                c.send(content: Data(r.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
                up.cancel()
            default: break
            }
        }
        up.start(queue: queue)
    }

    static func pipe(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, err in
            if let data, !data.isEmpty {
                to.send(content: data, completion: .contentProcessed { e in
                    if e != nil { from.cancel(); to.cancel() } else if !done && err == nil { pipe(from, to) }
                })
            }
            if done || err != nil {
                to.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
                if data?.isEmpty ?? true, !done, err == nil { pipe(from, to) }
            } else if data?.isEmpty ?? true { pipe(from, to) }
        }
    }

    /// Basic authentication with any user name and this password.
    public static func authorized(_ header: String?, password: String?) -> Bool {
        guard let password else { return true }
        guard let h = header, h.lowercased().hasPrefix("basic "), let d = Data(base64Encoded: String(h.dropFirst(6)).trimmingCharacters(in: .whitespaces)),
              let s = String(data: d, encoding: .utf8), let colon = s.firstIndex(of: ":") else { return false }
        let given = Array(s[s.index(after: colon)...].utf8), wanted = Array(password.utf8)
        guard given.count == wanted.count else { return false }
        return zip(given, wanted).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0 // the same time whatever matches
    }

    /// Four short words, easy to read out: "maple-river-seven-lamp".
    public static func makePassword() -> String {
        let words = ["amber", "anchor", "apple", "bamboo", "beacon", "birch", "breeze", "cedar", "cloud", "coral", "dune", "ember", "fern", "harbor", "island",
                     "jade", "lagoon", "lamp", "lime", "maple", "meadow", "moon", "ocean", "olive", "pebble", "pine", "reef", "river", "sail", "shell",
                     "slate", "spruce", "stone", "sunny", "tide", "violet", "willow", "wind"]
        return (0..<3).map { _ in words.randomElement()! }.joined(separator: "-") + "-\(Int.random(in: 10...99))"
    }
}
