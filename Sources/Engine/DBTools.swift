import Foundation

/// Everyday database chores for a project, using the server's own command-line tools and the default local users
/// (postgres, root) with no password, as DBngin and Homebrew set them up.
public enum DBTools {
    // MARK: Names

    /// Letters, digits and underscores, starting with a letter: safe for every engine without quoting surprises.
    public static func validName(_ n: String) -> Bool {
        guard let f = n.first, f.isLetter, n.count <= 63 else { return false }
        return n.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }
    /// "shop-api" → "shop_api"
    public static func suggestedName(project: String) -> String {
        var s = String(project.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        while s.contains("__") { s = s.replacingOccurrences(of: "__", with: "_") }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if s.first?.isLetter != true { s = "db_" + s }
        return String(s.prefix(63))
    }

    // MARK: Create

    /// Creates an empty database. Returns nil when done, else what went wrong in the server's words.
    public static func create(_ s: DBServer, _ name: String) -> String? {
        guard validName(name) else { return "Use letters, digits and underscores, starting with a letter." }
        let r: (ok: Bool, err: String)
        switch s.engine {
        case "postgresql": r = exec(s.binaries + "/bin/psql", pg(s, "postgres") + ["-c", "CREATE DATABASE \"\(name)\""])
        case "mysql", "mariadb": r = exec(s.binaries + "/bin/mysql", my(s) + ["-e", "CREATE DATABASE `\(name)` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"])
        default: return "Databases can't be created on \(s.type)."
        }
        return r.ok ? nil : r.err
    }

    /// A new database with everything in `from`, for a branch preview. Nil when done.
    public static func copy(_ s: DBServer, from: String, to: String) -> String? {
        if let e = create(s, to) { return e }
        let q = Shell.quote, b = s.binaries + "/bin/"
        let cmd: String
        switch s.engine {
        case "postgresql":
            let c = "-h 127.0.0.1 -p \(s.port) -U postgres -w"
            cmd = "\(q(b + "pg_dump")) \(c) -Fc \(q(from)) | \(q(b + "pg_restore")) \(c) --no-owner -d \(q(to))"
        case "mysql", "mariadb":
            let dump = FileManager.default.isExecutableFile(atPath: b + "mysqldump") ? "mysqldump" : "mariadb-dump"
            let c = "-h 127.0.0.1 -P \(s.port) -u root"
            cmd = "set -o pipefail; \(q(b + dump)) \(c) --single-transaction --routines --triggers \(q(from)) | \(q(b + "mysql")) \(c) \(q(to))"
        default: return "Databases can't be copied on \(s.type)."
        }
        let r = exec("/bin/zsh", ["-c", cmd], timeout: 1800)
        return r.ok ? nil : r.err
    }
    /// Deletes a database a branch preview had of its own. Nil when done.
    public static func drop(_ s: DBServer, _ name: String) -> String? {
        guard validName(name) else { return "Not a database name Devtop made." }
        let r: (ok: Bool, err: String)
        switch s.engine {
        case "postgresql": r = exec(s.binaries + "/bin/psql", pg(s, "postgres") + ["-c", "DROP DATABASE IF EXISTS \"\(name)\" WITH (FORCE)"])
        case "mysql", "mariadb": r = exec(s.binaries + "/bin/mysql", my(s) + ["-e", "DROP DATABASE IF EXISTS `\(name)`"])
        default: return "Databases can't be deleted on \(s.type)."
        }
        return r.ok ? nil : r.err
    }
    /// Points a project's .env at another database of the same server: DB_DATABASE, or the path in DATABASE_URL.
    public static func renameInEnv(root: String, from: String, to: String) throws {
        let path = EnvFolders.target(root, keys: ["DB_DATABASE", "DATABASE_URL"]) + "/.env"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: "\n").map { l -> String in
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("DB_DATABASE="), t.dropFirst(12).trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) == from { return "DB_DATABASE=\(to)" }
            if t.hasPrefix("DATABASE_URL=") {
                return l.replacingOccurrences(of: "/\(from)(?=[?\"' ]|$)", with: "/\(to)", options: .regularExpression)
            }
            return l
        }
        try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    // MARK: .env

    public enum EnvStyle: Sendable { case laravel, url }
    /// Laravel and Symfony-style projects use DB_* keys; most others (Prisma, Django, Rails, Node) a DATABASE_URL.
    public static func style(root: String) -> EnvStyle {
        FileManager.default.fileExists(atPath: EnvFolders.target(root, keys: ["DB_DATABASE"]) + "/artisan") ? .laravel : .url
    }
    public static func envLines(_ s: DBServer, database: String, style: EnvStyle) -> [String] {
        let pgsql = s.engine == "postgresql", user = pgsql ? "postgres" : "root"
        switch style {
        case .laravel:
            return ["DB_CONNECTION=\(pgsql ? "pgsql" : s.engine == "mariadb" ? "mariadb" : "mysql")", "DB_HOST=127.0.0.1", "DB_PORT=\(s.port)",
                    "DB_DATABASE=\(database)", "DB_USERNAME=\(user)", "DB_PASSWORD="]
        case .url:
            return ["DATABASE_URL=\(pgsql ? "postgresql" : "mysql")://\(user)@127.0.0.1:\(s.port)/\(database)"]
        }
    }
    /// Sets these keys in the project's .env: an existing line is replaced where it is, a new one is added at the end.
    /// Every other line, comment and blank is kept as it was. A copy of the old file is kept in Devtop's own folder
    /// (`EnvSecrets.backupFolder`), never in the project. An .env that exists but can't be read, or isn't UTF-8, is
    /// left alone with an error; so is one linked outside the project (see `EnvSecrets.writeLines`).
    /// In a monorepo the settings go to the part that uses them (see `EnvFolders.target`).
    /// `folder` writes to that folder's .env whatever it holds (for keys read from that folder's own example); it
    /// must be inside `root`, the project, wherever links take it, or nothing is written.
    public static func applyEnv(root: String, lines: [String], folder: String? = nil) throws {
        let dir = folder ?? EnvFolders.target(root, keys: lines)
        // Always .env here (not .env.local), as before.
        try EnvSecrets.writeLines(dir, lines, root: root, file: ".env")
    }
    public static func merge(_ text: String, _ lines: [String]) -> String {
        var rows = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if rows.last == "" { rows.removeLast() }
        func key(_ l: String) -> String? {
            let t = l.trimmingCharacters(in: .whitespaces)
            guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { return nil }
            return t[..<eq].replacingOccurrences(of: "export ", with: "").trimmingCharacters(in: .whitespaces)
        }
        var added: [String] = []
        for l in lines {
            guard let k = key(l) else { continue }
            if let i = rows.firstIndex(where: { key($0) == k }) { rows[i] = l } else { added.append(l) }
        }
        if !added.isEmpty, let last = rows.last, !last.isEmpty { rows.append("") }
        return (rows + added).joined(separator: "\n") + "\n"
    }

    // MARK: Backups

    public struct Backup: Sendable, Identifiable, Hashable {
        public let path: String, database: String, date: Date, bytes: UInt64
        public var id: String { path }
        public init(path: String, database: String, date: Date, bytes: UInt64) { self.path = path; self.database = database; self.date = date; self.bytes = bytes }
    }
    nonisolated(unsafe) public static var folder = NSHomeDirectory() + "/Library/Application Support/Devtop/Backups"
    static func dir(_ s: DBServer, _ db: String) -> String { "\(folder)/\(s.engine)-\(s.port)/\(db)" }

    /// How many snapshots a database has and when the newest was taken, from the files alone (no server needed):
    /// any engine's folder for that port.
    public static func snapshots(port: UInt16?, db: String) -> (count: Int, latest: Date?) {
        let fm = FileManager.default
        let engines = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { port == nil || $0.hasSuffix("-\(port!)") }
        let found = engines.flatMap { e -> [Backup] in
            let d = "\(folder)/\(e)/\(db)"
            return ((try? fm.contentsOfDirectory(atPath: d)) ?? []).compactMap { describe(d + "/" + $0, db) }
        }
        return (found.count, found.map(\.date).max())
    }

    /// A full copy of one database: PostgreSQL's compressed custom format, or a MySQL dump. Newest copies first in `backups`.
    /// `quick` is for a backup taken while a migration waits: it gives up after a minute, and PostgreSQL doesn't wait
    /// more than five seconds for a table the migration holds.
    public static func backup(_ s: DBServer, _ db: String, note: String = "", quick: Bool = false) throws -> Backup {
        let d = dir(s, db)
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime])
            .replacingOccurrences(of: ":", with: "-")
        let file = "\(d)/\(db)-\(stamp)\(note.isEmpty ? "" : "-" + note).\(s.engine == "postgresql" ? "dump" : "sql")"
        let r: (ok: Bool, err: String)
        switch s.engine {
        case "postgresql": r = exec(s.binaries + "/bin/pg_dump", pg(s, db) + ["-Fc", "-f", file] + (quick ? ["--lock-wait-timeout=5000"] : []), timeout: quick ? 60 : 1800)
        case "mysql", "mariadb":
            let tool = FileManager.default.isExecutableFile(atPath: s.binaries + "/bin/mysqldump") ? "mysqldump" : "mariadb-dump"
            r = exec(s.binaries + "/bin/" + tool, my(s) + ["--single-transaction", "--routines", "--triggers", "--result-file=" + file, db], timeout: quick ? 60 : 1800)
        default: throw Failure("Backups aren't available for \(s.type).")
        }
        guard r.ok else { try? FileManager.default.removeItem(atPath: file); throw Failure(r.err) }
        return describe(file, db)!
    }
    public static func backups(_ s: DBServer, _ db: String) -> [Backup] {
        let d = dir(s, db)
        return ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).compactMap { describe(d + "/" + $0, db) }.sorted { $0.date > $1.date }
    }
    /// The note in a backup's file name ("before-migrate", "branch-main"), if any.
    public static func note(of b: Backup) -> String? {
        let name = ((b.path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard name.hasPrefix(b.database + "-") else { return nil }
        let rest = String(name.dropFirst(b.database.count + 1))
        guard let r = rest.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}(Z|[+-]\d{2}-\d{2})?-"#, options: .regularExpression) else { return nil }
        let n = String(rest[r.upperBound...])
        return n.isEmpty ? nil : n
    }
    /// A branch name as it appears in a backup's note.
    public static func branchNote(_ branch: String) -> String {
        "branch-" + String(branch.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" })
    }

    static func describe(_ path: String, _ db: String) -> Backup? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return Backup(path: path, database: db, date: a[.modificationDate] as? Date ?? Date(), bytes: (a[.size] as? NSNumber)?.uint64Value ?? 0)
    }
    /// Replaces the database's contents with a backup. A copy of what is there now is taken first, so a restore can be undone
    /// (`safetyCopy` false skips it, for a database that was just made empty).
    public static func restore(_ s: DBServer, _ db: String, from b: Backup, safetyCopy: Bool = true) throws {
        if safetyCopy { _ = try? backup(s, db, note: "before-restore") }
        let r: (ok: Bool, err: String)
        switch s.engine {
        case "postgresql": r = exec(s.binaries + "/bin/pg_restore", pg(s, db) + ["--clean", "--if-exists", "--no-owner", "--single-transaction", b.path], timeout: 1800)
        case "mysql", "mariadb": r = exec(s.binaries + "/bin/mysql", my(s) + [db], stdin: b.path, timeout: 1800)
        default: throw Failure("Restoring isn't available for \(s.type).")
        }
        guard r.ok else { throw Failure(r.err) }
    }

    public struct Failure: Error, LocalizedError { public let message: String; init(_ m: String) { message = m }; public var errorDescription: String? { message } }

    // MARK: Running the tools

    static func pg(_ s: DBServer, _ db: String) -> [String] { ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-d", db, "-w"] }
    static func my(_ s: DBServer) -> [String] { ["-h", "127.0.0.1", "-P", "\(s.port)", "-u", "root"] }

    /// Runs a tool and returns whether it worked, with its error output trimmed to the useful line.
    static func exec(_ exe: String, _ args: [String], stdin: String? = nil, timeout: Double = 30) -> (ok: Bool, err: String) {
        guard FileManager.default.isExecutableFile(atPath: exe) else { return (false, "\((exe as NSString).lastPathComponent) wasn't found next to the server.") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var env = ProcessInfo.processInfo.environment; env["PGCONNECT_TIMEOUT"] = "5"; env["MYSQL_PWD"] = nil; p.environment = env
        let err = Pipe(); p.standardError = err; p.standardOutput = FileHandle.nullDevice
        p.standardInput = stdin.flatMap { FileHandle(forReadingAtPath: $0) } ?? FileHandle.nullDevice
        do { try p.run() } catch { return (false, error.localizedDescription) }
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: t)
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); t.cancel()
        let text = String(decoding: e, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.lowercased().contains("using a password on the command line") }
        let msg = (text.first { $0.lowercased().contains("error") } ?? text.first ?? "It stopped with code \(p.terminationStatus).")
            .replacingOccurrences(of: "ERROR:  ", with: "").replacingOccurrences(of: "psql: error: ", with: "")
        return (p.terminationStatus == 0, msg)
    }
}
