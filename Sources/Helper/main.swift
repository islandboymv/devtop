import Darwin
import Engine
import Foundation

// devtop-helper: the only part of Devtop that runs as root, as a LaunchDaemon. It does three things and nothing else:
//   • writes and removes /etc/resolver/<domain> files that start with Devtop's marker (never anyone else's);
//   • adds Devtop's loopback address to lo0;
//   • loads pf rules in its own anchor that forward ports 80 and 443 on that address to devtopd's unprivileged ports.
// Only root and the person who installed it may connect (checked with LOCAL_PEERCRED). It never trusts certificates and
// never runs commands it was sent: every request is checked against fixed paths, loopback addresses and port ranges.

typealias H = LocalDomainsHelper
setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) { print("\(ISO8601DateFormatter().string(from: Date())) \(s)") }

guard geteuid() == 0 else { log("devtop-helper must run as root"); exit(1) }
struct Config: Codable { var uid: UInt32 }
guard let cd = FileManager.default.contents(atPath: H.config), let config = try? JSONDecoder().decode(Config.self, from: cd), config.uid != 0 else {
    log("missing or invalid \(H.config)"); exit(1)
}

@discardableResult
func run(_ path: String, _ args: [String]) -> (Int32, String) {
    // The helper runs for weeks in a plain loop with no run loop to drain autorelease pools, so every pipe is closed here
    // and every request runs in its own pool; otherwise file handles pile up until it can't open anything.
    autoreleasepool {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        defer { try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close() }
        do { try p.run() } catch { return (-1, "\(error)") }
        try? pipe.fileHandleForWriting.close()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self))
    }
}

let resolverDir = "/etc/resolver"
func ours(_ file: String) -> Bool {
    guard let t = try? String(contentsOfFile: file, encoding: .utf8) else { return false }
    return t.hasPrefix(H.marker)
}
func aliasOn(_ address: String) -> Bool { run("/sbin/ifconfig", ["lo0"]).1.contains("inet \(address) ") }
func forwardingOn() -> Bool { run("/sbin/pfctl", ["-a", H.anchor, "-s", "nat"]).1.contains("rdr pass") }

func loadState() -> HelperState? {
    FileManager.default.contents(atPath: H.stateFile).flatMap { try? JSONDecoder().decode(HelperState.self, from: $0) }
}
func saveState(_ s: HelperState?) {
    guard let s, let d = try? JSONEncoder().encode(s) else { try? FileManager.default.removeItem(atPath: H.stateFile); return }
    try? FileManager.default.createDirectory(atPath: H.folder, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: H.stateFile, contents: d, attributes: [.posixPermissions: 0o600])
}

/// Makes the system match `s`, or removes everything when `s` is nil. Returns the names left alone because another tool owns them.
func apply(_ s: HelperState?, previous: HelperState?) -> (conflicts: [String], error: String?) {
    let fm = FileManager.default
    var conflicts: [String] = [], errors: [String] = []
    // Resolver files.
    let want = Set(s?.resolvers.map { $0.lowercased() } ?? [])
    try? fm.createDirectory(atPath: resolverDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    for f in (try? fm.contentsOfDirectory(atPath: resolverDir)) ?? [] where !want.contains(f) && ours(resolverDir + "/" + f) {
        try? fm.removeItem(atPath: resolverDir + "/" + f)
    }
    if let s {
        for name in want.sorted() {
            let path = resolverDir + "/" + name
            if fm.fileExists(atPath: path) && !ours(path) { conflicts.append(name); continue }
            let text = H.resolverFile(name, dnsPort: s.dnsPort)
            if (try? String(contentsOfFile: path, encoding: .utf8)) != text {
                do {
                    try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
                    chmod(path, 0o644)
                } catch { errors.append("could not write \(path): \((error as NSError).localizedDescription)") }
            }
        }
    }
    // The loopback alias.
    if let old = previous?.address, old != s?.address, aliasOn(old) { run("/sbin/ifconfig", ["lo0", "-alias", old]) }
    if let a = s?.address, !aliasOn(a) {
        let r = run("/sbin/ifconfig", ["lo0", "alias", a, "netmask", "255.255.255.255", "up"])
        if r.0 != 0 { errors.append("ifconfig: \(r.1.trimmingCharacters(in: .whitespacesAndNewlines))") }
    }
    // Forwarding.
    if let s, let http = s.httpTarget, let https = s.httpsTarget {
        let rules = H.rules(address: s.address, http: http, https: https)
        try? fm.createDirectory(atPath: "/etc/pf.anchors", withIntermediateDirectories: true)
        fm.createFile(atPath: H.anchorFile, contents: Data(rules.utf8), attributes: [.posixPermissions: 0o644])
        let r = run("/sbin/pfctl", ["-a", H.anchor, "-f", H.anchorFile])
        if r.0 != 0 { errors.append("pfctl: \(r.1.trimmingCharacters(in: .whitespacesAndNewlines))") }
        if !run("/sbin/pfctl", ["-s", "info"]).1.contains("Status: Enabled") { run("/sbin/pfctl", ["-E"]) }
    } else {
        run("/sbin/pfctl", ["-a", H.anchor, "-F", "all"])
        try? fm.removeItem(atPath: H.anchorFile)
    }
    run("/usr/bin/dscacheutil", ["-flushcache"])
    run("/usr/bin/killall", ["-HUP", "mDNSResponder"])
    return (conflicts, errors.isEmpty ? nil : errors.joined(separator: "; "))
}

var current = loadState()
var lastConflicts: [String] = []
if let s = current { // after a restart: the alias and pf rules don't survive one
    let r = apply(s, previous: nil)
    lastConflicts = r.conflicts
    log("reapplied saved state: \(s.resolvers.count) names\(r.error.map { ", " + $0 } ?? "")")
}

func reply(ok: Bool, error: String? = nil) -> HelperReply {
    HelperReply(ok: ok, error: error, version: H.version, state: current, aliased: current.map { aliasOn($0.address) } ?? false,
                forwarding: forwardingOn(), conflicts: lastConflicts)
}

func handle(_ req: HelperRequest) -> HelperReply {
    switch req.op {
    case .status: return reply(ok: true)
    case .apply:
        guard let s = req.state else { return reply(ok: false, error: "missing state") }
        let p = H.problems(s)
        guard p.isEmpty else { return reply(ok: false, error: p.joined(separator: "; ")) }
        let r = apply(s, previous: current)
        current = s; lastConflicts = r.conflicts; saveState(s)
        log("applied: \(s.resolvers.count) names, forwarding \(s.httpTarget.map(String.init) ?? "off")\(r.error.map { ", " + $0 } ?? "")")
        return reply(ok: r.error == nil, error: r.error)
    case .clear:
        let r = apply(nil, previous: current)
        current = nil; lastConflicts = []; saveState(nil)
        log("cleared")
        return reply(ok: r.error == nil, error: r.error)
    }
}

// MARK: Socket

unlink(H.socket)
let server = socket(AF_UNIX, SOCK_STREAM, 0)
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(H.socket.utf8) + [0]) }
let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
guard server >= 0, bound == 0, listen(server, 8) == 0 else { log("could not listen on \(H.socket): \(String(cString: strerror(errno)))"); exit(1) }
chown(H.socket, config.uid, 0)
chmod(H.socket, 0o600)
signal(SIGPIPE, SIG_IGN)
log("listening for uid \(config.uid)")

while true { autoreleasepool {
    let c = accept(server, nil, nil)
    guard c >= 0 else { return }
    var cred = xucred(), len = socklen_t(MemoryLayout<xucred>.size)
    guard getsockopt(c, SOL_LOCAL, LOCAL_PEERCRED, &cred, &len) == 0, cred.cr_uid == 0 || cred.cr_uid == config.uid else {
        let d = (try? JSONEncoder().encode(HelperReply(ok: false, error: "not authorized", version: H.version, state: nil, aliased: false, forwarding: false, conflicts: []))) ?? Data()
        _ = d.withUnsafeBytes { write(c, $0.baseAddress, $0.count) }
        close(c); return
    }
    var tv = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var data = Data(), buf = [UInt8](repeating: 0, count: 16384)
    while data.count <= 256 * 1024 {
        let n = read(c, &buf, buf.count)
        if n <= 0 { break }
        data.append(buf, count: n)
    }
    let out: HelperReply
    if data.count > 256 * 1024 { out = reply(ok: false, error: "request too large") }
    else if let req = try? JSONDecoder().decode(HelperRequest.self, from: data) { out = handle(req) }
    else { out = reply(ok: false, error: "invalid request") }
    if let d = try? JSONEncoder().encode(out) { _ = d.withUnsafeBytes { write(c, $0.baseAddress, $0.count) } }
    close(c)
} }
