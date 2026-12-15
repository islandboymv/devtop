import Darwin
import Foundation

/// Whether a running server answers, judged from its last few checks.
public struct Health: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case ok, slow
        case failing(Int) // answering with a server error
        case down         // not answering at all
    }
    public var state: State
    public var status: Int        // HTTP status; 0 for a server that isn't HTTP or didn't answer
    public var ms: Double?
    public var at: Date
    /// Checks in a row that failed. Alerts go out when this first reaches `alertAfter`.
    public var fails: Int
    public init(state: State, status: Int, ms: Double?, at: Date, fails: Int) {
        self.state = state; self.status = status; self.ms = ms; self.at = at; self.fails = fails
    }
    public static let alertAfter = 2
    public static let slowAfter = 1500.0

    /// The next judgement after one more check. `answered` is false when nothing came back at all.
    public static func next(_ prev: Health?, status: Int, ms: Double?, answered: Bool, at: Date = Date()) -> Health {
        let state: State = !answered ? .down : status >= 500 ? .failing(status) : (ms ?? 0) > slowAfter ? .slow : .ok
        let failed = state == .down || { if case .failing = state { return true }; return false }()
        return Health(state: state, status: status, ms: ms, at: at, fails: failed ? (prev?.fails ?? 0) + 1 : 0)
    }
    /// True exactly once per outage: on the check that confirms it.
    public var shouldAlert: Bool { fails == Self.alertAfter }
    /// A failure that has lasted past one check; a single blip shows as fine.
    public var confirmed: Bool { fails >= Self.alertAfter }

    public var label: String {
        let time = ms.map { $0 >= 1000 ? String(format: "%.1f s", $0 / 1000) : "\(Int($0)) ms" } ?? ""
        switch state {
        case .ok, .slow: return status > 0 ? "\(status) · \(time)" : "answering · \(time)"
        case .failing(let s): return "\(s) error"
        case .down: return "Not answering"
        }
    }

    /// Whether a part whose port accepts connections is due a real request. A request makes the app render a page, and a
    /// dev server pays for each one (Next.js in development keeps about a megabyte), so they are rare: when it starts or
    /// comes back (`last` nil), a few quick ones to confirm a problem, then seldom. A path the developer gave is asked
    /// once a minute. `tries` counts the requests in a row that found something wrong.
    public static func wantsRequest(last: Date?, state: State?, tries: Int, ownPath: Bool, now: Date = Date()) -> Bool {
        guard let last, let state else { return true }
        let wait: Double = switch state {
        case .ok: ownPath ? 60 : 600
        case .slow: tries < 3 ? 10 : ownPath ? 60 : 600   // the first load of a dev server compiles, so look again
        case .failing, .down: tries < 3 ? 10 : ownPath ? 60 : 120
        }
        return now.timeIntervalSince(last) >= wait
    }

    /// Checks a local port: an HTTP request first; a server that isn't HTTP still counts as answering if it accepts a connection.
    /// `connectOnly` skips the request: for ports that lead elsewhere, such as an SSH tunnel to a server's database.
    public static func check(port: UInt16, path: String? = nil, timeout: Double = 5, connectOnly: Bool = false) async -> (status: Int, ms: Double?, answered: Bool) {
        if connectOnly { let t = Date(); return connects(port, timeout: 2) ? (0, -t.timeIntervalSinceNow * 1000, true) : (0, nil, false) }
        var p = path ?? "/"; if !p.hasPrefix("/") { p = "/" + p }
        guard let url = URL(string: "http://127.0.0.1:\(port)\(p)") else { return (0, nil, false) }
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let t = Date()
        var req = URLRequest(url: url); req.setValue("Devtop health check", forHTTPHeaderField: "User-Agent")
        do {
            let (_, r) = try await session.data(for: req)
            return ((r as? HTTPURLResponse)?.statusCode ?? 0, -t.timeIntervalSinceNow * 1000, true)
        } catch let e as URLError where e.code == .timedOut {
            return (0, nil, false)
        } catch {
            let t2 = Date()
            return connects(port, timeout: 2) ? (0, -t2.timeIntervalSinceNow * 1000, true) : (0, nil, false)
        }
    }
    /// True when something accepts a TCP connection on 127.0.0.1 (or ::1) at `port`.
    public static func connects(_ port: UInt16, timeout: Double) -> Bool {
        for v6 in [false, true] {
            let fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            var r: Int32
            if v6 {
                var a = sockaddr_in6(); a.sin6_family = sa_family_t(AF_INET6); a.sin6_port = port.bigEndian; a.sin6_addr = in6addr_loopback
                a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
            } else {
                var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
                a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            }
            if r == 0 { return true }
            guard errno == EINPROGRESS else { continue }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&pfd, 1, Int32(timeout * 1000)) == 1 else { continue }
            var err: Int32 = 0, len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
            if err == 0 { return true }
        }
        return false
    }
    /// A redirect (to a sign-in page, say) means the server answered; following it could leave the machine.
    final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    }
}
