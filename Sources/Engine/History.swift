import Foundation
import SQLite3

public struct HistoryPoint: Sendable, Equatable {
    public let time: Date, cpu: Double, memory: Double
    public init(time: Date, cpu: Double, memory: Double) { self.time = time; self.cpu = cpu; self.memory = memory }
}

/// One row a minute for each project (and one for the whole Mac), kept 30 days in a private local file.
public final class History: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    private var bucket: Int64 = 0
    private var acc: [String: (cpu: Double, mem: Double, n: Double)] = [:]
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    public static let system = ""

    public init?(path: String) {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(path, &db) == SQLITE_OK else { sqlite3_close(db); return nil }
        chmod(path, 0o600)
        sqlite3_busy_timeout(db, 1000)
        for q in ["PRAGMA journal_mode=WAL", "PRAGMA synchronous=NORMAL",
                  "CREATE TABLE IF NOT EXISTS samples(t INTEGER NOT NULL, project TEXT NOT NULL, cpu REAL NOT NULL, mem REAL NOT NULL, PRIMARY KEY(project,t)) WITHOUT ROWID",
                  "CREATE INDEX IF NOT EXISTS samples_t ON samples(t)",
                  "CREATE TABLE IF NOT EXISTS builds(t INTEGER NOT NULL, project TEXT NOT NULL, command TEXT NOT NULL, seconds REAL NOT NULL)",
                  "CREATE INDEX IF NOT EXISTS builds_p ON builds(project, command, t)",
                  "CREATE TABLE IF NOT EXISTS checks(t INTEGER NOT NULL, target TEXT NOT NULL, ms REAL, status INTEGER NOT NULL)",
                  "CREATE INDEX IF NOT EXISTS checks_t ON checks(target, t)"] {
            guard sqlite3_exec(db, q, nil, nil, nil) == SQLITE_OK else { sqlite3_close(db); db = nil; return nil }
        }
    }
    deinit { sqlite3_close(db) }

    /// values: project root → (cpu %, bytes). Averages within each minute, then writes once.
    public func add(_ values: [String: (Double, Double)], at date: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        let b = Int64(date.timeIntervalSince1970) / 60
        if b != bucket { flushLocked(); bucket = b }
        for (k, v) in values { let a = acc[k] ?? (0, 0, 0); acc[k] = (a.cpu + v.0, a.mem + v.1, a.n + 1) }
    }
    public func flush() { lock.lock(); flushLocked(); lock.unlock() }

    private func flushLocked() {
        guard !acc.isEmpty else { return }
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        var st: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO samples VALUES(?,?,?,?)", -1, &st, nil) == SQLITE_OK {
            for (k, a) in acc {
                sqlite3_bind_int64(st, 1, bucket * 60); sqlite3_bind_text(st, 2, k, -1, transient)
                sqlite3_bind_double(st, 3, a.cpu / a.n); sqlite3_bind_double(st, 4, a.mem / a.n)
                sqlite3_step(st); sqlite3_reset(st)
            }
        }
        sqlite3_finalize(st)
        if bucket % 60 == 0 {
            let old = bucket * 60 - 30 * 86400
            for t in ["samples", "checks"] { sqlite3_exec(db, "DELETE FROM \(t) WHERE t < \(old)", nil, nil, nil) }
            sqlite3_exec(db, "DELETE FROM builds WHERE t < \(bucket * 60 - 180 * 86400)", nil, nil, nil)
        }
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
        acc = [:]
    }

    public func points(_ project: String, since: Date, buckets: Int = 240) -> [HistoryPoint] {
        lock.lock(); defer { lock.unlock() }
        let from = Int64(since.timeIntervalSince1970), step = max(60, (Int64(Date().timeIntervalSince1970) - from) / Int64(buckets))
        var st: OpaquePointer?, out: [HistoryPoint] = []
        guard sqlite3_prepare_v2(db, "SELECT (t/?1)*?1, avg(cpu), avg(mem) FROM samples WHERE project=?2 AND t>=?3 GROUP BY 1 ORDER BY 1", -1, &st, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(st, 1, step); sqlite3_bind_text(st, 2, project, -1, transient); sqlite3_bind_int64(st, 3, from)
        while sqlite3_step(st) == SQLITE_ROW {
            out.append(.init(time: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))), cpu: sqlite3_column_double(st, 1), memory: sqlite3_column_double(st, 2)))
        }
        sqlite3_finalize(st)
        return out
    }

    public struct Total: Sendable, Identifiable {
        public let project: String, averageCPU: Double, peakMemory: Double, minutes: Int; public var id: String { project }
        public init(project: String, averageCPU: Double, peakMemory: Double, minutes: Int) { self.project = project; self.averageCPU = averageCPU; self.peakMemory = peakMemory; self.minutes = minutes }
    }
    public func totals(since: Date) -> [Total] {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?, out: [Total] = []
        guard sqlite3_prepare_v2(db, "SELECT project, avg(cpu), max(mem), count(*) FROM samples WHERE t>=? AND project<>'' GROUP BY project ORDER BY 2*4 DESC", -1, &st, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(st, 1, Int64(since.timeIntervalSince1970))
        while sqlite3_step(st) == SQLITE_ROW {
            out.append(.init(project: String(cString: sqlite3_column_text(st, 0)), averageCPU: sqlite3_column_double(st, 1), peakMemory: sqlite3_column_double(st, 2), minutes: Int(sqlite3_column_int64(st, 3))))
        }
        sqlite3_finalize(st)
        return out.sorted { $0.averageCPU * Double($0.minutes) > $1.averageCPU * Double($1.minutes) }
    }
    // MARK: Builds, kept 180 days

    public func addBuild(_ b: BuildRun) {
        exec("INSERT INTO builds VALUES(?,?,?,?)") { st in
            sqlite3_bind_int64(st, 1, Int64(b.started.timeIntervalSince1970)); sqlite3_bind_text(st, 2, b.project, -1, self.transient)
            sqlite3_bind_text(st, 3, b.command, -1, self.transient); sqlite3_bind_double(st, 4, b.seconds)
        }
    }
    public func builds(since: Date, limit: Int = 500) -> [BuildRun] {
        var out: [BuildRun] = []
        query("SELECT t, project, command, seconds FROM builds WHERE t >= ? ORDER BY t DESC LIMIT \(limit)", bind: { sqlite3_bind_int64($0, 1, Int64(since.timeIntervalSince1970)) }) { st in
            out.append(.init(project: String(cString: sqlite3_column_text(st, 1)), command: String(cString: sqlite3_column_text(st, 2)),
                             started: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))), seconds: sqlite3_column_double(st, 3)))
        }
        return out
    }

    // MARK: Response checks, kept 30 days

    public struct Check: Sendable, Equatable { public let time: Date, ms: Double?, status: Int }
    /// target is "port:3000" or a URL. status 0 means no HTTP response; ms nil means it timed out.
    public func addCheck(_ target: String, ms: Double?, status: Int, at date: Date = Date()) {
        exec("INSERT INTO checks VALUES(?,?,?,?)") { st in
            sqlite3_bind_int64(st, 1, Int64(date.timeIntervalSince1970)); sqlite3_bind_text(st, 2, target, -1, self.transient)
            if let ms { sqlite3_bind_double(st, 3, ms) } else { sqlite3_bind_null(st, 3) }
            sqlite3_bind_int64(st, 4, Int64(status))
        }
    }
    public func checks(_ target: String, since: Date) -> [Check] {
        var out: [Check] = []
        query("SELECT t, ms, status FROM checks WHERE target = ? AND t >= ? ORDER BY t", bind: {
            sqlite3_bind_text($0, 1, target, -1, self.transient); sqlite3_bind_int64($0, 2, Int64(since.timeIntervalSince1970)) }) { st in
            out.append(.init(time: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 0))),
                             ms: sqlite3_column_type(st, 1) == SQLITE_NULL ? nil : sqlite3_column_double(st, 1), status: Int(sqlite3_column_int64(st, 2))))
        }
        return out
    }

    private func exec(_ sql: String, bind: (OpaquePointer?) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
        bind(st); sqlite3_step(st); sqlite3_finalize(st)
    }
    private func query(_ sql: String, bind: (OpaquePointer?) -> Void, row: (OpaquePointer?) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
        bind(st)
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
        sqlite3_finalize(st)
    }

    public func clear() { lock.lock(); acc = [:]; for t in ["samples", "builds", "checks"] { sqlite3_exec(db, "DELETE FROM \(t)", nil, nil, nil) }; sqlite3_exec(db, "VACUUM", nil, nil, nil); lock.unlock() }
}
