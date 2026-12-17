import Foundation

/// The tunnel tools sharing uses: what's installed, whether Homebrew has a newer version, and updating.
public enum SharingTool: String, CaseIterable, Sendable, Identifiable {
    case cloudflared, ngrok
    public var id: String { rawValue }
    public var name: String { self == .ngrok ? "ngrok" : "Cloudflare" }
    var cask: Bool { self == .ngrok }
    public var binary: String? { self == .ngrok ? NgrokTunnel.binary : QuickTunnel.binary }
    /// Where to get it without Homebrew.
    public var download: URL { URL(string: self == .ngrok ? "https://ngrok.com/download" : "https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/")! }

    public struct Status: Sendable, Equatable {
        public var version: String?
        /// The newer version Homebrew offers, if any.
        public var newer: String?
        /// Installed through Homebrew, so updated through it too.
        public var brew: Bool
        public init(version: String?, newer: String?, brew: Bool) { self.version = version; self.newer = newer; self.brew = brew }
    }

    public func status() -> Status {
        guard let bin = binary else { return Status(version: nil, newer: nil, brew: false) }
        let v = Self.run(bin, self == .ngrok ? ["version"] : ["--version"]).text
        let version = v.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression).map { String(v[$0]) }
        guard let brew = Brew.path else { return Status(version: version, newer: nil, brew: false) }
        let managed = Self.run(brew, ["list", cask ? "--cask" : "--formula", rawValue]).ok
        guard managed else { return Status(version: version, newer: nil, brew: false) }
        let out = Self.run(brew, ["outdated", "--json=v2"] + (cask ? ["--cask", "--greedy"] : []) + [rawValue]).out
        return Status(version: version, newer: Self.newer(in: out), brew: true)
    }
    static func newer(in json: String) -> String? {
        // From the first brace: a notice before the answer is no reason to miss it.
        guard let start = json.firstIndex(of: "{"), let d = try? JSONSerialization.jsonObject(with: Data(json[start...].utf8)) as? [String: Any] else { return nil }
        let items = (d["formulae"] as? [[String: Any]] ?? []) + (d["casks"] as? [[String: Any]] ?? [])
        // A cask's version carries its build after a comma ("3.39.14,joWxA3PX…"): only the version is worth showing.
        return (items.first?["current_version"] as? String).map { String($0.split(separator: ",").first ?? Substring($0)) }
    }

    /// Updates through Homebrew when it manages the tool, otherwise with the tool's own updater. Nil when done.
    public func update(_ s: Status) -> String? {
        let r: (ok: Bool, out: String, text: String)
        if s.brew, let brew = Brew.path { r = Self.run(brew, ["upgrade"] + (cask ? ["--cask"] : []) + [rawValue], timeout: 900) }
        else if let bin = binary {
            r = Self.run(bin, ["update"], timeout: 300)
            if self == .cloudflared, r.text.contains("has been updated") { return nil } // it ends with a status of its own then
        }
        else { return "\(rawValue) isn't installed." }
        return r.ok ? nil : r.text.lastLines
    }

    /// `out` is what it printed, `text` its messages too. Read apart: Homebrew says it is updating itself before its
    /// answer, and an answer that can't be read looked like "up to date" just when there was something newer.
    static func run(_ path: String, _ args: [String], timeout: Double = 90) -> (ok: Bool, out: String, text: String) {
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = nil
        let r = GitCLI.launch(path, args, environment: env, timeout: timeout)
        let out = String(decoding: r.data, as: UTF8.self)
        return (r.status == 0, out, r.timedOut ? "It took too long. Check your connection and try again." : out + "\n" + r.err)
    }
}

extension NgrokTunnel {
    /// Removes the saved authtoken from ngrok's settings.
    public static func signOut() throws {
        let text = try String(contentsOfFile: configFile, encoding: .utf8)
        let kept = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("authtoken:") }
        try kept.joined(separator: "\n").write(toFile: configFile, atomically: true, encoding: .utf8)
    }
}
