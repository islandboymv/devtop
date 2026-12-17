import Foundation

/// A server's fixed public address on the user's own domain (shop.example.com), through a named Cloudflare tunnel.
public struct PermanentLink: Codable, Sendable, Equatable, Identifiable {
    public var hostname: String
    public var port: UInt16
    /// The name the app expects in the Host header (shop.test) when it routes by host.
    public var hostHeader: String?
    /// What it shares, for the list: the project or process name.
    public var name: String
    /// Off keeps the address saved without serving it.
    public var on: Bool
    /// "ngrok" for a link on the user's ngrok domain; nil for Cloudflare.
    public var provider: String?
    /// The port traffic really goes to: Devtop's proxy when requests are recorded, otherwise `port`.
    public var via: UInt16?
    public var id: String { hostname }
    public var ngrok: Bool { provider == "ngrok" }
    public init(hostname: String, port: UInt16, hostHeader: String? = nil, name: String, on: Bool = true, provider: String? = nil) {
        self.hostname = hostname; self.port = port; self.hostHeader = hostHeader; self.name = name; self.on = on; self.provider = provider
    }
}

/// The Cloudflare account side of permanent links. Everything goes through cloudflared, which keeps the account's
/// certificate in ~/.cloudflared; Devtop never sees a password or API token.
public enum CloudflareAccount {
    public static let tunnelName = "devtop"
    public static var folder: String { NSHomeDirectory() + "/.cloudflared" }
    /// cloudflared has a certificate for a domain: `cloudflared tunnel login` was done.
    public static var connected: Bool { FileManager.default.fileExists(atPath: folder + "/cert.pem") }

    /// Opens the browser to pick a domain and approve. Returns once the certificate is written, or the reason it wasn't.
    public static func login(timeout: TimeInterval = 300) async -> String? {
        guard let bin = QuickTunnel.binary else { return "cloudflared isn't installed." }
        if connected { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["tunnel", "login"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return error.localizedDescription }
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if connected { if p.isRunning { p.terminate() }; return nil }
            if !p.isRunning && !connected { return "Cloudflare sign-in was closed before a domain was chosen." }
            try? await Task.sleep(for: .seconds(1))
        }
        if p.isRunning { p.terminate() }
        return "No domain was approved within five minutes."
    }

    /// The domain the login approved. The certificate holds only its id, so Cloudflare is asked for the name with the
    /// token cloudflared itself uses; the token goes nowhere else.
    public static func domain() async -> String? {
        (await api("")?["result"] as? [String: Any])?["name"] as? String
    }

    /// Who a name on the connected domain belongs to.
    public enum NameUse: Sendable, Equatable {
        case free
        /// A record that already leads to Devtop's tunnel (from an earlier link); reusing it is fine.
        case devtop
        /// Used for something else, such as `CNAME cname.vercel-dns.com`.
        case taken(String)
    }
    /// Looks the name up in the domain's DNS records. Nil when Cloudflare can't be asked.
    public static func use(of hostname: String, tunnel id: String?) async -> NameUse? {
        guard let q = hostname.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let records = await api("/dns_records?name=\(q)")?["result"] as? [[String: Any]] else { return nil }
        guard let r = records.first else { return .free }
        let type = r["type"] as? String ?? "", content = r["content"] as? String ?? ""
        if let id, type == "CNAME", content == "\(id).cfargotunnel.com" { return .devtop }
        return .taken("\(type) \(content)".trimmingCharacters(in: .whitespaces))
    }

    /// Deletes the name's DNS record, only when it still leads to Devtop's tunnel. Nil when done (or there was no
    /// record), otherwise why not.
    public static func deleteRecord(_ hostname: String, tunnel id: String?) async -> String? {
        guard let id else { return "Devtop doesn't know its tunnel, so the record was left in Cloudflare." }
        guard let q = hostname.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let records = await api("/dns_records?name=\(q)")?["result"] as? [[String: Any]] else {
            return "Couldn't reach Cloudflare. Delete \(hostname) in the Cloudflare dashboard."
        }
        guard let r = records.first else { return nil }
        guard r["type"] as? String == "CNAME", r["content"] as? String == "\(id).cfargotunnel.com", let rid = r["id"] as? String else {
            return "\(hostname) now points somewhere else, so its record was left as it is."
        }
        return await api("/dns_records/\(rid)", method: "DELETE") == nil ? "Cloudflare didn't delete the record. Delete \(hostname) in the Cloudflare dashboard." : nil
    }

    /// A read on the connected domain with the token in cloudflared's certificate. The certificate holds the
    /// domain's id and a token scoped to it; nothing is sent anywhere but Cloudflare.
    static func api(_ path: String, method: String = "GET") async -> [String: Any]? {
        guard let pem = try? String(contentsOfFile: folder + "/cert.pem", encoding: .utf8),
              let a = pem.range(of: "-----BEGIN ARGO TUNNEL TOKEN-----"), let b = pem.range(of: "-----END ARGO TUNNEL TOKEN-----"),
              let data = Data(base64Encoded: pem[a.upperBound..<b.lowerBound].filter { !$0.isWhitespace }),
              let token = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let zone = token["zoneID"], let key = token["apiToken"],
              let url = URL(string: "https://api.cloudflare.com/client/v4/zones/\(zone)" + path) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.httpMethod = method
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let (body, _) = try? await URLSession.shared.data(for: r),
              let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any], j["success"] as? Bool == true else { return nil }
        return j
    }
    /// Signs out: removes the login's certificate, so the next sign-in can pick another domain. Links already made
    /// keep working: their DNS records exist, and the tunnel's own credentials stay.
    public static func forgetDomain() {
        try? FileManager.default.removeItem(atPath: folder + "/cert.pem")
    }

    /// The id of Devtop's tunnel, creating it the first time.
    public static func ensureTunnel() throws -> String {
        if let id = try existing() { return id }
        let r = run(["tunnel", "create", tunnelName])
        guard r.ok else { throw DBTools.Failure(reason(r.text)) }
        if let id = try existing() { return id }
        throw DBTools.Failure("cloudflared created the tunnel but didn't list it.")
    }
    static func existing() throws -> String? {
        let r = run(["tunnel", "list", "--output", "json", "--name", tunnelName])
        guard r.ok else { throw DBTools.Failure(reason(r.text)) }
        return try id(inList: r.out)
    }
    /// Devtop's tunnel in what `tunnel list` printed. Nil only when the list was read and it isn't there: a list that
    /// can't be read isn't an empty one, and creating the tunnel again would fail. `null` is cloudflared's empty list.
    static func id(inList out: String) throws -> String? {
        let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == "null" { return nil }
        guard let list = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [[String: Any]] else {
            throw DBTools.Failure("cloudflared's list of tunnels couldn't be read. Update cloudflared in Settings › Sharing, then try again.")
        }
        // `tunnel list` leaves out deleted tunnels unless asked.
        return list.first { ($0["name"] as? String) == tunnelName }?["id"] as? String
    }
    /// Why a command failed, without cloudflared's own log lines around it (that a newer version is out, say).
    static func reason(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n").filter { $0.range(of: #"^\S+T\S+Z (INF|WRN|DBG) "#, options: .regularExpression) == nil }
            .map { $0.replacingOccurrences(of: #"^\S+T\S+Z (ERR|FTL) "#, with: "", options: .regularExpression) }
        let said = lines.joined(separator: "\n").lastLines
        return said.isEmpty ? "cloudflared failed without saying why." : said
    }

    /// Points `hostname` at the tunnel with a DNS record. Returns the name cloudflared actually created: it appends the
    /// connected domain to names outside it (shop.other.com becomes shop.other.com.example.com).
    public static func route(_ hostname: String) throws -> String {
        let r = run(["tunnel", "route", "dns", tunnelName, hostname])
        guard r.ok else {
            if r.text.contains("already exists") {
                throw DBTools.Failure("\(hostname) already has a DNS record in Cloudflare. Pick another name, or delete that record in the Cloudflare dashboard first.")
            }
            throw DBTools.Failure(reason(r.text))
        }
        return routedName(r.text) ?? hostname
    }
    static func routedName(_ output: String) -> String? {
        for pattern in [#"Added CNAME (\S+)"#, #"(\S+) is already configured to route"#] {
            if let m = output.range(of: pattern, options: .regularExpression) {
                let words = output[m].split(separator: " ")
                return String(words.first == "Added" ? words[2] : words[0])
            }
        }
        return nil
    }

    /// The connector's settings: one ingress rule per link that is on, then 404 for anything else.
    public static func config(tunnel id: String, links: [PermanentLink]) -> String {
        var y = "tunnel: \(id)\ncredentials-file: \(folder)/\(id).json\nno-autoupdate: true\ningress:\n"
        for l in links where l.on && !l.ngrok {
            y += "  - hostname: \(l.hostname)\n    service: http://127.0.0.1:\(l.via ?? l.port)\n"
            if let h = l.hostHeader { y += "    originRequest:\n      httpHostHeader: \(h)\n" }
        }
        return y + "  - service: http_status:404\n"
    }

    /// `out` is what it printed; `text` has its messages too. They are read apart: cloudflared logs while it answers.
    static func run(_ args: [String]) -> (ok: Bool, out: String, text: String) {
        guard let bin = QuickTunnel.binary else { return (false, "", "cloudflared isn't installed.") }
        let r = GitCLI.launch(bin, args, environment: ProcessInfo.processInfo.environment, timeout: 60)
        if r.timedOut { return (false, "", "Cloudflare didn't answer within a minute. Check your connection and try again.") }
        let out = String(decoding: r.data, as: UTF8.self)
        return (r.status == 0, out, out + "\n" + r.err)
    }
}

/// The end of a connector's output, for its last error.
private final class Tail: @unchecked Sendable { var text = "" }

/// The one cloudflared process that serves every permanent link. Restarted when the list changes.
public final class TunnelConnector: @unchecked Sendable {
    private var process: Process?
    /// Replaced connectors, still serving until the newest one has connected. Links added in quick succession leave
    /// several; one left behind would answer 404 for names it doesn't know.
    private var replaced: [Process] = []
    private let binary: String?
    /// Each start gets a number; output from a replaced process no longer reports.
    private var generation = 0
    /// Called on the main queue: true once the current process registered with Cloudflare, false if it stops.
    public var connected: ((Bool, String?) -> Void)?
    public init(binary: String? = QuickTunnel.binary) { self.binary = binary }
    public var pid: Int32? { process?.isRunning == true ? process?.processIdentifier : nil }

    /// Starts a connector with the new settings. A running one keeps serving until the new one has connected, so
    /// links that were already up never drop while one is added or removed.
    public func start(configPath: String) throws {
        guard let bin = binary ?? QuickTunnel.binary else { throw DBTools.Failure("cloudflared isn't installed.") }
        generation += 1
        let gen = generation
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["tunnel", "--config", configPath, "run", CloudflareAccount.tunnelName]
        p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
        let tail = Tail()
        // The connector's own output, next to its settings, for when a link won't come up.
        let logPath = (configPath as NSString).deletingPathExtension + ".log"
        if !FileManager.default.fileExists(atPath: logPath) { FileManager.default.createFile(atPath: logPath, contents: nil) }
        let log = FileHandle(forWritingAtPath: logPath)
        log?.seekToEndOfFile()
        out.fileHandleForReading.onOutput { [weak self] d in
            log?.write(d)
            let s = String(decoding: d, as: UTF8.self)
            tail.text = String((tail.text + s).suffix(2000))
            guard s.contains("Registered tunnel connection") else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                for old in self.replaced where old.isRunning { old.terminate() } // the new one serves now
                self.replaced = []
                self.connected?(true, nil)
            }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            log?.write(Data("devtop: cloudflared exited, status \(proc.terminationStatus)\n".utf8))
            let reason = proc.terminationReason == .uncaughtSignal || proc.terminationStatus == 0 ? nil
                : tail.text.components(separatedBy: "\n").last { $0.contains("ERR") }.map { String($0.drop { $0 != "E" }.prefix(200)) }
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.connected?(false, reason)
            }
        }
        try p.run()
        if let old = process, old.isRunning { old.terminationHandler = nil; replaced.append(old) }
        process = p
    }
    /// Stops serving every link.
    public func stop() {
        generation += 1
        for p in replaced + [process].compactMap({ $0 }) where p.isRunning { p.terminationHandler = nil; p.terminate() }
        process = nil; replaced = []
    }
}

extension String {
    var lastLines: String { components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(2).joined(separator: " ") }
}
