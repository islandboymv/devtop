import Foundation

/// Reads a database: its tables, their rows, and queries typed by the developer. Read only, twice over: the session is
/// read only on the server (PostgreSQL's `default_transaction_read_only`, MySQL's `START TRANSACTION READ ONLY`), and
/// only one statement that reads (SELECT, WITH, SHOW, EXPLAIN, DESCRIBE, VALUES, TABLE) is sent.
public enum DBBrowser {
    public struct Table: Sendable, Hashable, Identifiable {
        public let schema: String?, name: String
        /// The server's estimate, cheap to read; nil when it doesn't keep one.
        public let rows: Int?
        public var id: String { (schema.map { $0 + "." } ?? "") + name }
        public init(schema: String?, name: String, rows: Int?) { self.schema = schema; self.name = name; self.rows = rows }
    }

    public struct Result: Sendable, Equatable {
        public var columns: [String]
        /// nil is SQL NULL.
        public var rows: [[String?]]
        public var truncated = false
        public init(columns: [String], rows: [[String?]], truncated: Bool = false) { self.columns = columns; self.rows = rows; self.truncated = truncated }

        public func csv() -> String {
            func field(_ v: String?) -> String {
                guard let v else { return "" }
                return v.contains { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" } ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v
            }
            return ([columns.map(field).joined(separator: ",")] + rows.map { $0.map(field).joined(separator: ",") }).joined(separator: "\n") + "\n"
        }
    }

    public static func supports(_ s: DBServer) -> Bool { ["postgresql", "mysql", "mariadb"].contains(s.engine) }

    /// The server's own databases, left out of the Browse menu.
    public static func isSystem(_ name: String, engine: String) -> Bool {
        engine == "postgresql" ? ["template0", "template1"].contains(name)
            : ["mysql", "information_schema", "performance_schema", "sys"].contains(name)
    }

    /// The most rows a query returns.
    public static let limit = 500

    // MARK: Questions

    public static func tables(_ s: DBServer, _ db: String) throws -> [Table] {
        switch s.engine {
        case "postgresql":
            let r = try run(s, db, """
                SELECT n.nspname, c.relname, c.reltuples::bigint FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace \
                WHERE c.relkind IN ('r','p','v','m','f') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%' \
                ORDER BY n.nspname = 'public' DESC, 1, 2
                """, checked: false)
            return r.rows.map { Table(schema: $0[0] == "public" ? nil : $0[0], name: $0[1] ?? "", rows: $0[2].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }) /* -1 or 0: not counted yet */ }
        default:
            let r = try run(s, db, "SELECT table_name, table_rows FROM information_schema.tables WHERE table_schema = \(literal(db)) ORDER BY table_name", checked: false)
            return r.rows.map { Table(schema: nil, name: $0[0] ?? "", rows: $0[1].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }) }
        }
    }

    /// A page of a table's rows, optionally filtered (a WHERE condition) and sorted by a column.
    public static func rows(_ s: DBServer, _ db: String, table: Table, filter: String = "", sort: (column: String, ascending: Bool)? = nil, offset: Int = 0) throws -> Result {
        try run(s, db, select(s, table: table, filter: filter, sort: sort, offset: offset))
    }

    /// How many rows match, counted exactly.
    public static func count(_ s: DBServer, _ db: String, table: Table, filter: String = "") throws -> Int {
        let f = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = try run(s, db, "SELECT COUNT(*) FROM \(qualified(s, table))" + (f.isEmpty ? "" : " WHERE \(f)"))
        return r.rows.first?.first.flatMap { $0.flatMap(Int.init) } ?? 0
    }

    /// Runs a query the developer typed, read only.
    public static func query(_ s: DBServer, _ db: String, _ sql: String) throws -> Result { try run(s, db, sql) }

    static func select(_ s: DBServer, table: Table, filter: String, sort: (column: String, ascending: Bool)?, offset: Int) -> String {
        let f = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        var q = "SELECT * FROM \(qualified(s, table))"
        if !f.isEmpty { q += " WHERE \(f)" }
        if let sort { q += " ORDER BY \(ident(s, sort.column)) \(sort.ascending ? "ASC" : "DESC")" }
        return q + " LIMIT \(limit) OFFSET \(max(0, offset))"
    }

    // MARK: Read only

    public struct Refused: Error, LocalizedError { public let message: String; public var errorDescription: String? { message } }

    /// Why a query can't be run here, or nil when it only reads. A safety net against mistakes, alongside the read-only session.
    public static func refusal(_ sql: String) -> String? {
        let bare = stripped(sql)
        var body = bare.trimmingCharacters(in: .whitespacesAndNewlines)
        while body.hasSuffix(";") { body = String(body.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) }
        if body.isEmpty { return "Type a query first." }
        if body.contains(";") { return "Run one statement at a time." }
        let first = body.split(whereSeparator: { $0.isWhitespace || $0 == "(" }).first.map { $0.uppercased() } ?? ""
        guard ["SELECT", "WITH", "SHOW", "EXPLAIN", "DESCRIBE", "DESC", "VALUES", "TABLE"].contains(first) else {
            return "Only queries that read run here (SELECT, WITH, SHOW, EXPLAIN). To change data, use your app or a client like TablePlus."
        }
        let upper = body.uppercased()
        for word in ["INTO OUTFILE", "INTO DUMPFILE", "FOR UPDATE", "FOR SHARE", "LOCK IN SHARE MODE"] where upper.contains(word) {
            return "\(word.capitalized) isn't allowed here: only queries that read run."
        }
        // EXPLAIN ANALYZE runs the statement it explains.
        if first == "EXPLAIN", let rest = Optional(upper.dropFirst(7)), rest.range(of: #"\b(INSERT|UPDATE|DELETE|MERGE|CREATE|DROP|ALTER|TRUNCATE)\b"#, options: .regularExpression) != nil {
            return "Only queries that read run here."
        }
        // A WITH can hide a change: WITH x AS (DELETE … RETURNING *) SELECT …
        if first == "WITH", upper.range(of: #"\b(INSERT|UPDATE|DELETE|MERGE)\b"#, options: .regularExpression) != nil {
            return "Only queries that read run here."
        }
        return nil
    }

    /// The SQL with its strings, quoted names and comments blanked out, so a ";" or keyword inside them doesn't count.
    static func stripped(_ sql: String) -> String {
        var out = "", i = sql.startIndex
        func peek(_ off: Int) -> Character? { sql.index(i, offsetBy: off, limitedBy: sql.endIndex).flatMap { $0 < sql.endIndex ? sql[$0] : nil } }
        while i < sql.endIndex {
            let c = sql[i]
            if c == "-" && peek(1) == "-" || c == "#" {
                while i < sql.endIndex && sql[i] != "\n" { i = sql.index(after: i) }
                out += " "; continue
            }
            if c == "/" && peek(1) == "*" {
                i = sql.index(i, offsetBy: 2)
                while i < sql.endIndex && !(sql[i] == "*" && peek(1) == "/") { i = sql.index(after: i) }
                i = i < sql.endIndex ? sql.index(i, offsetBy: 2, limitedBy: sql.endIndex) ?? sql.endIndex : i
                out += " "; continue
            }
            if c == "'" || c == "\"" || c == "`" {
                i = sql.index(after: i)
                while i < sql.endIndex {
                    if sql[i] == "\\" && c == "'" { i = sql.index(after: i); if i < sql.endIndex { i = sql.index(after: i) }; continue }
                    if sql[i] == c { if peek(1) == c { i = sql.index(i, offsetBy: 2); continue }; break }
                    i = sql.index(after: i)
                }
                if i < sql.endIndex { i = sql.index(after: i) }
                out += c == "'" ? "''" : "x"; continue
            }
            if c == "$", let end = dollarTag(sql, at: i) {
                // PostgreSQL $tag$ … $tag$ strings.
                let tag = String(sql[i..<end])
                if let close = sql.range(of: tag, range: end..<sql.endIndex) { i = close.upperBound } else { i = sql.endIndex }
                out += "''"; continue
            }
            out.append(c); i = sql.index(after: i)
        }
        return out
    }

    private static func dollarTag(_ s: String, at i: String.Index) -> String.Index? {
        var j = s.index(after: i)
        while j < s.endIndex, s[j].isLetter || s[j].isNumber || s[j] == "_" { j = s.index(after: j) }
        guard j < s.endIndex, s[j] == "$", !(s[s.index(after: i)].isNumber) || j == s.index(after: i) else { return nil }
        return s.index(after: j)
    }

    // MARK: Names and values

    static func ident(_ s: DBServer, _ name: String) -> String {
        s.engine == "postgresql" ? "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : "`" + name.replacingOccurrences(of: "`", with: "``") + "`"
    }
    public static func qualified(_ s: DBServer, _ t: Table) -> String { (t.schema.map { ident(s, $0) + "." } ?? "") + ident(s, t.name) }
    static func literal(_ v: String) -> String { "'" + v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "''") + "'" }

    // MARK: Running

    static func run(_ s: DBServer, _ db: String, _ sql: String, checked: Bool = true) throws -> Result {
        if checked, let why = refusal(sql) { throw Refused(message: why) }
        var body = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        while body.hasSuffix(";") { body = String(body.dropLast()) }
        switch s.engine {
        case "postgresql":
            let out = try exec(s.binaries + "/bin/psql", DBTools.pg(s, db) + ["-X", "--csv", "-v", "ON_ERROR_STOP=1", "-c", body],
                               env: ["PGOPTIONS": "-c default_transaction_read_only=on -c statement_timeout=15000"])
            return parseCSV(out)
        case "mysql", "mariadb":
            let script = "SET SESSION TRANSACTION READ ONLY; SET SESSION max_execution_time = 15000; START TRANSACTION READ ONLY; \(body); ROLLBACK;"
            // MariaDB names the timeout differently and ignores a setting it doesn't know only when told to.
            let fixed = s.engine == "mariadb" ? script.replacingOccurrences(of: "SET SESSION max_execution_time = 15000; ", with: "SET SESSION max_statement_time = 15; ") : script
            let out = try exec(s.binaries + "/bin/mysql", DBTools.my(s) + ["--batch", "--default-character-set=utf8mb4", db, "-e", fixed], env: [:])
            return parseTabs(out)
        default:
            throw Refused(message: "\(s.type) has no tables to browse.")
        }
    }

    static func exec(_ exe: String, _ args: [String], env extra: [String: String]) throws -> String {
        guard FileManager.default.isExecutableFile(atPath: exe) else { throw Refused(message: "\((exe as NSString).lastPathComponent) wasn't found next to the server.") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var env = ProcessInfo.processInfo.environment; env["PGCONNECT_TIMEOUT"] = "5"; env["MYSQL_PWD"] = nil
        for (k, v) in extra { env[k] = v }
        p.environment = env
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        try p.run()
        let t = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: t)
        // Read both pipes at once, so a large result can't fill one while the other waits.
        var errData = Data()
        let g = DispatchGroup(); g.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        g.wait(); p.waitUntilExit(); t.cancel()
        guard p.terminationStatus == 0 else {
            let lines = String(decoding: errData, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.lowercased().contains("password on the command line") }
            let msg = lines.first { $0.contains("ERROR") } ?? lines.first ?? "It stopped with code \(p.terminationStatus)."
            throw Refused(message: msg.replacingOccurrences(of: #"^(psql:.*?)?ERROR:\s+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^ERROR \d+ \([0-9A-Z]+\)( at line \d+)?: "#, with: "", options: .regularExpression))
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// psql --csv: a header line, then rows. An empty field without quotes is NULL; "" is an empty string.
    static func parseCSV(_ text: String) -> Result {
        var records: [[String?]] = [], record: [String?] = [], field = "", quoted = false, inQuotes = false
        var it = Array(text.unicodeScalars)[...]
        func endField() { record.append(field.isEmpty && !quoted ? nil : field); field = ""; quoted = false }
        while let c = it.popFirst() {
            if inQuotes {
                if c == "\"" { if it.first == "\"" { field.unicodeScalars.append("\""); it.removeFirst() } else { inQuotes = false } }
                else { field.unicodeScalars.append(c) }
            } else if c == "\"" { inQuotes = true; quoted = true }
            else if c == "," { endField() }
            else if c == "\n" { endField(); records.append(record); record = [] }
            else if c == "\r" { continue }
            else { field.unicodeScalars.append(c) }
        }
        if !field.isEmpty || quoted || !record.isEmpty { endField(); records.append(record) }
        guard let head = records.first else { return Result(columns: [], rows: []) }
        let rows = Array(records.dropFirst())
        return Result(columns: head.map { $0 ?? "" }, rows: Array(rows.prefix(limit)), truncated: rows.count > limit)
    }

    /// mysql --batch: tab-separated with \t \n \\ \0 escaped, NULL written as NULL.
    static func parseTabs(_ text: String) -> Result {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        guard let head = lines.first else { return Result(columns: [], rows: []) }
        func unescape(_ f: Substring) -> String? {
            if f == "NULL" { return nil }
            guard f.contains("\\") else { return String(f) }
            var out = "", esc = false
            for c in f {
                if esc { switch c { case "t": out += "\t"; case "n": out += "\n"; case "0": out += "\0"; case "r": out += "\r"; default: out.append(c) }; esc = false }
                else if c == "\\" { esc = true } else { out.append(c) }
            }
            return out
        }
        let rows = lines.dropFirst().map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(unescape) }
        return Result(columns: head.split(separator: "\t", omittingEmptySubsequences: false).map(String.init), rows: Array(rows.prefix(limit)), truncated: rows.count > limit)
    }
}
