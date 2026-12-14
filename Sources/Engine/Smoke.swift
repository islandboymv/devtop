import Foundation

/// One address a project should answer while it runs, and the answer it should give: a status code (200), a status
/// class (2xx, 3xx) or "redirect to <prefix>" (a 3xx whose Location starts with the prefix: a path such as /login, a
/// host and path such as shop.test/login, or a whole URL).
public struct SmokeCheck: Codable, Hashable, Sendable {
    public var url: String
    public var expect: String
    public init(url: String, expect: String) { self.url = url; self.expect = expect }
    private enum CodingKeys: String, CodingKey { case url, expect }
    /// `expect` may be written as a number by hand: 200 is "200".
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        if let n = try? c.decode(Int.self, forKey: .expect) { expect = String(n) } else { expect = try c.decode(String.self, forKey: .expect) }
    }
}

public enum Smoke {
    public enum Expect: Equatable, Sendable {
        case status(Int)
        case statusClass(Int)        // 2 for 2xx
        case redirect(String?)       // a 3xx, with a Location starting with this when given

        /// "200", "2xx", "redirect", "redirect to /login"; nil for anything else.
        public static func parse(_ raw: String) -> Expect? {
            let s = raw.trimmingCharacters(in: .whitespaces)
            let l = s.lowercased()
            if let n = Int(s), (100...599).contains(n) { return .status(n) }
            if l.count == 3, l.hasSuffix("xx"), let d = Int(String(l.first!)), (1...5).contains(d) { return .statusClass(d) }
            if l == "redirect" { return .redirect(nil) }
            for p in ["redirect to ", "redirects to ", "redirect "] where l.hasPrefix(p) {
                let rest = s.dropFirst(p.count).trimmingCharacters(in: .whitespaces)
                return rest.isEmpty ? .redirect(nil) : .redirect(rest)
            }
            return nil
        }
        public var text: String {
            switch self {
            case .status(let n): return "\(n)"
            case .statusClass(let d): return "\(d)xx"
            case .redirect(let p): return p.map { "a redirect to \($0)" } ?? "a redirect"
            }
        }
    }

    /// Why a check can't be saved, or nil when it can.
    public static func problem(_ c: SmokeCheck) -> String? {
        guard let u = URLComponents(string: c.url), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), !(u.host ?? "").isEmpty else {
            return "\(c.url) isn't a full http:// or https:// address, such as https://shop.test/ or http://127.0.0.1:4000/up."
        }
        if Expect.parse(c.expect) == nil { return "“\(c.expect)” isn't an answer Devtop can check: give a status (200), a class (2xx, 3xx) or \"redirect to /login\"." }
        return nil
    }

    public struct Answer: Sendable, Equatable {
        public var status: Int?
        /// Where a redirect points, as curl resolves it.
        public var location: String?
        /// Why there was no answer.
        public var error: String?
    }

    public struct Result: Sendable {
        public let check: SmokeCheck
        public let answer: Answer
        public var ok: Bool { Smoke.passes(check, answer) }
        /// "200", or "302 to shop.test/login (expected 200)" when it fails.
        public var summary: String {
            var got: String
            if let s = answer.status {
                got = "\(s)"
                if let l = answer.location, !l.isEmpty { got += " to " + Smoke.shortLocation(l) }
            } else { got = "no answer" + (answer.error.map { " (\($0))" } ?? "") }
            return got + (ok ? "" : " (expected \(Expect.parse(check.expect)?.text ?? check.expect))")
        }
        /// "✓ https://shop.test/ → 200" or "✗ https://shop.test/admin → 302 to shop.test/login (expected 200)".
        public var line: String { "\(ok ? "✓" : "✗") \(check.url) → \(summary)" }
    }

    /// A redirect's host and path, without the scheme or query (a query can carry tokens).
    public static func shortLocation(_ l: String) -> String {
        guard let u = URLComponents(string: l), let host = u.host else { return String(l.split(separator: "?").first ?? "") }
        return host + (u.port.map { ":\($0)" } ?? "") + (u.path.isEmpty ? "/" : u.path)
    }

    public static func passes(_ c: SmokeCheck, _ a: Answer) -> Bool {
        guard let e = Expect.parse(c.expect), let s = a.status else { return false }
        switch e {
        case .status(let n): return s == n
        case .statusClass(let d): return s / 100 == d
        case .redirect(let prefix):
            guard (300...399).contains(s), let loc = a.location, !loc.isEmpty else { return false }
            guard let prefix else { return true }
            let p = prefix.lowercased(), l = loc.lowercased()
            if p.contains("://") { return l.hasPrefix(p) }
            let u = URLComponents(string: loc)
            if p.hasPrefix("/") { return ((u?.percentEncodedPath ?? "") + (u?.percentEncodedQuery.map { "?" + $0 } ?? "")).lowercased().hasPrefix(p) }
            let bare = l.range(of: "://").map { String(l[$0.upperBound...]) } ?? l
            return bare.hasPrefix(p)
        }
    }

    /// Asks the address once with curl, without following redirects. `ca` is the certificate authority to trust for
    /// it (Devtop's, for HTTPS to one of its local domains), as devtopd's own checks do.
    public static func request(_ url: String, ca: String?, timeout: TimeInterval = 8) -> Answer {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        var args = ["-sS", "-o", "/dev/null", "-w", "%{http_code} %{redirect_url}", "--max-time", String(Int(timeout.rounded(.up))), "--proto", "=http,https"]
        if let ca { args += ["--cacert", ca] }
        p.arguments = args + ["--", url]
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return Answer(error: "curl couldn't run") }
        let d = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let parts = String(decoding: d, as: UTF8.self).split(separator: " ", maxSplits: 1).map(String.init)
        if p.terminationStatus == 0, let first = parts.first, let code = Int(first), code > 0 {
            let loc = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return Answer(status: code, location: loc.isEmpty ? nil : loc)
        }
        let msg = String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^curl: \(\d+\) "#, with: "", options: .regularExpression)
        return Answer(error: msg.isEmpty ? "curl exited with \(p.terminationStatus)" : String(msg.prefix(200)))
    }

    /// Devtop's certificate authority for an https address on one of its local domains that uses it; nil otherwise.
    public static func ca(for url: String, routes: [DomainRoute], caPath: String = LocalDomainsConfig.caCertificate) -> String? {
        guard let u = URLComponents(string: url), u.scheme?.lowercased() == "https", let host = u.host,
              let r = DomainName.match(host, in: routes), r.tls == .local,
              FileManager.default.fileExists(atPath: caPath) else { return nil }
        return caPath
    }

    /// Runs every check at once and gives the results in the order given.
    public static func run(_ checks: [SmokeCheck], routes: [DomainRoute], fetch: @escaping @Sendable (String, String?) -> Answer = { request($0, ca: $1) }) -> [Result] {
        let answers = Locked([Answer?](repeating: nil, count: checks.count))
        DispatchQueue.concurrentPerform(iterations: checks.count) { i in
            let a = fetch(checks[i].url, ca(for: checks[i].url, routes: routes))
            answers.with { $0[i] = a }
        }
        let got = answers.with { $0 }
        return checks.enumerated().map { Result(check: $1, answer: got[$0] ?? Answer(error: "not run")) }
    }
}

/// A value behind a lock.
final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ v: T) { value = v }
    func with<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&value) }
}
