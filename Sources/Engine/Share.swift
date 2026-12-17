import Foundation

/// Shares a local server on a public https address through a Cloudflare quick tunnel: free, no account, and gone when
/// stopped. The address changes each time.
public final class QuickTunnel: @unchecked Sendable {
    public let port: UInt16
    public private(set) var url: URL?
    private let process = Process()
    private var buffer = ""
    /// Called on the main queue once with the address, or with nil and the reason if it fails.
    public var ready: ((URL?, String?) -> Void)?
    public var ended: (() -> Void)?

    /// Where cloudflared is, if it is installed.
    public static var binary: String? {
        ["/opt/homebrew/bin/cloudflared", "/usr/local/bin/cloudflared"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// `host` is the name the app expects (shop.test) when it routes by host; otherwise localhost.
    public init(port: UInt16, host: String? = nil) { self.port = port; self.host = host }
    private let host: String?

    public func start() throws {
        guard let bin = Self.binary else { throw DBTools.Failure("cloudflared isn't installed.") }
        process.executableURL = URL(fileURLWithPath: bin)
        var args = ["tunnel", "--no-autoupdate", "--url", ProjectService.loopbackURL(port)]
        if let host { args += ["--http-host-header", host] }
        process.arguments = args
        let err = Pipe()
        process.standardError = err; process.standardOutput = err; process.standardInput = FileHandle.nullDevice
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self, !d.isEmpty else { return }
            self.read(String(decoding: d, as: UTF8.self))
        }
        process.terminationHandler = { [weak self] _ in
            err.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                if self.url == nil { self.ready?(nil, Self.refusal(self.buffer)); self.ready = nil }
                self.ended?()
            }
        }
        try process.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.url == nil, self.ready != nil else { return }
            self.ready?(nil, "No address after 30 seconds. Cloudflare may be busy; try again."); self.ready = nil; self.stop()
        }
    }
    /// Asks the domain's own name server until the name exists, then waits a moment for it to answer. Neither the
    /// Mac's resolver nor a public one is asked: they remember a miss for a minute. True once it does, false after
    /// three minutes.
    public static func waitUntilReachable(_ url: URL, timeout: TimeInterval = 180) async -> Bool {
        guard let host = url.host else { return false }
        let server = await nameServer(of: host) ?? "1.1.1.1"
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if await resolves(host, at: server) { try? await Task.sleep(for: .seconds(2)); return true }
            try? await Task.sleep(for: .seconds(3))
        }
        return false
    }
    static func resolves(_ host: String, at server: String) async -> Bool {
        await dig(["A", host, "@" + server]).contains { $0.split(separator: ".").count == 4 && $0.allSatisfy { $0.isNumber || $0 == "." } }
    }
    /// The name server that answers for the domain `host` is in: ns1.example.com for shop.dev.example.com.
    static func nameServer(of host: String) async -> String? {
        var labels = host.split(separator: ".").dropFirst()
        while labels.count >= 2 {
            if let s = await dig(["NS", labels.joined(separator: "."), "@1.1.1.1"]).first(where: { $0.hasSuffix(".") }) { return String(s.dropLast()) }
            labels = labels.dropFirst()
        }
        return nil
    }
    private static func dig(_ ask: [String]) async -> [String] {
        await Task.detached {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
            p.arguments = ["+short", "+time=2", "+tries=1"] + ask
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return [] }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return text.split(separator: "\n").map(String.init)
        }.value
    }

    public func stop() { if process.isRunning { process.terminate() } }
    public var running: Bool { process.isRunning }
    public var pid: Int32 { process.processIdentifier }

    private func read(_ s: String) {
        buffer += s
        guard url == nil, let u = Self.address(in: buffer) else { if buffer.count > 20_000 { buffer.removeFirst(10_000) }; return }
        url = u
        DispatchQueue.main.async { self.ready?(u, nil); self.ready = nil }
    }
    /// Why cloudflared gave up before it had an address.
    static func refusal(_ output: String) -> String {
        if output.contains("429") || output.contains("1015") { return "Cloudflare is limiting new temporary links from this network. Wait a few minutes, or use a permanent link." }
        return "cloudflared stopped before it had an address. Check your internet connection."
    }
    /// The trycloudflare.com address in cloudflared's output.
    public static func address(in text: String) -> URL? {
        guard let r = text.range(of: #"https://[a-z0-9-]+\.trycloudflare\.com"#, options: .regularExpression) else { return nil }
        return URL(string: String(text[r]))
    }
}
