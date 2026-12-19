import Foundation

/// Where a database server comes from, and so how it is started and stopped.
public enum ServiceSource: String, Sendable, Hashable { case devtop = "Devtop", dbngin = "DBngin", homebrew = "Homebrew", manual = "Started by hand" }

public struct DBServer: Identifiable, Hashable, Sendable {
    public let id: String         // "devtop:<id>", DBngin id, "brew:<formula>", or "pid:<n>" for one started by hand
    public var source: ServiceSource = .dbngin
    public var formula: String?   // the Homebrew formula, for brew services
    public let name: String, type: String, version: String
    public let port: UInt16
    public var running: Bool
    public let managed: Bool      // can be started and stopped from Devtop
    public var binaries: String = ""  // folder whose bin/ has psql, mysql, redis-cli
    public var engine: String { type.lowercased() }
    public init(id: String, name: String, type: String, version: String, port: UInt16, running: Bool, managed: Bool, binaries: String = "") {
        self.id = id; self.name = name; self.type = type; self.version = version; self.port = port; self.running = running; self.managed = managed; self.binaries = binaries
    }
}

public struct DBInfo: Sendable, Equatable {
    public struct Database: Sendable, Equatable, Identifiable {
        public let name: String; public let bytes: UInt64?; public var id: String { name }
        public init(name: String, bytes: UInt64?) { self.name = name; self.bytes = bytes }
    }
    public init(databases: [Database] = [], connections: Int? = nil, memory: UInt64? = nil, problem: String? = nil) {
        self.databases = databases; self.connections = connections; self.memory = memory; self.problem = problem
    }
    public var databases: [Database] = []
    public var connections: Int?
    public var memory: UInt64?     // Redis only
    public var problem: String?
}

/// Talks to DBngin through the `dbngin-mcp` helper inside DBngin.app, which is how DBngin lets other tools control it.
public enum DBngin {
    public static let helper = "/Applications/DBngin.app/Contents/MacOS/dbngin-mcp"
    public static var installed: Bool { FileManager.default.isExecutableFile(atPath: helper) }

    public static func servers() -> [DBServer]? {
        guard let j = call("list_servers", ["include_homebrew": false]), let list = j["servers"] as? [[String: Any]] else { return nil }
        return list.compactMap { s in
            guard let id = s["id"] as? String, (s["group"] as? String) == "services" else { return nil }
            let type = s["type"] as? String ?? "", version = s["version"] as? String ?? ""
            let folder = type == "PostgreSQL" ? "postgresql" : type.lowercased()
            return DBServer(id: id, name: s["name"] as? String ?? type, type: type, version: version,
                            port: UInt16(s["port"] as? Int ?? 0), running: (s["status"] as? String) == "started", managed: true,
                            binaries: "/Users/Shared/DBngin/\(folder)/\(version)")
        }
    }
    /// Returns nil on success, or DBngin's own explanation.
    public static func start(_ id: String) -> String? { result(call("start_server", ["server": id, "wait_seconds": 40])) }
    public static func stop(_ id: String) -> String? { result(call("stop_server", ["server": id, "wait_seconds": 40])) }
    private static func result(_ j: [String: Any]?) -> String? {
        guard let j else { return "DBngin did not answer." }
        if let e = j["error"] as? String { return e }
        return nil
    }

    /// One MCP session over stdio: initialize, call one tool, read its answer.
    static func call(_ tool: String, _ args: [String: Any], timeout: Double = 60) -> [String: Any]? {
        guard installed else { return nil }
        let p = Process(); p.executableURL = URL(fileURLWithPath: helper)
        let input = Pipe(), output = Pipe(); p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        func send(_ o: [String: Any]) { if let d = try? JSONSerialization.data(withJSONObject: o) { input.fileHandleForWriting.write(d + Data("\n".utf8)) } }
        send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "Devtop", "version": "1"]]])
        send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        send(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": tool, "arguments": args]])
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var answer: [String: Any]? }
        let box = Box()
        DispatchQueue.global().async {
            var buffer = Data()
            while true {
                let d = output.fileHandleForReading.availableData
                if d.isEmpty { break }
                buffer.append(d)
                while let nl = buffer.firstIndex(of: 10) {
                    let line = buffer[..<nl]; buffer.removeSubrange(...nl)
                    if let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], (o["id"] as? Int) == 2 {
                        let r = o["result"] as? [String: Any]
                        let text = (r?["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
                        var j = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
                        if (r?["isError"] as? Bool) == true || o["error"] != nil { j["error"] = (j["error"] as? String) ?? (text.isEmpty ? "DBngin reported an error." : text) }
                        box.answer = j; done.signal(); return
                    }
                }
            }
            done.signal()
        }
        let ok = done.wait(timeout: .now() + timeout) == .success
        try? input.fileHandleForWriting.close()
        if p.isRunning { p.terminate() }
        return ok ? box.answer : nil
    }
}

public enum DBProbe {
    /// Sizes and connection counts, using the server's own command-line client with DBngin's default users and no password.
    public static func info(_ s: DBServer) -> DBInfo {
        var i = DBInfo()
        let bin = s.binaries + "/bin/"
        switch s.engine {
        case "postgresql":
            guard let out = run(bin + "psql", ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-d", "postgres", "-Atq", "-F", "\t", "-c",
                "SELECT datname, pg_database_size(datname), (SELECT count(*) FROM pg_stat_activity a WHERE a.datname = d.datname) FROM pg_database d WHERE NOT datistemplate ORDER BY 2 DESC"]) else {
                i.problem = "Couldn't connect as postgres without a password."; return i }
            var conns = 0
            for l in out.split(separator: "\n") {
                let c = l.split(separator: "\t", omittingEmptySubsequences: false)
                guard c.count == 3 else { continue }
                i.databases.append(.init(name: String(c[0]), bytes: UInt64(c[1]))); conns += Int(c[2]) ?? 0
            }
            i.connections = conns
        case "mysql", "mariadb":
            let base = ["-h", "127.0.0.1", "-P", "\(s.port)", "-u", "root", "-N", "-B", "-e"]
            guard let out = run(bin + "mysql", base + ["SELECT s.schema_name, COALESCE(SUM(t.data_length + t.index_length), 0) FROM information_schema.schemata s LEFT JOIN information_schema.tables t ON t.table_schema = s.schema_name WHERE s.schema_name NOT IN ('mysql','sys','performance_schema','information_schema') GROUP BY s.schema_name ORDER BY 2 DESC"]) else {
                i.problem = "Couldn't connect as root without a password."; return i }
            for l in out.split(separator: "\n") { let c = l.split(separator: "\t"); if c.count == 2 { i.databases.append(.init(name: String(c[0]), bytes: UInt64(c[1]))) } }
            if let t = run(bin + "mysql", base + ["SHOW STATUS LIKE 'Threads_connected'"]) { i.connections = Int(t.split(separator: "\t").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") }
        case "redis":
            guard let out = run(bin + "redis-cli", ["-h", "127.0.0.1", "-p", "\(s.port)", "INFO"]) else { i.problem = "Couldn't connect to Redis."; return i }
            for l in out.split(whereSeparator: \.isNewline) {
                if l.hasPrefix("connected_clients:") { i.connections = Int(l.dropFirst(18)) }
                if l.hasPrefix("used_memory:") { i.memory = UInt64(l.dropFirst(12)) }
                if l.hasPrefix("db"), let c = l.firstIndex(of: ":") { // db0:keys=12,expires=0
                    let keys = l[l.index(after: c)...].split(separator: ",").first?.split(separator: "=").last ?? ""
                    i.databases.append(.init(name: "\(l[..<c]) · \(keys) keys", bytes: nil))
                }
            }
        default: i.problem = "Sizes aren't available for \(s.type)."
        }
        return i
    }

    static func run(_ exe: String, _ args: [String], timeout: Double = 6) -> String? {
        guard FileManager.default.isExecutableFile(atPath: exe) else { return nil }
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var env = ProcessInfo.processInfo.environment; env["PGCONNECT_TIMEOUT"] = "3"; env["MYSQL_PWD"] = nil; p.environment = env
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: t)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); t.cancel()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}

/// Which database a project's .env points at. Only connection keys are read; passwords and other values are skipped.
public struct ProjectDB: Sendable, Hashable {
    public let project: String, engine: String, port: UInt16?, database: String?
    /// The host the .env names (DB_HOST, the URL's host); nil when it names none, which means this Mac.
    public var host: String? = nil
    public init(project: String, engine: String, port: UInt16?, database: String?, host: String? = nil) {
        self.project = project; self.engine = engine; self.port = port; self.database = database; self.host = host
    }
    /// Two uses of the same database are the same whatever host they name it by.
    public static func == (a: ProjectDB, b: ProjectDB) -> Bool { (a.project, a.engine, a.port, a.database) == (b.project, b.engine, b.port, b.database) }
    public func hash(into h: inout Hasher) { h.combine(project); h.combine(engine); h.combine(port); h.combine(database) }
    /// On this Mac: no host, localhost or a loopback address.
    public var isLocal: Bool { host.map { ["", "localhost", "127.0.0.1", "::1", "[::1]", "0.0.0.0"].contains($0.lowercased()) } ?? true }
    static let keys: Set<String> = ["DB_CONNECTION", "DB_HOST", "DB_PORT", "DB_DATABASE", "DATABASE_URL", "REDIS_HOST", "REDIS_PORT", "POSTGRES_HOST", "POSTGRES_PORT", "POSTGRES_DB", "MYSQL_HOST", "MYSQL_PORT", "MYSQL_DATABASE", "PGHOST", "PGPORT", "PGDATABASE"]
    static let urlSchemes = ["postgres://", "postgresql://", "mysql://", "mariadb://"]
    /// A key that holds a connection URL: DATABASE_URL, DB_URL, PRIMARY_DATABASE_URL, POSTGRES_URL, MYSQL_URL…
    static func isURLKey(_ k: String) -> Bool { k.hasSuffix("DATABASE_URL") || k.hasSuffix("DB_URL") || ["POSTGRES_URL", "MYSQL_URL", "PG_URL"].contains(k) }

    /// Every database the project's .env files name: the root's, and in a monorepo its parts' (portal-backend/, apps/api/…).
    public static func read(_ root: String) -> [ProjectDB] {
        let name = (root as NSString).lastPathComponent
        var seen = Set<String>()
        return EnvFolders.envFiles(root).flatMap { f in (try? String(contentsOfFile: f, encoding: .utf8)).map { parse($0, project: name, redisInCode: RedisInCode.found((f as NSString).deletingLastPathComponent)) } ?? [] }
            .filter { seen.insert("\($0.engine)|\($0.port.map(String.init) ?? "")|\($0.database ?? "")").inserted }
    }

    /// `redisInCode`: the app's own code talks to Redis, whatever its drivers say.
    public static func parse(_ text: String, project: String, redisInCode: @autoclosure () -> Bool = false) -> [ProjectDB] {
        var v: [String: String] = [:], all: [String: String] = [:]
        var urls: [String] = [] // DATABASE_URL first, then other URL keys and any postgres:// or mysql:// value, in file order
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let k = l[..<eq].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "export ", with: "")
            let value = l[l.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            all[k] = value
            if k == "DATABASE_URL" { urls.insert(value, at: 0); continue }
            if isURLKey(k) || urlSchemes.contains(where: { value.lowercased().hasPrefix($0) }) {
                if urlSchemes.contains(where: { value.lowercased().hasPrefix($0) }) { urls.append(value) }
                continue
            }
            guard keys.contains(k) else { continue }
            v[k] = value
        }
        var out: [ProjectDB] = []
        if let u = urls.first(where: { u in urlSchemes.contains { u.lowercased().hasPrefix($0) } }) ?? urls.first,
           let c = URLComponents(string: u), let scheme = c.scheme {
            let e = scheme.hasPrefix("postgres") ? "postgresql" : scheme.hasPrefix("mysql") ? "mysql" : scheme
            out.append(.init(project: project, engine: e, port: c.port.map { UInt16($0) } ?? (e == "postgresql" ? 5432 : e == "mysql" ? 3306 : nil),
                             database: c.path.split(separator: "/").first.map(String.init), host: c.host))
        } else if let c = v["DB_CONNECTION"], c != "sqlite" {
            let e = c.hasPrefix("pg") || c.hasPrefix("postgres") ? "postgresql" : c == "mariadb" ? "mysql" : c
            out.append(.init(project: project, engine: e, port: v["DB_PORT"].flatMap { UInt16($0) } ?? (e == "postgresql" ? 5432 : 3306), database: v["DB_DATABASE"], host: v["DB_HOST"]))
        } else if v["POSTGRES_DB"] != nil || v["POSTGRES_PORT"] != nil {
            out.append(.init(project: project, engine: "postgresql", port: v["POSTGRES_PORT"].flatMap { UInt16($0) } ?? 5432, database: v["POSTGRES_DB"], host: v["POSTGRES_HOST"]))
        } else if v["PGDATABASE"] != nil || v["PGPORT"] != nil {
            out.append(.init(project: project, engine: "postgresql", port: v["PGPORT"].flatMap { UInt16($0) } ?? 5432, database: v["PGDATABASE"], host: v["PGHOST"]))
        } else if v["MYSQL_DATABASE"] != nil || v["MYSQL_PORT"] != nil {
            out.append(.init(project: project, engine: "mysql", port: v["MYSQL_PORT"].flatMap { UInt16($0) } ?? 3306, database: v["MYSQL_DATABASE"], host: v["MYSQL_HOST"]))
        }
        if let r = v["REDIS_PORT"].flatMap({ UInt16($0) }), !redisIdle(all) || redisInCode() { out.append(.init(project: project, engine: "redis", port: r, database: nil, host: v["REDIS_HOST"])) }
        return out
    }

    /// Laravel's .env names a Redis server whether or not the app uses one. It does when one of its drivers is Redis.
    static func redisIdle(_ v: [String: String]) -> Bool {
        let drivers = ["CACHE_STORE", "CACHE_DRIVER", "QUEUE_CONNECTION", "SESSION_DRIVER"].compactMap { v[$0] }
        guard !drivers.isEmpty else { return false }
        if v["REVERB_SCALING_ENABLED"]?.lowercased() == "true" { return false }
        return !v.contains { k, x in
            k != "REDIS_CLIENT" && (x.lowercased() == "redis" || x.lowercased().hasPrefix("redis://"))
                && (k.hasSuffix("_STORE") || k.hasSuffix("_DRIVER") || k.hasSuffix("_CONNECTION") || k.hasSuffix("_URL"))
        }
    }

    /// Projects in a folder (one level down) and the databases their .env files use. Apps often keep theirs in a
    /// subfolder (backend/, api/, apps/web/), so .env and .env.local are read up to three folders into each project,
    /// skipping dependencies and hidden folders. Each counts for the top-level project.
    public static func scan(_ dir: String) -> [ProjectDB] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return names.filter { !$0.hasPrefix(".") }.flatMap { read(dir + "/" + $0) }
    }
}

/// Whether a Laravel app's own code uses Redis directly (the Redis facade, or the redis store or connection by name).
/// Remembered for ten minutes: databases are read often, code changes rarely.
enum RedisInCode {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: (at: Date, yes: Bool)] = [:]
    static func found(_ dir: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let k = known[dir], -k.at.timeIntervalSinceNow < 600 { return k.yes }
        let yes = ["app", "routes"].contains { search(dir + "/" + $0) }
        known[dir] = (Date(), yes)
        return yes
    }
    private static func search(_ folder: String) -> Bool {
        guard let e = FileManager.default.enumerator(atPath: folder) else { return false }
        var seen = 0
        while let f = e.nextObject() as? String, seen < 3000 {
            guard f.hasSuffix(".php") else { continue }
            seen += 1
            guard let d = FileManager.default.contents(atPath: folder + "/" + f) else { continue }
            if ["Redis::", "store('redis')", "connection('redis')", "onConnection('redis')"].contains(where: { d.range(of: Data($0.utf8)) != nil }) { return true }
        }
        return false
    }
}

/// Where a project keeps its settings. A monorepo keeps them in its parts (portal-backend/.env, apps/web/.env.local),
/// so folders are searched up to three levels into the project, skipping dependencies, build output and hidden folders.
public enum EnvFolders {
    static let skip: Set<String> = ["node_modules", "vendor", "Pods", "build", "dist", "target", "storage", "public", "tmp", "resources", "src", "app", "tests", "e2e"]

    /// The project folder and its subfolders that hold a .env or .env.local, root first.
    public static func folders(_ root: String) -> [String] {
        let fm = FileManager.default
        var out: [String] = [], level = [root], scanned = 0
        for _ in 0...3 {
            var next: [String] = []
            for f in level {
                if fm.fileExists(atPath: f + "/.env") || fm.fileExists(atPath: f + "/.env.local") { out.append(f) }
                for sub in ((try? fm.contentsOfDirectory(atPath: f)) ?? []).sorted() where !sub.hasPrefix(".") && !skip.contains(sub) {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: f + "/" + sub, isDirectory: &isDir), isDir.boolValue { next.append(f + "/" + sub) }
                }
            }
            scanned += next.count
            level = next
            if scanned > 400 { break } // a huge tree: what was read is enough
        }
        return out
    }
    public static func envFiles(_ root: String) -> [String] {
        folders(root).flatMap { f in [".env", ".env.local"].map { f + "/" + $0 } }.filter { FileManager.default.fileExists(atPath: $0) }
    }
    /// The folder whose .env should get these settings: a Laravel app's (it has artisan), else one whose .env already
    /// sets one of the keys, else the root when it has a .env, else the only part with one, else the root.
    public static func target(_ root: String, keys: [String] = []) -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: root + "/artisan") || fm.fileExists(atPath: root + "/.env") && keys.isEmpty { return root }
        let found = folders(root)
        let laravel = ([root] + found + subfolders(root)).first { fm.fileExists(atPath: $0 + "/artisan") }
        let names = Set(keys.compactMap { $0.split(separator: "=").first.map(String.init) })
        let setting = found.first { f in
            let text = (try? String(contentsOfFile: f + "/.env", encoding: .utf8)) ?? ""
            return text.split(whereSeparator: \.isNewline).contains { l in l.split(separator: "=").first.map { names.contains($0.trimmingCharacters(in: .whitespaces)) } ?? false }
        }
        let laravelKeys = names.contains { $0.hasPrefix("DB_") || $0.hasPrefix("MAIL_") || $0.hasPrefix("REDIS_") || $0 == "APP_URL" }
        if laravelKeys, let laravel { return laravel }
        if let setting { return setting }
        if fm.fileExists(atPath: root + "/.env") { return root }
        if found.count == 1 { return found[0] }
        return laravel ?? root
    }
    /// Folders one and two levels down, for finding a Laravel part that has no .env yet.
    static func subfolders(_ root: String) -> [String] {
        let fm = FileManager.default
        func dirs(_ f: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: f)) ?? []).sorted().filter { !$0.hasPrefix(".") && !skip.contains($0) }.map { f + "/" + $0 }
                .filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0, isDirectory: &d) && d.boolValue }
        }
        let one = dirs(root)
        return one + one.flatMap(dirs)
    }
}

/// Every database server, however it was set up: Devtop's own, DBngin's, Homebrew's (from `brew services`) and any started by
/// hand, each once. Homebrew services that aren't databases (nginx, dnsmasq, php…) are returned apart.
public enum ServiceCatalog {
    /// Formulas that are database servers: the type and the port it listens on by default.
    static let databaseFormulas: [(prefix: String, type: String, port: UInt16)] = [
        ("postgresql", "PostgreSQL", 5432), ("postgis", "PostgreSQL", 5432), ("mysql", "MySQL", 3306), ("percona-server", "MySQL", 3306),
        ("mariadb", "MariaDB", 3306), ("redis", "Redis", 6379), ("valkey", "Redis", 6379), ("mongodb-community", "MongoDB", 27017),
    ]
    static let processNames = ["postgres": "PostgreSQL", "mysqld": "MySQL", "mariadbd": "MariaDB", "redis-server": "Redis", "valkey-server": "Redis", "mongod": "MongoDB"]

    public static func merge(dbngin: [DBServer], brew: [BrewService], procs: [Proc], brewPrefix: String = Brew.prefix, own: [DBServer] = []) -> (databases: [DBServer], other: [BrewService]) {
        var list = own + dbngin
        var other: [BrewService] = []
        var claimed = Set<Int32>() // processes already credited to a server
        for b in brew {
            guard let f = databaseFormulas.first(where: { b.name == $0.prefix || b.name.hasPrefix($0.prefix + "@") }) else { other.append(b); continue }
            let proc = b.pid.flatMap { pid in procs.first { $0.pid == pid } }
            if let proc { claimed.insert(proc.pid) }
            let version = b.name.contains("@") ? String(b.name.split(separator: "@").last ?? "") : ""
            var s = DBServer(id: "brew:" + b.name, name: b.name, type: f.type, version: version, port: proc?.listeners.map(\.port).min() ?? f.port,
                             running: b.running, managed: !b.asRoot, binaries: brewPrefix + "/opt/" + b.name)
            s.source = .homebrew; s.formula = b.name
            list.append(s)
        }
        // Running database processes: credited to the DBngin server on their port when DBngin's binaries run them,
        // otherwise listed as started by hand.
        for p in procs where processNames[p.name] != nil && !p.listeners.isEmpty && !claimed.contains(p.pid) {
            let port = p.listeners.map(\.port).min()!
            if list.contains(where: { $0.port == port && $0.running && $0.source != .dbngin }) { continue }
            if let i = list.firstIndex(where: { $0.port == port && $0.source == .dbngin }), p.path.contains("DBngin") || p.path.contains("com.tinyapp") {
                list[i].running = true; continue
            }
            let bin = ((p.path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            var s = DBServer(id: "pid:\(p.pid)", name: processNames[p.name]!, type: processNames[p.name]!, version: "", port: port, running: true, managed: false, binaries: bin)
            s.source = .manual
            list.append(s)
        }
        return (list.sorted { ($0.running ? 0 : 1, $0.port, $0.source.rawValue) < ($1.running ? 0 : 1, $1.port, $1.source.rawValue) }, other)
    }
}

/// What a project needs running before it starts: the database servers its .env files name that are set up on this
/// Mac (by Devtop, DBngin or Homebrew) but stopped. A server that is already answering, or that nothing here can start, is left out.
public enum StartNeeds {
    public static func servers(_ dbs: [ProjectDB], _ servers: [DBServer], listening: (UInt16) -> Bool) -> [DBServer] {
        var out: [DBServer] = []
        for u in dbs {
            guard let port = u.port, !listening(port) else { continue }
            let engine = u.engine
            guard let s = servers.first(where: { s in !s.running && s.port == port && (s.engine == engine || (engine == "mysql" && s.engine == "mariadb"))
                                                    && (s.source == .devtop || s.source == .dbngin || (s.source == .homebrew && s.formula != nil)) }),
                  !out.contains(s) else { continue }
            out.append(s)
        }
        return out
    }
}

/// Databases kept in a file (SQLite), which ProjectDB, being about servers, leaves out: Laravel's DB_CONNECTION=sqlite,
/// a Prisma or Drizzle sqlite datasource, a DATABASE_URL of file:… .
public struct DatabaseFile: Sendable, Hashable {
    public let folder: String, path: String, exists: Bool, bytes: Int64
    /// The file, as the project names it (database/database.sqlite).
    public var name: String { folder.isEmpty ? path : folder + "/" + path }

    public static func find(_ root: String) -> [DatabaseFile] {
        let fm = FileManager.default
        var out: [DatabaseFile] = []
        for f in [""] + StackSuggest.subfolders(root) {
            let dir = f.isEmpty ? root : root + "/" + f
            guard let rel = file(dir) else { continue }
            let full = rel.hasPrefix("/") ? rel : dir + "/" + rel
            let size = (try? fm.attributesOfItem(atPath: full)[.size] as? Int64) ?? 0
            let shown = rel.hasPrefix(dir + "/") ? String(rel.dropFirst(dir.count + 1)) : rel
            out.append(.init(folder: f, path: shown, exists: fm.fileExists(atPath: full), bytes: size ?? 0))
        }
        return out
    }
    /// The SQLite file one app uses, relative to it (or absolute), or nil.
    static func file(_ dir: String) -> String? {
        let text = [".env", ".env.local"].compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.joined(separator: "\n")
        var v: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            v[String(l[..<eq]).trimmingCharacters(in: .whitespaces)] = l[l.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        }
        if v["DB_CONNECTION"] == "sqlite" {
            let d = v["DB_DATABASE"] ?? ""
            return d.isEmpty || d == "laravel" ? "database/database.sqlite" : d
        }
        if let u = v["DATABASE_URL"], u.hasPrefix("file:") {
            let p = String(u.dropFirst(5)).replacingOccurrences(of: "//", with: "")
            // Prisma resolves file: against the schema's folder.
            return p.hasPrefix("/") ? p : (FileManager.default.fileExists(atPath: dir + "/prisma/schema.prisma") ? "prisma/" + p.replacingOccurrences(of: "./", with: "") : p.replacingOccurrences(of: "./", with: ""))
        }
        return nil
    }
}

extension ProjectDB {
    /// When no .env names a database: the engine the project's example settings or schema expect, in words
    /// ("PostgreSQL, from .env.example"), so the card can say what to set up.
    public static func expected(_ root: String) -> String? {
        for f in [""] + StackSuggest.subfolders(root) {
            let dir = f.isEmpty ? root : root + "/" + f
            for ex in EnvCheck.examples where FileManager.default.fileExists(atPath: dir + "/" + ex) {
                guard let t = try? String(contentsOfFile: dir + "/" + ex, encoding: .utf8) else { continue }
                if let d = parse(t, project: "").first(where: { $0.engine != "redis" }) { return name(d.engine) + ", from " + (f.isEmpty ? ex : f + "/" + ex) }
                if t.contains("DB_CONNECTION=sqlite") { return "SQLite, from " + (f.isEmpty ? ex : f + "/" + ex) }
            }
            if let s = try? String(contentsOfFile: dir + "/prisma/schema.prisma", encoding: .utf8),
               let r = s.range(of: #"provider\s*=\s*"(postgresql|mysql|sqlite|sqlserver|mongodb|cockroachdb)""#, options: .regularExpression) {
                let e = String(s[r]).components(separatedBy: "\"")[1]
                return name(e) + ", from " + (f.isEmpty ? "" : f + "/") + "prisma/schema.prisma"
            }
        }
        return nil
    }
    /// The code talks to a database at all: an ORM or driver among its packages, or a framework that always has one.
    public static func used(_ root: String) -> Bool {
        let fm = FileManager.default
        let js = ["prisma", "@prisma/client", "drizzle-orm", "mongoose", "mongodb", "pg", "postgres", "mysql2", "mysql", "typeorm", "sequelize", "knex", "better-sqlite3", "@libsql/client", "kysely", "@supabase/supabase-js", "payload"]
        let py = ["sqlalchemy", "django", "psycopg", "pymysql", "asyncpg", "peewee", "tortoise-orm", "sqlmodel", "pymongo", "motor"]
        for f in [""] + StackSuggest.subfolders(root) {
            let dir = f.isEmpty ? root : root + "/" + f
            if fm.fileExists(atPath: dir + "/artisan") || fm.fileExists(atPath: dir + "/manage.py") || fm.fileExists(atPath: dir + "/bin/rails") { return true }
            if fm.fileExists(atPath: dir + "/prisma/schema.prisma") { return true }
            if let d = fm.contents(atPath: dir + "/package.json"), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                let deps = Set(((j["dependencies"] as? [String: Any]) ?? [:]).keys).union(((j["devDependencies"] as? [String: Any]) ?? [:]).keys)
                if js.contains(where: deps.contains) { return true }
            }
            let pyDeps = PythonJobs.dependencies(dir)
            if py.contains(where: pyDeps.contains) { return true }
            if let g = try? String(contentsOfFile: dir + "/go.mod", encoding: .utf8), ["gorm.io", "jackc/pgx", "lib/pq", "go-sql-driver", "mongo-driver", "sqlx"].contains(where: g.contains) { return true }
        }
        return false
    }
    static func name(_ engine: String) -> String {
        ["postgresql": "PostgreSQL", "mysql": "MySQL", "sqlite": "SQLite", "sqlserver": "SQL Server", "mongodb": "MongoDB", "cockroachdb": "CockroachDB", "redis": "Redis"][engine] ?? engine
    }
}
