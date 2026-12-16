import Foundation

/// A server from ~/.ssh/config.
public struct SSHHost: Sendable, Hashable, Identifiable {
    public var alias: String
    public var hostName: String?
    public var user: String?
    public var port: UInt16?
    public var identity: String?
    public var jump: String?
    /// Port forwards the config already sets up for it ("LocalForward 5433 localhost:5432").
    public var forwards: [SSHForward]
    public var file: String
    public var id: String { alias }
    /// Where it connects: its HostName, else the alias itself.
    public var address: String { hostName ?? alias }
    /// "deploy@203.0.113.5:2222"
    public var summary: String { (user.map { $0 + "@" } ?? "") + address + (port.map { $0 == 22 ? "" : ":\($0)" } ?? "") }
    public init(alias: String, hostName: String? = nil, user: String? = nil, port: UInt16? = nil, identity: String? = nil, jump: String? = nil,
                forwards: [SSHForward] = [], file: String = "") {
        self.alias = alias; self.hostName = hostName; self.user = user; self.port = port; self.identity = identity; self.jump = jump
        self.forwards = forwards; self.file = file
    }
}

/// A local port that leads to a port on (or behind) a server.
public struct SSHForward: Sendable, Hashable, Codable {
    public var local: UInt16
    public var remoteHost: String
    public var remotePort: UInt16
    public init(local: UInt16, remoteHost: String = "localhost", remotePort: UInt16) {
        self.local = local; self.remoteHost = remoteHost; self.remotePort = remotePort
    }
    /// "5433 → localhost:5432"
    public var phrase: String { "\(local) → \(remoteHost):\(remotePort)" }
    /// "LocalForward" values and -L arguments: "5433 localhost:5432", "5433:localhost:5432", "127.0.0.1:5433:db:5432".
    public static func parse(_ s: String) -> SSHForward? {
        let parts = s.replacingOccurrences(of: " ", with: ":").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        let tail = parts.suffix(3)
        guard tail.count == 3, let l = UInt16(tail[tail.startIndex]), let r = UInt16(tail[tail.startIndex + 2]) else { return nil }
        return SSHForward(local: l, remoteHost: tail[tail.startIndex + 1], remotePort: r)
    }
}

public enum SSHConfig {
    public static var path = NSHomeDirectory() + "/.ssh/config"

    /// The named hosts in the config and the files it includes; wildcard patterns are left out, but what they set
    /// fills in the hosts they match (the first value wins, as with ssh).
    public static func hosts(file: String = path) -> [SSHHost] {
        var blocks: [(patterns: [String], options: [(String, String)], file: String)] = []
        read(file, into: &blocks, depth: 0)
        var out: [SSHHost] = []
        // A block's later patterns that are addresses ("Host web 203.0.113.5") name the same server, not another.
        let names = blocks.flatMap { b in
            b.patterns.filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
                .enumerated().filter { $0.offset == 0 || !($0.element.contains(".") || $0.element.contains(":")) }.map { ($0.element, b.file) }
        }
        var seen = Set<String>()
        for (name, file) in names where seen.insert(name).inserted {
            var h = SSHHost(alias: name, file: file)
            var set = Set<String>()
            for b in blocks where b.patterns.contains(where: { matches(name, $0) }) && !b.patterns.contains(where: { $0.hasPrefix("!") && matches(name, String($0.dropFirst())) }) {
                for (k, v) in b.options {
                    if k == "localforward" { if let f = SSHForward.parse(v) { h.forwards.append(f) }; continue }
                    guard set.insert(k).inserted else { continue }
                    switch k {
                    case "hostname": h.hostName = v
                    case "user": h.user = v
                    case "port": h.port = UInt16(v)
                    case "identityfile": h.identity = v
                    case "proxyjump": h.jump = v
                    default: break
                    }
                }
            }
            out.append(h)
        }
        return out
    }

    private static func read(_ file: String, into blocks: inout [(patterns: [String], options: [(String, String)], file: String)], depth: Int) {
        guard depth < 5, let text = try? String(contentsOfFile: file, encoding: .utf8) else { return }
        // Options before any Host line apply to every host.
        blocks.append((["*"], [], file))
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let (key, value) = split(line)
            switch key {
            case "host": blocks.append((value.split(whereSeparator: \.isWhitespace).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }, [], file))
            case "match": blocks.append(([], [], file)) // conditional blocks: their options aren't applied
            case "include":
                let current = blocks[blocks.count - 1].patterns
                for pattern in value.split(whereSeparator: \.isWhitespace) {
                    var p = String(pattern)
                    if p.hasPrefix("~") { p = NSHomeDirectory() + p.dropFirst() } else if !p.hasPrefix("/") { p = NSHomeDirectory() + "/.ssh/" + p }
                    for f in expand(p) { read(f, into: &blocks, depth: depth + 1) }
                }
                blocks.append((current, [], file))
            default: blocks[blocks.count - 1].options.append((key, value))
            }
        }
    }

    static func split(_ line: String) -> (String, String) {
        let i = line.firstIndex { $0 == " " || $0 == "\t" || $0 == "=" } ?? line.endIndex
        let key = line[..<i].lowercased()
        var rest = line[i...].drop { $0 == " " || $0 == "\t" || $0 == "=" }
        if rest.hasPrefix("\""), rest.hasSuffix("\""), rest.count > 1 { rest = rest.dropFirst().dropLast() }
        return (key, String(rest))
    }

    /// Glob matching as ssh does it: * and ?.
    static func matches(_ name: String, _ pattern: String) -> Bool {
        fnmatch(pattern, name, 0) == 0
    }
    static func expand(_ pattern: String) -> [String] {
        guard pattern.contains("*") || pattern.contains("?") else { return [pattern] }
        let dir = (pattern as NSString).deletingLastPathComponent, glob = (pattern as NSString).lastPathComponent
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted().filter { matches($0, glob) }.map { dir + "/" + $0 }
    }

    /// Whether a server's SSH port answers.
    public enum Reach: Sendable, Equatable {
        case answers(TimeInterval)
        /// The machine is up and said no: nothing listens there.
        case refused
        case silent, noSuchName, noRoute
        public var time: TimeInterval? { if case .answers(let t) = self { t } else { nil } }
    }
    /// Whether the server answers on its SSH port, and how fast. Opens a TCP connection and closes it: no login. Nil behind another server.
    public static func reach(_ h: SSHHost, timeout: TimeInterval = 3) -> Reach? {
        guard h.jump == nil else { return nil } // only ssh itself can tell
        var why = Reach.silent
        let start = Date()
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(h.address, String(h.port ?? 22), &hints, &res) == 0, let first = res else { return .noSuchName }
        defer { freeaddrinfo(res) }
        var ai: UnsafeMutablePointer<addrinfo>? = first
        while let a = ai {
            let fd = socket(a.pointee.ai_family, a.pointee.ai_socktype, a.pointee.ai_protocol)
            if fd >= 0 {
                defer { close(fd) }
                _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
                let r = connect(fd, a.pointee.ai_addr, a.pointee.ai_addrlen)
                if r == 0 { return .answers(Date().timeIntervalSince(start)) }
                if errno == ENETUNREACH || errno == EHOSTUNREACH || errno == ENETDOWN { why = .noRoute }
                else if errno == ECONNREFUSED { why = .refused }
                else if errno == EINPROGRESS {
                    var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    if poll(&p, 1, Int32(timeout * 1000)) == 1 {
                        var err: Int32 = 0; var len = socklen_t(MemoryLayout<Int32>.size)
                        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
                        if err == 0 { return .answers(Date().timeIntervalSince(start)) }
                        why = err == ECONNREFUSED ? .refused : err == EHOSTUNREACH || err == ENETUNREACH ? .noRoute : .silent
                    }
                }
            }
            ai = a.pointee.ai_next
        }
        return why
    }

    /// The command for a stack part that keeps a tunnel open: it fails at once when the local port is taken, notices
    /// a dead connection within a minute and never asks for input, so a missing key shows as a failed start.
    public static func tunnelCommand(host: String, _ f: SSHForward) -> String {
        "ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=20 -o ServerAliveCountMax=3 -o BatchMode=yes -L 127.0.0.1:\(f.local):\(f.remoteHost):\(f.remotePort) \(Shell.quote(host))"
    }
    /// A tunnel part's host and forward, read back from its command.
    public static func tunnel(in command: String) -> (host: String, forward: SSHForward)? {
        let words = command.split(separator: " ").map(String.init)
        guard words.first.map({ ($0 as NSString).lastPathComponent == "ssh" }) == true, let i = words.firstIndex(of: "-L"), i + 1 < words.count,
              let f = SSHForward.parse(words[i + 1]), let host = words.last, host != words[i + 1] else { return nil }
        return (host.trimmingCharacters(in: CharacterSet(charactersIn: "'")), f)
    }

    /// Public keys in ~/.ssh: name and the key's comment. Private keys are never read.
    public static func publicKeys(folder: String = NSHomeDirectory() + "/.ssh") -> [(name: String, path: String, comment: String)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".pub") }.sorted().compactMap { f in
            let p = folder + "/" + f
            guard let t = try? String(contentsOfFile: p, encoding: .utf8) else { return nil }
            let parts = t.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 2)
            return (String(f.dropLast(4)), p, parts.count > 2 ? String(parts[2]) : String(parts.first ?? ""))
        }
    }
}
