import Foundation

/// A process that makes a local port public and reports its address once: a Cloudflare quick tunnel or ngrok.
public protocol PublicTunnel: AnyObject, Sendable {
    var ready: ((URL?, String?) -> Void)? { get set }
    var ended: (() -> Void)? { get set }
    func start() throws
    func stop()
}
extension QuickTunnel: PublicTunnel {}

/// Shares a local server through ngrok: a random address, or `url` (the account's own ngrok domain) when given.
/// Needs ngrok installed and signed in with an authtoken.
public final class NgrokTunnel: PublicTunnel, @unchecked Sendable {
    public let port: UInt16
    public let url: String?
    private let host: String?
    private let process = Process()
    private var buffer = ""
    private var lastError: String?
    public var ready: ((URL?, String?) -> Void)?
    public var ended: (() -> Void)?

    public static var binary: String? {
        ["/opt/homebrew/bin/ngrok", "/usr/local/bin/ngrok"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static var configFile: String { NSHomeDirectory() + "/Library/Application Support/ngrok/ngrok.yml" }
    /// An authtoken is saved in ngrok's settings.
    public static var signedIn: Bool {
        ((try? String(contentsOfFile: configFile, encoding: .utf8)) ?? "").components(separatedBy: "\n")
            .contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("authtoken:") && $0.split(separator: ":").count > 1 && !$0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces).isEmpty }
    }
    /// Saves the authtoken with ngrok's own command. Nil when done.
    public static func signIn(_ token: String) -> String? {
        guard let bin = binary else { return "ngrok isn't installed." }
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return "That doesn't look like an ngrok authtoken." }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["config", "add-authtoken", t]
        p.standardOutput = out; p.standardError = out
        guard (try? p.run()) != nil else { return "ngrok didn't start." }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? nil : String(decoding: data, as: UTF8.self).lastLines
    }

    public init(port: UInt16, url: String? = nil, host: String? = nil) { self.port = port; self.url = url; self.host = host }

    public func start() throws {
        guard let bin = Self.binary else { throw DBTools.Failure("ngrok isn't installed.") }
        process.executableURL = URL(fileURLWithPath: bin)
        var args = ["http", ProjectService.loopbackURL(port), "--log", "stdout", "--log-format", "json"]
        if let url { args += ["--url", url.hasPrefix("http") ? url : "https://" + url] }
        if let host { args += ["--host-header", host] }
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out; process.standardError = out; process.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self, !d.isEmpty else { return }
            self.read(String(decoding: d, as: UTF8.self))
        }
        process.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                if self.ready != nil { self.ready?(nil, self.lastError ?? "ngrok stopped before it had an address."); self.ready = nil }
                self.ended?()
            }
        }
        try process.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.ready != nil else { return }
            self.ready?(nil, self.lastError ?? "No address from ngrok after 30 seconds."); self.ready = nil; self.stop()
        }
    }
    public func stop() { if process.isRunning { process.terminate() } }

    private func read(_ s: String) {
        buffer += s
        while let nl = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<nl]); buffer.removeSubrange(...nl)
            guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let e = Self.problem(j) { lastError = e }
            if j["msg"] as? String == "started tunnel", let u = (j["url"] as? String).flatMap(URL.init(string:)) {
                DispatchQueue.main.async { [weak self] in self?.ready?(u, nil); self?.ready = nil }
            }
        }
    }
    /// ngrok's error, in words: its message without the long help text and error code links.
    static func problem(_ j: [String: Any]) -> String? {
        guard let lvl = j["lvl"] as? String, lvl == "eror" || lvl == "crit", let err = j["err"] as? String else { return nil }
        var first = err.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? err
        for p in ["failed to start tunnel: ", "authentication failed: "] where first.hasPrefix(p) { first.removeFirst(p.count) }
        if first.contains("reserved for another account") {
            return "This domain belongs to a different ngrok account than the one signed in on this Mac. Sign in with that account's authtoken, or use a domain from this account."
        }
        if first.lowercased().contains("authtoken") || first.contains("ERR_NGROK_107") || first.contains("ERR_NGROK_105") {
            return "ngrok didn't accept the authtoken saved on this Mac. Sign in again with the one from dashboard.ngrok.com."
        }
        return String(first.prefix(220))
    }
}
