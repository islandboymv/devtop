import Foundation

// MARK: Servers you have used

/// A server this Mac has connected to before, from ~/.ssh/known_hosts.
public struct KnownServer: Sendable, Equatable, Identifiable {
    public let address: String, port: UInt16
    public var id: String { port == 22 ? address : "\(address):\(port)" }
    /// On your own network: a router, a Pi, another Mac.
    public let local: Bool
    public init(address: String, port: UInt16, local: Bool) { self.address = address; self.port = port; self.local = local }
}

public enum SSHKnown {
    public static var path: String { (SSHConfig.path as NSString).deletingLastPathComponent + "/known_hosts" }
    /// Code hosts are in known_hosts because git uses them, and nobody signs in there.
    static let gitHosts = ["github.com", "ssh.github.com", "gitlab.com", "altssh.gitlab.com", "bitbucket.org", "altssh.bitbucket.org", "codeberg.org", "git.sr.ht", "ssh.dev.azure.com", "vs-ssh.visualstudio.com", "gitea.com"]

    /// The servers not saved under a name yet, the latest first. Names ssh has scrambled (HashKnownHosts) can't be listed.
    public static func servers(file: String = path, saved: [SSHHost]) -> [KnownServer] {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }
        let have = Set(saved.flatMap { h in [h.address, h.alias].map { "\($0.lowercased()):\(h.port ?? 22)" } })
        var seen = Set<String>(), keys: [String: Int] = [:], out: [KnownServer] = []
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            let w = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard w.count >= 3, !w[0].hasPrefix("#"), !w[0].hasPrefix("@"), !w[0].hasPrefix("|") else { continue }
            let names = w[0].split(separator: ",").map { parse(String($0)) }
            // "web.example.com,203.0.113.5" is one server: its name says more than its address.
            guard let n = names.first(where: { !isAddress($0.0) }) ?? names.first, !n.0.contains("*"), !n.0.contains("?") else { continue }
            if names.contains(where: { have.contains("\($0.0):\($0.1)") || gitHosts.contains($0.0) }) { continue }
            guard seen.insert("\(n.0):\(n.1)").inserted else { continue }
            // The same machine by name and by address, on lines of their own: the name is kept.
            let key = w[2]
            if let i = keys[key], out[i].port == n.1 {
                if isAddress(out[i].address), !isAddress(n.0) { out[i] = KnownServer(address: n.0, port: n.1, local: isLocal(n.0)) }
                if isAddress(out[i].address) != isAddress(n.0) || !isAddress(n.0) { continue }
            }
            keys[key] = out.count
            out.append(KnownServer(address: n.0, port: n.1, local: isLocal(n.0)))
        }
        return out.enumerated().sorted { ($0.element.local ? 1 : 0, $0.offset) < ($1.element.local ? 1 : 0, $1.offset) }.map(\.element)
    }
    /// "[web.example.com]:2222" → the name and its port.
    static func parse(_ s: String) -> (String, UInt16) {
        guard s.hasPrefix("["), let e = s.lastIndex(of: "]") else { return (s.lowercased(), 22) }
        return (s[s.index(after: s.startIndex)..<e].lowercased(), UInt16(s[s.index(after: e)...].dropFirst()) ?? 22)
    }
    public static func isNumeric(_ s: String) -> Bool { isAddress(s) }
    static func isAddress(_ s: String) -> Bool { s.contains(":") || s.allSatisfy { $0.isNumber || $0 == "." } }
    static func isLocal(_ s: String) -> Bool {
        let p = s.split(separator: ".").compactMap { Int($0) }
        if p.count == 4 { return p[0] == 10 || p[0] == 127 || p[0] == 192 && p[1] == 168 || p[0] == 172 && (16...31).contains(p[1]) || p[0] == 169 && p[1] == 254 || p[0] == 100 && (64...127).contains(p[1]) }
        return s == "localhost" || s == "::1" || s.hasSuffix(".local") || s.hasSuffix(".lan") || s.hasSuffix(".home.arpa") || s.hasPrefix("fe80:") || s.hasPrefix("fd") && s.contains(":")
    }
}

// MARK: Saving one

extension SSHConfig {
    /// Names that work after `ssh`, without quoting.
    public static func validAlias(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 60 && !s.hasPrefix("-") && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }
    static func validValue(_ s: String) -> Bool { !s.hasPrefix("-") && !s.contains { $0.isNewline || $0.isWhitespace || $0 == "\"" || $0 == "#" } }
    /// The lines that go in the file.
    public static func entry(_ h: SSHHost) -> String {
        var l = ["Host \(h.alias)", "  HostName \(h.address)"]
        if let u = h.user, !u.isEmpty { l.append("  User \(u)") }
        if let p = h.port, p != 22 { l.append("  Port \(p)") }
        if let k = h.identity, !k.isEmpty { l += ["  IdentityFile \(k.contains(" ") ? "\"\(k)\"" : k)", "  IdentitiesOnly yes"] }
        return l.joined(separator: "\n") + "\n"
    }
    /// Adds a server, leaving everything already there as it is. ssh uses the first value it finds, so it goes before
    /// the blocks that match every host. A copy of the file as it was is kept beside it.
    public static func add(_ h: SSHHost, file: String = path) throws {
        struct Refused: LocalizedError { let errorDescription: String? }
        guard validAlias(h.alias) else { throw Refused(errorDescription: "Use letters, digits, dots and hyphens for the name.") }
        guard validValue(h.address), validValue(h.user ?? "") else { throw Refused(errorDescription: "The address and user can't hold spaces or quotes.") }
        guard !hosts(file: file).contains(where: { $0.alias == h.alias }) else { throw Refused(errorDescription: "\(h.alias) is already in your SSH config.") }
        let fm = FileManager.default, real = URL(fileURLWithPath: file).resolvingSymlinksInPath().path // a config kept with dotfiles stays a link
        let old = fm.fileExists(atPath: real) ? try String(contentsOfFile: real, encoding: .utf8) : ""
        var lines = old.components(separatedBy: "\n")
        let general = lines.firstIndex { l in
            let (k, v) = split(l.trimmingCharacters(in: .whitespaces))
            return k == "match" || k == "host" && v.split(whereSeparator: \.isWhitespace).contains { !$0.hasPrefix("!") && matches(h.alias, String($0)) }
        }
        if var at = general {
            while at > 0, lines[at - 1].trimmingCharacters(in: .whitespaces).hasPrefix("#") { at -= 1 } // its own comment stays with it
            lines.insert(contentsOf: entry(h).components(separatedBy: "\n"), at: at)
        } else {
            while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
            if !lines.isEmpty { lines.append("") }
            lines += entry(h).components(separatedBy: "\n")
        }
        try fm.createDirectory(atPath: (real as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let mode = (try? fm.attributesOfItem(atPath: real)[.posixPermissions]) ?? 0o600
        if !old.isEmpty { try old.write(toFile: real + ".before-devtop", atomically: true, encoding: .utf8); try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: real + ".before-devtop") }
        try lines.joined(separator: "\n").write(toFile: real, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: real)
    }
}

// MARK: Signing in

/// Why a server couldn't be looked at, and what to do about it.
public struct SSHTrouble: Error, Sendable, Equatable {
    public enum Kind: Sendable { case silent, refused, noSuchName, noRoute, newServer, changedKey, denied, tooMany, other }
    public let kind: Kind, title: String, text: String

    public init(_ kind: Kind, _ h: SSHHost, detail: String = "") {
        self.kind = kind
        let port = h.port ?? 22
        (title, text) = switch kind {
        case .silent: ("Nothing answers at \(h.address)", "The server may be off, its address may have changed, or a firewall only lets some networks in. Its provider's page says whether it's running.")
        case .refused: ("It's up, but SSH isn't on port \(port)", "The machine answered and turned the connection away. SSH may be stopped or moved to another port.")
        case .noSuchName: ("\(h.address) has no address", "The name doesn't exist in DNS. Check the spelling, or whether the domain has lapsed.")
        case .noRoute: ("This Mac can't get to \(h.address)", "Check your connection, or the VPN it's behind.")
        case .newServer: ("You haven't connected to it from this Mac yet", "Connect once in your terminal and confirm it's the right server. After that Devtop can check it.")
        case .changedKey: ("It isn't the server this Mac remembers", "Its identity changed. That is normal after a reinstall, or when the address went to another machine; otherwise someone may be in between. Don't sign in until you know which.")
        case .denied: ("It didn't accept your key", "The server doesn't know the key for \(h.user ?? NSUserName()), or the key has a passphrase that your terminal asks for. Connect in your terminal to see which.")
        case .tooMany: ("It stopped after too many keys", "Your Mac offered every key it has. Saying which one this server uses fixes it.")
        case .other: ("ssh couldn't sign in", detail.isEmpty ? "It gave no reason." : detail)
        }
    }
    /// What ssh printed, as one of these.
    static func read(_ err: String, _ h: SSHHost) -> SSHTrouble {
        let e = err.lowercased()
        func has(_ s: String...) -> Bool { s.contains { e.contains($0) } }
        if has("host identification has changed") { return .init(.changedKey, h) }
        if has("host key verification failed", "no matching host key fingerprint") { return .init(.newServer, h) }
        if has("too many authentication failures") { return .init(.tooMany, h) }
        if has("permission denied (", "no supported authentication methods") { return .init(.denied, h) }
        if has("could not resolve hostname") { return .init(.noSuchName, h) }
        if has("connection refused") { return .init(.refused, h) }
        if has("no route to host", "network is unreachable", "network is down") { return .init(.noRoute, h) }
        if has("timed out", "timeout") { return .init(.silent, h) }
        return .init(.other, h, detail: err.split(whereSeparator: \.isNewline).map(String.init).last { !$0.hasPrefix("**") } ?? "")
    }
}

// MARK: Health

/// How a server is doing, read in one sign-in. Nothing on it is changed.
public struct ServerHealth: Sendable, Equatable {
    public struct Disk: Sendable, Equatable { public let mount: String, used: Int64, total: Int64; public var share: Double { total > 0 ? Double(used) / Double(total) : 0 } }
    public struct Container: Sendable, Equatable, Identifiable { public let name: String, state: String, status: String, image: String; public var id: String { name }
        public var bad: Bool { state == "restarting" || state == "dead" || status.contains("(unhealthy)") || state == "exited" && !status.hasPrefix("Exited (0)") } }
    public struct Port: Sendable, Equatable { public let port: UInt16, program: String?, open: Bool }
    public struct Certificate: Sendable, Equatable { public let name: String, until: Date }
    public var system = "", kernel = ""
    public var uptime: TimeInterval?
    public var load: Double?, cores = 1
    public var memoryTotal: Int64 = 0, memoryFree: Int64?
    public var disks: [Disk] = []
    public var rebootNeeded = false
    public var updates: Int?, security: Int?
    public var failed: [String] = []
    public var containers: [Container] = []
    public var ports: [Port] = []
    public var certificates: [Certificate] = []
    public var at = Date()
    public init() {}
    /// Made up, for demo mode and previews.
    public static var sample: ServerHealth {
        var h = ServerHealth()
        h.system = "Ubuntu 26.04 LTS"; h.kernel = "Linux 7.0"; h.uptime = 41 * 86400; h.load = 0.42; h.cores = 2
        h.memoryTotal = 4 << 30; h.memoryFree = Int64(1.7 * Double(1 << 30)); h.disks = [Disk(mount: "/", used: 69 << 30, total: 80 << 30)]
        h.security = 3; h.updates = 14
        h.containers = [Container(name: "shop-web", state: "running", status: "Up 6 days (healthy)", image: "shop/web:2.3"), Container(name: "shop-queue", state: "running", status: "Up 6 days", image: "shop/web:2.3")]
        h.ports = [Port(port: 22, program: "sshd", open: true), Port(port: 443, program: "caddy", open: true), Port(port: 5432, program: "postgres", open: false), Port(port: 6379, program: "redis-server", open: false)]
        h.certificates = [Certificate(name: "shop.example.com", until: Date().addingTimeInterval(64 * 86400))]
        return h
    }

    public struct Finding: Sendable, Equatable { public let text: String, serious: Bool }
    /// What is worth doing something about, the serious first.
    public var findings: [Finding] {
        var f: [Finding] = []
        for d in disks where d.share >= 0.85 { f.append(.init(text: "\(d.mount == "/" ? "The disk" : d.mount) is \(Int(d.share * 100))% full", serious: d.share >= 0.95)) }
        for c in certificates {
            let days = Int((c.until.timeIntervalSince(at) / 86400).rounded(.down))
            if days < 0 { f.append(.init(text: "The certificate for \(c.name) has expired", serious: true)) }
            else if days < 21 { f.append(.init(text: "The certificate for \(c.name) ends in \(days) \(days == 1 ? "day" : "days")", serious: days < 7)) }
        }
        for s in failed { f.append(.init(text: "\(s) has failed", serious: true)) }
        for c in containers where c.bad { f.append(.init(text: "The container \(c.name) \(c.state == "running" ? "is unhealthy" : c.state == "restarting" ? "keeps restarting" : "stopped with an error")", serious: true)) }
        if let free = memoryFree, memoryTotal > 0, Double(free) / Double(memoryTotal) < 0.08 { f.append(.init(text: "Almost no memory is left", serious: true)) }
        if let load, load > Double(cores) * 2 { f.append(.init(text: "It has more work than it can keep up with", serious: false)) }
        if let security, security > 0 { f.append(.init(text: "\(security) security \(security == 1 ? "update" : "updates") waiting", serious: false)) }
        if rebootNeeded { f.append(.init(text: "It needs a restart to finish an update", serious: false)) }
        return f.enumerated().sorted { ($0.element.serious ? 0 : 1, $0.offset) < ($1.element.serious ? 0 : 1, $1.offset) }.map(\.element)
    }
    /// Databases and caches it runs, which a tunnel can bring here.
    public var services: [(name: String, port: UInt16)] {
        let known: [UInt16: String] = [5432: "PostgreSQL", 3306: "MySQL", 6379: "Redis", 27017: "MongoDB", 9200: "Elasticsearch", 7700: "Meilisearch", 11211: "Memcached", 5672: "RabbitMQ", 8123: "ClickHouse"]
        var seen = Set<UInt16>()
        return ports.compactMap { p in known[p.port].flatMap { seen.insert(p.port).inserted ? ($0, p.port) : nil } }.sorted { $0.1 < $1.1 }
    }

    /// Only reads. Each part is skipped where its command isn't there or isn't allowed.
    static let script = #"""
    export LC_ALL=C PATH="$PATH:/usr/local/bin:/usr/sbin:/sbin"
    echo "@system"; if [ -r /etc/os-release ]; then (. /etc/os-release; echo "$PRETTY_NAME"); else echo "$(sw_vers -productName 2>/dev/null) $(sw_vers -productVersion 2>/dev/null)"; fi; uname -sr
    echo "@uptime"; cut -d' ' -f1 /proc/uptime 2>/dev/null || echo "boot $(sysctl -n kern.boottime 2>/dev/null | sed 's/.*{ sec = \([0-9]*\).*/\1/')"
    echo "@load"; cut -d' ' -f1 /proc/loadavg 2>/dev/null || sysctl -n vm.loadavg 2>/dev/null | tr -d '{}'
    echo "@cores"; getconf _NPROCESSORS_ONLN 2>/dev/null
    echo "@memory"; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo 2>/dev/null || echo "bytes $(sysctl -n hw.memsize 2>/dev/null)"
    echo "@disk"; df -Pk 2>/dev/null
    echo "@reboot"; [ -e /var/run/reboot-required ] && echo yes
    echo "@updates"; if [ -r /var/lib/update-notifier/updates-available ]; then cat /var/lib/update-notifier/updates-available; fi
    echo "@failed"; systemctl --failed --no-legend --plain 2>/dev/null
    echo "@containers"; command -v docker >/dev/null 2>&1 && docker ps -a --format '{{.Names}}|{{.State}}|{{.Status}}|{{.Image}}' 2>/dev/null </dev/null
    echo "@ports"; ss -ltnpH 2>/dev/null || netstat -an -p tcp 2>/dev/null | grep LISTEN
    echo "@certificates"; if command -v openssl >/dev/null 2>&1; then { ls /etc/letsencrypt/live/*/cert.pem 2>/dev/null; grep -rhoE '^[[:space:]]*ssl_certificate[[:space:]]+[^;]+' /etc/nginx/sites-enabled /etc/nginx/conf.d 2>/dev/null | awk '{print $2}' | grep -v /letsencrypt/; } | sort -u | head -40 | while read -r f; do
      [ -r "$f" ] && echo "$(openssl x509 -noout -enddate -in "$f" 2>/dev/null </dev/null)|$(openssl x509 -noout -subject -in "$f" 2>/dev/null </dev/null)|$f"; done; fi
    echo "@end"
    """#

    static func parse(_ text: String, now: Date = Date()) -> ServerHealth? {
        var parts: [String: [String]] = [:], at = ""
        for l in text.components(separatedBy: "\n") {
            if l.hasPrefix("@"), !l.contains(" ") { at = String(l.dropFirst()); parts[at] = parts[at] ?? [] } // a login banner before it is left out
            else if !at.isEmpty, !l.trimmingCharacters(in: .whitespaces).isEmpty { parts[at]!.append(l) }
        }
        guard parts["end"] != nil else { return nil }
        func first(_ k: String) -> String? { parts[k]?.first?.trimmingCharacters(in: .whitespaces) }
        var h = ServerHealth(); h.at = now
        h.system = first("system") ?? ""; h.kernel = (parts["system"]?.dropFirst().first) ?? ""
        if let u = first("uptime") { h.uptime = u.hasPrefix("boot ") ? Double(u.dropFirst(5)).map { now.timeIntervalSince1970 - $0 } : Double(u) }
        h.load = first("load")?.split(separator: " ").first.flatMap { Double($0) }
        h.cores = max(1, first("cores").flatMap(Int.init) ?? 1)
        for l in parts["memory"] ?? [] {
            let w = l.split(whereSeparator: \.isWhitespace); guard w.count > 1, let n = Int64(w[1]) else { continue }
            if w[0] == "MemTotal:" { h.memoryTotal = n << 10 } else if w[0] == "MemAvailable:" { h.memoryFree = n << 10 } else if w[0] == "bytes" { h.memoryTotal = n }
        }
        let skip = ["tmpfs", "devtmpfs", "overlay", "squashfs", "udev", "none", "shm", "devfs", "efivarfs", "map"]
        var devices = Set<String>()
        for l in (parts["disk"] ?? []).dropFirst() {
            let w = l.split(whereSeparator: \.isWhitespace).map(String.init)
            guard w.count >= 6, let total = Int64(w[1]), let used = Int64(w[2]), total > 1 << 20, !skip.contains(w[0]), w[0].hasPrefix("/dev/") || w[5] == "/" else { continue } // under 1 GB is a boot partition
            let mount = w[5...].joined(separator: " ")
            guard !mount.hasPrefix("/snap"), !mount.hasPrefix("/boot"), !mount.hasPrefix("/var/lib/docker"), !mount.hasPrefix("/System/Volumes/"), !mount.hasPrefix("/Library/"), devices.insert(w[0]).inserted else { continue }
            h.disks.append(Disk(mount: mount, used: used << 10, total: total << 10))
        }
        h.rebootNeeded = first("reboot") == "yes"
        for l in parts["updates"] ?? [] {
            guard let n = l.split(separator: " ").first.flatMap({ Int($0) }) else { continue }
            if l.contains("security") { h.security = n } else if l.contains("can be") { h.updates = n }
        }
        h.failed = (parts["failed"] ?? []).compactMap { $0.split(whereSeparator: \.isWhitespace).first { $0.contains(".") }.map(String.init) }
        h.containers = (parts["containers"] ?? []).compactMap { l in
            let w = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            return w.count >= 4 ? Container(name: w[0], state: w[1], status: w[2], image: w[3]) : nil
        }
        var ports: [UInt16: Port] = [:]
        for l in parts["ports"] ?? [] {
            let w = l.split(whereSeparator: \.isWhitespace).map(String.init)
            guard w.count >= 4, let i = w[3].lastIndex(where: { $0 == ":" || $0 == "." }), let p = UInt16(w[3][w[3].index(after: i)...]) else { continue }
            let on = w[3][..<i], program = l.range(of: #"\(\("([^"]+)""#, options: .regularExpression).map { String(l[$0].dropFirst(3).dropLast()) }
            let open = !(on.hasPrefix("127.") || on.contains("::1") || on == "localhost")
            ports[p] = Port(port: p, program: ports[p]?.program ?? program, open: open || ports[p]?.open == true)
        }
        h.ports = ports.values.sorted { $0.port < $1.port }
        let date = DateFormatter(); date.locale = Locale(identifier: "en_US_POSIX"); date.dateFormat = "MMM d HH:mm:ss yyyy zzz"
        var named = Set<String>()
        h.certificates = (parts["certificates"] ?? []).compactMap { l in
            let w = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard w.count == 3, let until = date.date(from: w[0].replacingOccurrences(of: "notAfter=", with: "").split(separator: " ").joined(separator: " ")) else { return nil }
            let name = w[1].range(of: #"CN ?= ?[^,/]+"#, options: .regularExpression).map { w[1][$0].split(separator: "=")[1].trimmingCharacters(in: .whitespaces) } ?? (w[2] as NSString).lastPathComponent
            return named.insert(name).inserted ? Certificate(name: name, until: until) : nil
        }.sorted { $0.until < $1.until }
        return h
    }
}

public enum SSHServer {
    /// Tests sign in to a server of their own with their own config file.
    nonisolated(unsafe) static var config: String?
    /// Never asks for anything, never trusts a server by itself, and opens none of the forwards the config sets up.
    static func options(_ extra: [String] = []) -> [String] {
        (config.map { ["-F", $0] } ?? []) + ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=yes", "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no", "-o", "ForwardX11=no", "-o", "RemoteCommand=none", "-o", "PermitLocalCommand=no", "-o", "LogLevel=ERROR"] + extra
    }
    static func ssh(_ args: [String], input: String? = nil, timeout: Double = 30) -> GitCLI.Output {
        var env = ProcessInfo.processInfo.environment; env["LC_ALL"] = "C"; env["SSH_ASKPASS_REQUIRE"] = "never"
        return GitCLI.launch("/usr/bin/ssh", args, environment: env, input: input, timeout: timeout)
    }
    /// Signs in with your own ssh setup and looks at how the server is doing.
    public static func look(_ h: SSHHost) -> Result<ServerHealth, SSHTrouble> {
        let r = ssh(options() + ["--", h.alias, "sh -s"], input: ServerHealth.script)
        if let health = ServerHealth.parse(String(decoding: r.data, as: UTF8.self)) { return .success(health) }
        if r.timedOut { return .failure(SSHTrouble(.other, h, detail: "It signed in, but the answer took too long.")) }
        // A router or a git server lets you in and has no shell.
        if r.status != 255 { return .failure(SSHTrouble(.other, h, detail: "It let you in, but it doesn't run ordinary commands.")) }
        return .failure(SSHTrouble.read(r.err, h))
    }
    /// Whether a key alone opens a server.
    public static func accepts(_ h: SSHHost, key: String) -> Result<Void, SSHTrouble> {
        let r = ssh(options(["-i", key, "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "PreferredAuthentications=publickey", "-o", "ControlPath=none"]) + ["--", h.alias, "exit 0"], timeout: 20)
        return r.status != 255 && !r.timedOut ? .success(()) : .failure(SSHTrouble.read(r.err, h))
    }
    /// Opens a tunnel that stays until it is stopped, also when Devtop quits. Returns what went wrong within a few seconds.
    public static func open(_ alias: String, _ f: SSHForward) -> String? {
        let log = NSTemporaryDirectory() + "devtop-tunnel-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: log) }
        var cmd = SSHConfig.tunnelCommand(host: alias, f)
        if let config { cmd = cmd.replacingOccurrences(of: "ssh -N", with: "ssh -F \(Shell.quote(config)) -N") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "nohup \(cmd) >/dev/null 2>\(Shell.quote(log)) </dev/null & echo $!"]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "ssh couldn't be started." }
        let pid = Int32(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        p.waitUntilExit()
        for _ in 0..<50 {
            usleep(200_000)
            if pid <= 0 || kill(pid, 0) != 0 {
                let t = SSHTrouble.read((try? String(contentsOfFile: log, encoding: .utf8)) ?? "", SSHHost(alias: alias))
                return t.title + ". " + t.text
            }
            if SSHConfig.reach(SSHHost(alias: "", hostName: "127.0.0.1", port: f.local), timeout: 0.2)?.time != nil { return nil }
        }
        kill(pid, SIGTERM)
        return "It didn't open within ten seconds."
    }
    /// Forgets a server's remembered identity; ssh-keygen keeps the old file as known_hosts.old.
    public static func forget(_ name: String) {
        _ = GitCLI.launch("/usr/bin/ssh-keygen", ["-R", name], environment: ProcessInfo.processInfo.environment, timeout: 10)
    }
}

// MARK: Keys

public struct SSHKey: Sendable, Equatable, Identifiable {
    public let name: String, path: String, comment: String
    /// "Ed25519", "RSA 4096".
    public var type = "", fingerprint = ""
    public var made: Date?
    /// ssh-agent holds it, so it opens servers without asking.
    public var loaded = false
    public var id: String { name }
    /// The private half's path, which is only ever handed to ssh.
    public var privatePath: String { String(path.dropLast(4)) }
    public var weak: Bool { type.hasPrefix("DSA") || type.hasPrefix("RSA") && (Int(type.split(separator: " ").last ?? "") ?? 4096) < 2048 }
    public init(name: String, path: String, comment: String, type: String = "", fingerprint: String = "", made: Date? = nil, loaded: Bool = false) {
        self.name = name; self.path = path; self.comment = comment; self.type = type; self.fingerprint = fingerprint; self.made = made; self.loaded = loaded
    }

    /// Every public key in ~/.ssh with what ssh-keygen and ssh-agent say about it.
    public static func all(folder: String = NSHomeDirectory() + "/.ssh") -> [SSHKey] {
        let env = ProcessInfo.processInfo.environment
        let agent = GitCLI.launch("/usr/bin/ssh-add", ["-l"], environment: env, timeout: 5).text
        return SSHConfig.publicKeys(folder: folder).map { k in
            var key = SSHKey(name: k.name, path: k.path, comment: k.comment)
            // "256 SHA256:abc… me@laptop (ED25519)"
            let w = GitCLI.launch("/usr/bin/ssh-keygen", ["-lf", k.path], environment: env, timeout: 5).text.split(whereSeparator: \.isWhitespace).map(String.init)
            if w.count >= 3 {
                let t = w.last!.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
                key.type = t == "ED25519" ? "Ed25519" : t.hasSuffix("-SK") ? "Security key" : "\(t) \(w[0])"
                key.fingerprint = w[1]; key.loaded = agent.contains(w[1])
            }
            key.made = (try? FileManager.default.attributesOfItem(atPath: k.path))?[.creationDate] as? Date
            return key
        }
    }
    /// Whether the key asks for a passphrase. ssh-keygen tries it with an empty one and only says yes or no; what it
    /// prints isn't read. Nil without the private half.
    public static func passphrase(_ k: SSHKey) -> Bool? {
        guard FileManager.default.fileExists(atPath: k.privatePath) else { return nil }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen"); p.arguments = ["-y", "-P", "", "-f", k.privatePath]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        let ended = p.signalsEnd()
        guard (try? p.run()) != nil else { return nil }
        ended.wait(); return p.terminationStatus != 0
    }
    /// The saved servers set to use it.
    public func servers(_ hosts: [SSHHost]) -> [SSHHost] {
        hosts.filter { h in h.identity.map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath == privatePath } ?? false }
    }
    /// ssh offers these to every server that isn't told which to use.
    public var usual: Bool { ["id_ed25519", "id_rsa", "id_ecdsa", "id_ed25519_sk", "id_ecdsa_sk"].contains(name) }
}

// MARK: A project's server

public enum DeployServer {
    /// What a project's GitHub workflows say about where it is deployed.
    public struct Hint: Sendable, Equatable {
        /// The workflow signs in to a server.
        public let workflow: String
        /// The saved or known server it names, when the address isn't kept as a secret.
        public let server: String?
        /// The folder it works in there.
        public let folder: String?
    }
    public static func hint(_ root: String, servers: [String]) -> Hint? {
        let fm = FileManager.default
        // The repository may be the folder above the saved one.
        for dir in [root, (root as NSString).deletingLastPathComponent] {
            let flows = dir + "/.github/workflows"
            for f in ((try? fm.contentsOfDirectory(atPath: flows)) ?? []).sorted() where f.hasSuffix(".yml") || f.hasSuffix(".yaml") {
                guard let text = try? String(contentsOfFile: flows + "/" + f, encoding: .utf8) else { continue }
                let body = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
                guard body.range(of: #"(^|[\s;&|(])(ssh|scp|rsync)\s+-?\S|appleboy/(ssh|scp)-action|ssh-deploy|rsync-deploy"#, options: .regularExpression) != nil else { continue }
                let named = servers.first { s in body.range(of: "(?<![\\w.-])" + NSRegularExpression.escapedPattern(for: s) + "(?![\\w-]|\\.\\w)", options: .regularExpression) != nil }
                let folder = body.range(of: #"(?<![\w$}/])/(opt|srv|var/www|home|root|app|apps)/[\w./-]+"#, options: .regularExpression).map { String(body[$0]) }
                    .map { p in (p as NSString).pathExtension.isEmpty ? p : (p as NSString).deletingLastPathComponent }
                return Hint(workflow: f, server: named, folder: folder)
            }
            if fm.fileExists(atPath: dir + "/.git") { break }
        }
        return nil
    }
}
