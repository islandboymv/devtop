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
                if self.url == nil { self.ready?(nil, "cloudflared stopped before it had an address. Check your internet connection."); self.ready = nil }
                self.ended?()
            }
        }
        try process.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.url == nil, self.ready != nil else { return }
            self.ready?(nil, "No address after 30 seconds. Cloudflare may be busy; try again."); self.ready = nil; self.stop()
        }
    }
    /// Asks Cloudflare's DNS (1.1.1.1, so the Mac's own resolver never caches a miss) until the name exists, then
    /// waits a moment for it to answer. True once it does, false after two minutes.
    public static func waitUntilReachable(_ url: URL, timeout: TimeInterval = 120) async -> Bool {
        guard let host = url.host else { return false }
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if await resolves(host) { try? await Task.sleep(for: .seconds(2)); return true }
            try? await Task.sleep(for: .seconds(3))
        }
        return false
    }
    static func resolves(_ host: String) async -> Bool {
        await Task.detached {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
            p.arguments = ["+short", "+time=2", "+tries=1", host, "@1.1.1.1"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return text.split(separator: "\n").contains { $0.split(separator: ".").count == 4 }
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
    /// The trycloudflare.com address in cloudflared's output.
    public static func address(in text: String) -> URL? {
        guard let r = text.range(of: #"https://[a-z0-9-]+\.trycloudflare\.com"#, options: .regularExpression) else { return nil }
        return URL(string: String(text[r]))
    }
}
