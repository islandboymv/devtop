import Darwin
import Foundation

/// Database servers Devtop sets up itself, from Homebrew's builds: PostgreSQL, MySQL, MariaDB and Redis, any version
/// Homebrew has, several side by side. Each has its own port and its own data folder in Devtop's folder, and runs as a
/// LaunchAgent of this user, so it keeps running when Devtop quits and can start at login. Homebrew only supplies the
/// programs: its own data folders and `brew services` are left alone.
public struct OwnServer: Codable, Sendable, Identifiable, Hashable {
    public var id: String          // also the folder name: "postgresql-17-5433"
    public var engine: String      // postgresql, mysql, mariadb, redis
    public var formula: String     // postgresql@17
    public var version: String     // the version it was set up with
    public var name: String
    public var port: UInt16
    public var atLogin: Bool
    public var created: Date
    public var binaries: String?   // a folder with bin/ to use instead of Homebrew's (tests, or a version kept after an upgrade)
    public var dataFolder: String? // the data folder's name in the server's folder; nil is "data"
    public var previous: Previous? // the version it ran before an upgrade, kept until its data is deleted
    public var upgrading: Upgrading? // set while an upgrade runs, so one cut short (Devtop killed, the Mac restarted) can be put right
    /// What an upgrade replaced: enough to put the server back as it was, on the old data folder.
    public struct Previous: Codable, Sendable, Hashable {
        public var formula: String, version: String, name: String
        public var binaries: String?
        public var dataFolder: String
        public var upgraded: Date
        public init(formula: String, version: String, name: String, binaries: String?, dataFolder: String, upgraded: Date = Date()) {
            self.formula = formula; self.version = version; self.name = name; self.binaries = binaries; self.dataFolder = dataFolder; self.upgraded = upgraded
        }
    }
    /// The server as it was when an upgrade began: where to go back to if the upgrade never finished.
    public struct Upgrading: Codable, Sendable, Hashable {
        public var formula: String, version: String, name: String
        public var binaries: String?
        public var dataFolder: String?     // nil is "data"
        public var wasRunning: Bool
        public var newDataFolder: String?  // the folder the new version was being set up in
        public var started: Date
        public init(formula: String, version: String, name: String, binaries: String?, dataFolder: String?, wasRunning: Bool, newDataFolder: String? = nil, started: Date = Date()) {
            self.formula = formula; self.version = version; self.name = name; self.binaries = binaries; self.dataFolder = dataFolder
            self.wasRunning = wasRunning; self.newDataFolder = newDataFolder; self.started = started
        }
    }
    public init(engine: String, formula: String, version: String, name: String, port: UInt16, atLogin: Bool = false, created: Date = Date(), binaries: String? = nil) {
        self.id = "\(engine)-\(OwnServers.major(version, engine: engine))-\(port)"
        self.engine = engine; self.formula = formula; self.version = version; self.name = name; self.port = port
        self.atLogin = atLogin; self.created = created; self.binaries = binaries
    }
    public var type: String { OwnServers.engines.first { $0.id == engine }?.type ?? engine }
}

public enum OwnServers {
    public struct Engine: Sendable, Identifiable, Hashable {
        public let id: String, type: String, port: UInt16
        let formulas: String // a pattern for the formula names that are this engine
    }
    public static let engines: [Engine] = [
        Engine(id: "postgresql", type: "PostgreSQL", port: 5432, formulas: #"^postgresql@\d+$"#),
        Engine(id: "mysql", type: "MySQL", port: 3306, formulas: #"^mysql(@[\d.]+)?$"#),
        Engine(id: "mariadb", type: "MariaDB", port: 3306, formulas: #"^mariadb(@[\d.]+)?$"#),
        Engine(id: "redis", type: "Redis", port: 6379, formulas: #"^redis$"#),
    ]

    // MARK: Where things are

    public static var folder: String { Paths.support + "/Databases" }
    static var listFile: String { folder + "/servers.json" }
    public static func dir(_ s: OwnServer) -> String { folder + "/" + s.id }
    public static func data(_ s: OwnServer) -> String { dir(s) + "/" + (s.dataFolder ?? "data") }
    public static func log(_ s: OwnServer) -> String { dir(s) + "/server.log" }
    public static func label(_ s: OwnServer) -> String { "io.github.islandboymv.devtop.db." + s.id }
    /// Kept in the server's folder, or in ~/Library/LaunchAgents while it starts at login.
    public static func plistPath(_ s: OwnServer) -> String {
        s.atLogin ? NSHomeDirectory() + "/Library/LaunchAgents/\(label(s)).plist" : dir(s) + "/\(label(s)).plist"
    }
    public static func binaries(_ s: OwnServer) -> String { s.binaries ?? Brew.prefix + "/opt/" + s.formula }
    static var target: String { "gui/\(getuid())" }

    public static func load() -> [OwnServer] {
        guard let d = FileManager.default.contents(atPath: listFile) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([OwnServer].self, from: d)) ?? []
    }
    public static func save(_ list: [OwnServer]) {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        if let d = try? enc.encode(list) { try? d.write(to: URL(fileURLWithPath: listFile), options: .atomic) }
    }

    /// The version as people name it: PostgreSQL "17.12" → "17"; others "8.4.13.1" → "8.4".
    public static func major(_ version: String, engine: String) -> String {
        let f = version.split(separator: ".").map(String.init)
        return engine == "postgresql" ? (f.first ?? version) : f.prefix(2).joined(separator: ".")
    }

    // MARK: Versions Homebrew offers

    public struct Offer: Sendable, Hashable, Identifiable {
        public let formula: String, version: String
        public let installed: Bool, deprecated: Bool
        public var id: String { formula }
        public init(formula: String, version: String, installed: Bool, deprecated: Bool) {
            self.formula = formula; self.version = version; self.installed = installed; self.deprecated = deprecated
        }
    }
    /// Every version of each engine Homebrew can install, newest first; nil if brew couldn't be run.
    public static func offers() -> [String: [Offer]]? {
        guard let names = Brew.run(["formulae"], timeout: 30), names.status == 0 else { return nil }
        let wanted = names.output.split(separator: "\n").map(String.init).filter { n in engines.contains { n.range(of: $0.formulas, options: .regularExpression) != nil } }
        guard !wanted.isEmpty, let r = Brew.run(["info", "--json=v2", "--formula"] + wanted, timeout: 60), r.status == 0 else { return nil }
        return parseOffers(Data(r.output.utf8))
    }
    public static func parseOffers(_ data: Data) -> [String: [Offer]] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = o["formulae"] as? [[String: Any]] else { return [:] }
        var out: [String: [Offer]] = [:]
        for f in list {
            guard let name = f["name"] as? String, (f["disabled"] as? Bool) != true,
                  let e = engines.first(where: { name.range(of: $0.formulas, options: .regularExpression) != nil }),
                  let v = (f["versions"] as? [String: Any])?["stable"] as? String else { continue }
            let installed = !((f["installed"] as? [Any]) ?? []).isEmpty
            out[e.id, default: []].append(Offer(formula: name, version: v, installed: installed, deprecated: (f["deprecated"] as? Bool) == true))
        }
        for k in out.keys { out[k]!.sort { $0.version.compare($1.version, options: .numeric) == .orderedDescending } }
        return out
    }

    // MARK: Ports

    /// The engine's usual port if nothing has it, otherwise the next one up that nothing uses, no server here is set to,
    /// the port registry doesn't give to a project, and Devtop doesn't keep for itself.
    public static func suggestPort(_ engine: String, taken: Set<UInt16>, registry: PortRegistry? = nil, listening: (UInt16) -> Bool = ProjectService.listening) -> UInt16 {
        let start = engines.first { $0.id == engine }?.port ?? 5432
        var p = start
        while p < start + 200 {
            if !taken.contains(p), !DevtopPorts.own.contains(p), registry?.owner(p) == nil, !listening(p) { return p }
            p += 1
        }
        return start + 200
    }

    // MARK: Running it

    /// How the server runs in the foreground, as launchd starts it.
    public static func arguments(_ s: OwnServer) -> [String] {
        let bin = binaries(s) + "/bin/", d = dir(s)
        switch s.engine {
        case "postgresql":
            return [bin + "postgres", "-D", data(s), "-p", "\(s.port)", "-c", "listen_addresses=127.0.0.1", "-c", "unix_socket_directories=/tmp"]
        case "mysql", "mariadb":
            let exe = s.engine == "mariadb" && FileManager.default.isExecutableFile(atPath: bin + "mariadbd") ? "mariadbd" : "mysqld"
            var a = [bin + exe, "--no-defaults", "--basedir=\(binaries(s))", "--datadir=\(data(s))", "--port=\(s.port)", "--bind-address=127.0.0.1",
                     "--socket=/tmp/devtop-\(s.engine)-\(s.port).sock", // /tmp: a socket path must stay under 104 characters
                      "--pid-file=\(d)/mysqld.pid", "--log-error=\(log(s))", "--init-file=\(d)/init.sql"]
            if s.engine == "mysql" { a.append("--mysqlx=OFF") }
            return a
        case "redis":
            // Snapshots to disk on the usual schedule, from a file because older Redis takes one rule per save line.
            return [bin + "redis-server", d + "/redis.conf", "--port", "\(s.port)", "--bind", "127.0.0.1", "--dir", data(s), "--daemonize", "no"]
        default: return []
        }
    }

    /// Data folders in the server's folder other than the one it uses: "data", "data-17.6"…
    public static func otherDataFolders(_ s: OwnServer) -> [String] {
        let mine = s.dataFolder ?? "data"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir(s))) ?? []).filter { ($0 == "data" || $0.hasPrefix("data-")) && $0 != mine }.sorted()
    }

    /// Sets the server up for the first time: its data folder, with `postgres` or `root` and no password, as DBngin
    /// does. Returns nil when it worked, else what went wrong. A server whose data folder is missing while another
    /// data folder sits beside it (an upgrade cut short) isn't given an empty one: that would look like every database
    /// had gone. `fresh` is for the upgrade setting up the new version's folder.
    public static func initialize(_ s: OwnServer, fresh: Bool = false) -> String? {
        let fm = FileManager.default, bin = binaries(s) + "/bin/"
        do { try fm.createDirectory(atPath: dir(s), withIntermediateDirectories: true) } catch { return "Couldn't make \(dir(s))." }
        if s.engine == "redis" {
            try? "save 3600 1\nsave 300 100\nsave 60 10000\nappendonly no\n".write(toFile: dir(s) + "/redis.conf", atomically: true, encoding: .utf8)
        }
        if s.engine == "mysql" || s.engine == "mariadb" {
            // Lets root sign in over TCP from 127.0.0.1 too, which is how apps connect; read at every start.
            let sql = "CREATE USER IF NOT EXISTS 'root'@'127.0.0.1';\nGRANT ALL PRIVILEGES ON *.* TO 'root'@'127.0.0.1' WITH GRANT OPTION;\n"
            try? sql.write(toFile: dir(s) + "/init.sql", atomically: true, encoding: .utf8)
        }
        if fm.fileExists(atPath: data(s)) { return nil } // already set up
        if !fresh, let other = otherDataFolders(s).last {
            return "\(s.name)'s data folder (\(s.dataFolder ?? "data")) is missing, but \(other) is in its folder. Devtop won't make an empty one in its place: open Services to put the server back on its data, or move the folder back by hand (\(dir(s)))."
        }
        let r: (Int32, String)
        switch s.engine {
        case "postgresql":
            r = run(bin + "initdb", ["-D", data(s), "-U", "postgres", "--auth=trust", "-E", "UTF8", "--locale=en_US.UTF-8"], env: ["LC_ALL": "en_US.UTF-8", "LANG": "en_US.UTF-8"])
        case "mysql":
            r = run(bin + "mysqld", ["--no-defaults", "--initialize-insecure", "--basedir=\(binaries(s))", "--datadir=\(data(s))", "--log-error=\(log(s))"])
        case "mariadb":
            let tool = fm.isExecutableFile(atPath: bin + "mariadb-install-db") ? bin + "mariadb-install-db" : bin + "mysql_install_db"
            r = run(tool, ["--no-defaults", "--basedir=\(binaries(s))", "--datadir=\(data(s))", "--auth-root-authentication-method=normal", "--skip-test-db"])
        case "redis":
            do { try fm.createDirectory(atPath: data(s), withIntermediateDirectories: true); r = (0, "") } catch { r = (1, "Couldn't make the data folder.") }
        default: return "Devtop can't set up \(s.engine)."
        }
        guard r.0 == 0 else {
            try? fm.removeItem(atPath: data(s)) // half set up: try again from scratch next time
            let text = r.1.isEmpty ? (try? String(contentsOfFile: log(s), encoding: .utf8)) ?? "" : r.1 // MySQL writes to its log
            let said = text.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(3).joined(separator: "\n")
            return said.isEmpty ? "\(s.type) couldn't be set up." : said
        }
        return nil
    }

    /// The LaunchAgent: started on request (and at login when asked), never restarted on its own after a stop.
    public static func plist(_ s: OwnServer) -> [String: Any] {
        [
            "Label": label(s),
            "ProgramArguments": arguments(s),
            "RunAtLoad": s.atLogin,
            "KeepAlive": false,
            "WorkingDirectory": dir(s),
            "StandardOutPath": log(s),
            "StandardErrorPath": log(s),
            "EnvironmentVariables": ["LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"],
            "ProcessType": "Interactive",
            "ExitTimeOut": 60,
        ]
    }
    static func writePlist(_ s: OwnServer) -> String? {
        let fm = FileManager.default, path = plistPath(s)
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // Only one copy, so turning "start at login" off really stops it starting at login.
        for p in [dir(s) + "/\(label(s)).plist", NSHomeDirectory() + "/Library/LaunchAgents/\(label(s)).plist"] where p != path { try? fm.removeItem(atPath: p) }
        return (plist(s) as NSDictionary).write(toFile: path, atomically: true) ? nil : "Couldn't write \(path)."
    }

    /// The process ID of each of Devtop's servers that is running, by label, from one `launchctl list`.
    public static func running() -> [String: Int32] {
        let r = LocalDomainsInstaller.launchctl(["list"])
        var out: [String: Int32] = [:]
        for line in r.1.split(separator: "\n") {
            let f = line.split(separator: "\t")
            guard f.count == 3, f[2].hasPrefix("io.github.islandboymv.devtop.db."), let pid = Int32(f[0]) else { continue }
            out[String(f[2])] = pid
        }
        return out
    }

    /// The programs listening on a TCP port: process ID and name, from lsof (this user's processes).
    public static func listeners(_ port: UInt16) -> [(pid: Int32, name: String)] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof"); p.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fpc"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        var list: [(pid: Int32, name: String)] = []
        for l in String(decoding: d, as: UTF8.self).split(separator: "\n") {
            if l.hasPrefix("p"), let pid = Int32(l.dropFirst()) { list.append((pid, "")) }
            else if l.hasPrefix("c"), !list.isEmpty { list[list.count - 1].name = String(l.dropFirst()) }
        }
        return list
    }
    /// Whether the port is answered by something other than this server's own LaunchAgent: Homebrew's PostgreSQL,
    /// Postgres.app, DBngin… Says what, or nil when the port is free or this server has it.
    public static func otherOnPort(_ s: OwnServer) -> String? {
        guard ProjectService.listening(s.port) else { return nil }
        let mine = running()[label(s)]
        let who = listeners(s.port)
        if let mine, who.contains(where: { $0.pid == mine }) { return nil }
        if let o = who.first(where: { $0.pid != mine }) { return "\(o.name.isEmpty ? "another program" : o.name) (process \(o.pid))" }
        return mine == nil ? "another program" : nil // lsof can't see another user's process; ours running but not seen: assume ours
    }

    /// Servers being upgraded now (by ID): starting one from elsewhere is refused until the upgrade is done.
    nonisolated(unsafe) static var upgradingNow = Set<String>()
    static let upgradingLock = NSLock()
    public static func isUpgrading(_ id: String) -> Bool { upgradingLock.lock(); defer { upgradingLock.unlock() }; return upgradingNow.contains(id) }
    /// Marks it as being upgraded; false if it already is.
    static func beginUpgrade(_ id: String) -> Bool { upgradingLock.lock(); defer { upgradingLock.unlock() }; return upgradingNow.insert(id).inserted }
    static func endUpgrade(_ id: String) { upgradingLock.lock(); upgradingNow.remove(id); upgradingLock.unlock() }
    /// Whether any upgrade is running, so Devtop doesn't quit in the middle of one.
    public static var anyUpgrading: Bool { upgradingLock.lock(); defer { upgradingLock.unlock() }; return !upgradingNow.isEmpty }

    /// Starts it and waits until it takes connections, from its own process: a port another server already answers
    /// is reported, not taken for this one starting. Returns nil when it worked, else what went wrong.
    /// `upgrade` is for the upgrade's own steps; anything else waits until an upgrade of this server is done.
    public static func start(_ s: OwnServer, wait: Double = 40, upgrade: Bool = false) -> String? {
        if !upgrade, isUpgrading(s.id) { return "\(s.name) is being upgraded. It's started again when that's done." }
        guard FileManager.default.isExecutableFile(atPath: arguments(s).first ?? "") else {
            return "\(s.formula) isn't installed. Install it with “brew install \(s.formula)”."
        }
        if let who = otherOnPort(s) {
            return "Port \(s.port) is already answered by \(who), not by \(s.name). Stop that first."
        }
        if let e = initialize(s) { return e }
        if let e = writePlist(s) { return e }
        LocalDomainsInstaller.launchctl(["bootout", "\(target)/\(label(s))"])
        let r = LocalDomainsInstaller.launchctl(["bootstrap", target, plistPath(s)])
        if r.0 != 0, !r.1.contains("already") { return "launchctl couldn't start it: \(r.1)" }
        LocalDomainsInstaller.launchctl(["kickstart", "\(target)/\(label(s))"])
        let deadline = Date().addingTimeInterval(wait)
        var other: String?
        while Date() < deadline {
            if ProjectService.listening(s.port) {
                other = otherOnPort(s)
                if other == nil { return nil }
            }
            if running()[label(s)] == nil, Date() > deadline.addingTimeInterval(-wait + 3) { break } // it quit
            usleep(250_000)
        }
        if let other { return "Port \(s.port) is answered by \(other), not by \(s.name)." }
        let tail = (try? String(contentsOfFile: log(s), encoding: .utf8))?.split(separator: "\n").suffix(3).joined(separator: "\n") ?? ""
        return "\(s.type) didn't start on port \(s.port)." + (tail.isEmpty ? "" : "\n" + tail)
    }

    /// Stops it the way the engine likes (PostgreSQL: fast shutdown; the others: their normal one) and unloads it.
    public static func stop(_ s: OwnServer, wait: Double = 40) -> String? {
        let job = "\(target)/\(label(s))"
        if running()[label(s)] != nil {
            LocalDomainsInstaller.launchctl(["kill", s.engine == "postgresql" ? "SIGINT" : "SIGTERM", job])
            let deadline = Date().addingTimeInterval(wait)
            while Date() < deadline, running()[label(s)] != nil { usleep(250_000) }
        }
        LocalDomainsInstaller.launchctl(["bootout", job])
        return running()[label(s)] == nil ? nil : "\(s.type) on port \(s.port) didn't stop."
    }

    /// Starts at login or not; a running server keeps running.
    public static func setAtLogin(_ s: OwnServer, _ on: Bool) -> OwnServer {
        var t = s; t.atLogin = on
        _ = writePlist(t)
        return t
    }

    /// Stops it and moves its folder, data included, to the Trash.
    public static func remove(_ s: OwnServer) -> String? {
        if let e = stop(s) { return e }
        for p in [dir(s) + "/\(label(s)).plist", NSHomeDirectory() + "/Library/LaunchAgents/\(label(s)).plist"] { try? FileManager.default.removeItem(atPath: p) }
        if FileManager.default.fileExists(atPath: dir(s)) {
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: dir(s)), resultingItemURL: nil) } catch { return "Couldn't move \(dir(s)) to the Trash." }
        }
        save(load().filter { $0.id != s.id })
        return nil
    }

    /// As the Services screen lists database servers.
    public static func servers(running: [String: Int32]? = nil) -> [DBServer] {
        let up = running ?? Self.running()
        return load().map { s in
            var d = DBServer(id: "devtop:" + s.id, name: s.name, type: s.type, version: s.version, port: s.port,
                             running: up[label(s)] != nil, managed: true, binaries: binaries(s))
            d.source = .devtop; d.formula = s.formula
            return d
        }
    }
    public static func server(_ d: DBServer) -> OwnServer? {
        guard d.source == .devtop else { return nil }
        return load().first { "devtop:" + $0.id == d.id }
    }

    /// Settings a project's .env takes to use it.
    public static func env(_ s: OwnServer, database: String) -> String {
        switch s.engine {
        case "postgresql": return "DB_CONNECTION=pgsql\nDB_HOST=127.0.0.1\nDB_PORT=\(s.port)\nDB_DATABASE=\(database)\nDB_USERNAME=postgres\nDB_PASSWORD="
        case "redis": return "REDIS_HOST=127.0.0.1\nREDIS_PORT=\(s.port)\nREDIS_PASSWORD=null"
        default: return "DB_CONNECTION=\(s.engine)\nDB_HOST=127.0.0.1\nDB_PORT=\(s.port)\nDB_DATABASE=\(database)\nDB_USERNAME=root\nDB_PASSWORD="
        }
    }

    static func run(_ exe: String, _ args: [String], env: [String: String] = [:], timeout: Double = 180) -> (Int32, String) {
        guard FileManager.default.isExecutableFile(atPath: exe) else { return (127, "\((exe as NSString).lastPathComponent) wasn't found.") }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var e = ProcessInfo.processInfo.environment; e.merge(env) { $1 }; p.environment = e
        p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (126, "\(exe) couldn't be run.") }
        let kill = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); kill.cancel()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }
}

/// Starting and stopping a database server, however it was set up.
public enum DBControl {
    public static func start(_ s: DBServer) -> String? {
        switch s.source {
        case .homebrew: return s.formula.flatMap { Brew.perform(.start, $0) }
        case .devtop: return OwnServers.server(s).map { OwnServers.start($0) } ?? "Devtop no longer knows this server."
        case .dbngin: return DBngin.start(s.id)
        case .manual: return "It was started by hand, so it can't be started from here."
        }
    }
    public static func stop(_ s: DBServer) -> String? {
        switch s.source {
        case .homebrew: return s.formula.flatMap { Brew.perform(.stop, $0) }
        case .devtop: return OwnServers.server(s).map { OwnServers.stop($0) } ?? "Devtop no longer knows this server."
        case .dbngin: return DBngin.stop(s.id)
        case .manual: return "It was started by hand, so it can't be stopped from here."
        }
    }
    /// Every database server here: Devtop's own, DBngin's, Homebrew's and any started by hand.
    public static func all(procs: [Proc], brew: [BrewService]? = nil) -> (databases: [DBServer], other: [BrewService]) {
        let b = brew ?? (Brew.installed ? Brew.services() ?? [] : [])
        return ServiceCatalog.merge(dbngin: DBngin.servers() ?? [], brew: b, procs: procs, own: OwnServers.servers())
    }
}
