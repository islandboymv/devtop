import AppKit
import Engine
import SwiftUI

/// The servers in ~/.ssh/config, the ones used before, how each is doing, and the keys that open them.
@MainActor final class SSHStore: ObservableObject {
    static let shared = SSHStore()
    @Published private(set) var hosts: [SSHHost] = []
    @Published private(set) var known: [KnownServer] = []
    @Published private(set) var keys: [SSHKey] = []
    /// What each server's SSH port said. Absent = not asked yet, or behind another server.
    @Published private(set) var reach: [String: SSHConfig.Reach] = [:]
    /// Read by signing in, only when a server is opened or Check All is pressed.
    @Published private(set) var health: [String: ServerHealth] = [:]
    @Published private(set) var trouble: [String: SSHTrouble] = [:]
    @Published private(set) var asking: Set<String> = []
    @Published private(set) var checking = false
    /// What testing a key or looking for its passphrase said, by key.
    @Published private(set) var keyNotes: [String: (text: String, tone: Tone)] = [:]
    @Published private(set) var loaded = false
    static let hiddenKey = "sshHidden"

    func load() {
        if Demo.on { demo(); return }
        Task { await read(); await knock() }
    }
    private func read() async {
        let (h, k, all) = await Task.detached { () -> ([SSHHost], [KnownServer], [SSHKey]) in
            let h = SSHConfig.hosts(); return (h, SSHKnown.servers(saved: h), SSHKey.all())
        }.value
        hosts = h; known = k; keys = all; loaded = true
    }
    /// Whether each answers on its port. No login.
    func knock() async {
        guard !Demo.on else { return }
        await withTaskGroup(of: (String, SSHConfig.Reach?).self) { g in
            for h in hosts { g.addTask { (h.alias, await Task.detached { SSHConfig.reach(h) }.value) } }
            for await (alias, r) in g { reach[alias] = r }
        }
    }
    func checkAll() async {
        guard !checking else { return }
        checking = true; defer { checking = false }
        await knock()
        await withTaskGroup(of: Void.self) { g in for h in hosts { g.addTask { await self.look(h) } } }
    }
    /// Signs in and reads how it is doing. One that doesn't answer its port isn't signed in to.
    func look(_ h: SSHHost, again: Bool = true) async {
        guard !Demo.on, !asking.contains(h.alias), again || health[h.alias].map({ $0.at.timeIntervalSinceNow < -60 }) ?? true else { return }
        asking.insert(h.alias); defer { asking.remove(h.alias) }
        // One that has just answered isn't knocked on again: servers count visits that don't sign in.
        let before = reach[h.alias]?.time != nil ? reach[h.alias] : nil
        let r = await Task.detached { () -> (SSHConfig.Reach?, Result<ServerHealth, SSHTrouble>) in
            let reach = before ?? SSHConfig.reach(h)
            switch reach {
            case .silent: return (reach, .failure(.init(.silent, h)))
            case .refused: return (reach, .failure(.init(.refused, h)))
            case .noSuchName: return (reach, .failure(.init(.noSuchName, h)))
            case .noRoute: return (reach, .failure(.init(.noRoute, h)))
            case .answers, nil: return (reach, SSHServer.look(h))
            }
        }.value
        reach[h.alias] = r.0
        switch r.1 {
        case .success(let x): health[h.alias] = x; trouble[h.alias] = nil
        case .failure(let t):
            trouble[h.alias] = t; health[h.alias] = nil
            switch t.kind { case .silent: reach[h.alias] = .silent; case .refused: reach[h.alias] = .refused; case .noRoute: reach[h.alias] = .noRoute; case .noSuchName: reach[h.alias] = .noSuchName; default: break }
        }
    }
    /// A server in one word, from what is known so far.
    func word(_ h: SSHHost) -> (text: String, tone: Tone, help: String)? {
        if let t = trouble[h.alias] {
            let w = switch t.kind { case .silent: "No answer"; case .refused: "SSH is off"; case .noSuchName: "No such name"; case .noRoute: "Can't reach"; case .newServer: "Not confirmed"; case .changedKey: "Identity changed"; case .denied: "Key not accepted"; case .tooMany: "Too many keys"; case .other: "Can't sign in" }
            return (w, t.kind == .changedKey ? .critical : .warning, t.title)
        }
        if let x = health[h.alias] {
            let f = x.findings
            return f.isEmpty ? ("Healthy", .good, "Checked \(x.at.formatted(date: .omitted, time: .shortened))") : (f.count == 1 ? "1 to look at" : "\(f.count) to look at", f[0].serious ? .critical : .warning, f.map(\.text).joined(separator: "\n"))
        }
        switch reach[h.alias] {
        case .answers(let t): return ("Answers", .good, "Its SSH port answered in \(Int((t * 1000).rounded())) ms")
        case .silent: return ("No answer", .warning, "Nothing answered on port \(h.port ?? 22) within 3 seconds")
        case .refused: return ("SSH is off", .warning, "The machine is up, but nothing listens on port \(h.port ?? 22)")
        case .noSuchName: return ("No such name", .warning, "\(h.address) has no address in DNS")
        case .noRoute: return ("Can't reach", .warning, "This Mac has no way there now")
        case nil: return h.jump.map { ("Through \($0)", .neutral, "Behind another server: opening it checks it") }
        }
    }

    /// Saves a server under a name. Returns what went wrong.
    func save(_ h: SSHHost) async -> String? {
        guard !Demo.on else { return nil }
        do { try SSHConfig.add(h) } catch { return error.localizedDescription }
        await read(); Task { await look(h) }
        return nil
    }
    /// Removes what this Mac remembers of a server's old identity.
    func forget(_ h: SSHHost) async {
        guard !Demo.on else { return }
        let at = (h.port ?? 22) == 22 ? h.address : "[\(h.address)]:\(h.port!)"
        await Task.detached { SSHServer.forget(at) }.value
        await look(h)
    }
    func test(_ k: SSHKey, on h: SSHHost) async {
        guard !Demo.on else { return }
        keyNotes[k.name] = ("Trying it on \(h.alias)…", .neutral)
        let r = await Task.detached { SSHServer.accepts(h, key: k.privatePath) }.value
        switch r {
        case .success: keyNotes[k.name] = ("Opens \(h.alias)", .good)
        case .failure(let t): keyNotes[k.name] = (t.kind == .denied ? "\(h.alias) doesn't accept it, or it has a passphrase" : t.title, .warning)
        }
    }
    func passphrase(_ k: SSHKey) async {
        guard !Demo.on else { return }
        let has = await Task.detached { SSHKey.passphrase(k) }.value
        keyNotes[k.name] = switch has { case true?: ("Has a passphrase", .good); case false?: ("No passphrase: anyone with the file can use it", .warning); case nil: ("Its private half isn't on this Mac", .neutral) }
    }

    /// The server a name or address stands for, for a project's page.
    func host(_ alias: String) -> SSHHost? { hosts.first { $0.alias == alias } }

    private func demo() {
        guard !loaded else { return }
        loaded = true
        hosts = [SSHHost(alias: "web", hostName: "203.0.113.5", user: "deploy", identity: "~/.ssh/deploy", forwards: [SSHForward(local: 5433, remotePort: 5432)]),
                 SSHHost(alias: "staging", hostName: "staging.example.com", user: "forge"), SSHHost(alias: "db-main", hostName: "10.0.0.4", user: "admin", jump: "web")]
        known = [KnownServer(address: "203.0.113.77", port: 22, local: false), KnownServer(address: "old.example.com", port: 2222, local: false), KnownServer(address: "192.168.1.20", port: 22, local: true)]
        reach = ["web": .answers(0.038), "staging": .silent]
        let ssh = NSHomeDirectory() + "/.ssh/"
        keys = [SSHKey(name: "deploy", path: ssh + "deploy.pub", comment: "deploy key", type: "Ed25519", made: Date().addingTimeInterval(-9e6)),
                SSHKey(name: "id_ed25519", path: ssh + "id_ed25519.pub", comment: "robin@laptop", type: "Ed25519", made: Date().addingTimeInterval(-3e7), loaded: true), SSHKey(name: "old_server", path: ssh + "old_server.pub", comment: "robin", type: "RSA 1024", made: Date().addingTimeInterval(-2e8))]
        health["web"] = .sample
        trouble["staging"] = SSHTrouble(.silent, hosts[1])
    }
}

/// Which server each project is deployed to, chosen once.
@MainActor final class ServerLinks: ObservableObject {
    static let shared = ServerLinks()
    struct Link: Codable, Equatable { var server: String; var folder: String? }
    static let key = "projectServers"
    @Published private(set) var links: [String: Link]
    init() { links = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Link].self, from: $0) } ?? [:]; if Demo.on { links = [Demo.shop: Link(server: "web", folder: "/srv/shop")] } }
    func set(_ root: String, _ l: Link?) {
        links[root] = l
        guard !Demo.on else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(links), forKey: Self.key)
    }
    func projects(on alias: String) -> [String] { links.filter { $0.value.server == alias }.map(\.key).sorted() }
}

/// What opens in the terminal.
@MainActor enum SSHOpen {
    static func connect(_ h: SSHHost, folder: String? = nil) {
        let cmd = folder.map { "ssh -t -- \(Shell.quote(h.alias)) \(Shell.quote("cd \(Shell.quote($0)); exec \"$SHELL\" -l"))" } ?? "ssh -- \(Shell.quote(h.alias))"
        run(cmd, "ssh-\(h.alias)")
    }
    static func container(_ h: SSHHost, _ name: String) { run("ssh -t -- \(Shell.quote(h.alias)) \(Shell.quote("docker logs -f --tail 200 \(Shell.quote(name))"))", "logs-\(h.alias)") }
    static func service(_ h: SSHHost, _ name: String) { run("ssh -t -- \(Shell.quote(h.alias)) \(Shell.quote("journalctl -n 200 -f -u \(Shell.quote(name))"))", "logs-\(h.alias)") }
    static func systemLog(_ h: SSHHost) { run("ssh -t -- \(Shell.quote(h.alias)) 'journalctl -n 200 -f'", "logs-\(h.alias)") }
    static func run(_ c: String, _ name: String) { guard !Demo.on else { return }; Integrations.run(c, in: Integrations.terminal, name: name) }
    static func config(_ file: String = SSHConfig.path) {
        let file = file.isEmpty ? SSHConfig.path : file
        if !FileManager.default.fileExists(atPath: file) {
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            FileManager.default.createFile(atPath: file, contents: Data(), attributes: [.posixPermissions: 0o600])
        }
        if let e = Integrations.editor { Integrations.open(file, in: e) } else { NSWorkspace.shared.open(URL(fileURLWithPath: file)) }
    }
}
