import Foundation

/// Finds errors in a dev server's output: stack traces, ERROR lines, uncaught exceptions and 5xx responses.
/// Reads only what was added since the last look, so watching a busy log stays cheap.
public enum LogErrors {
    public struct Found: Sendable, Equatable {
        public var count: Int
        public var last: String
        public var at: Date
        public init(count: Int, last: String, at: Date) { self.count = count; self.last = last; self.at = at }
    }

    private static let patterns: [NSRegularExpression] = [
        #"\b(ERROR|FATAL|CRITICAL)\b"#,
        #"\b[A-Z][A-Za-z]*(Error|Exception)\b[:\s]"#,
        #"Traceback \(most recent call last\)"#,
        #"^panic: "#,
        #"^Error: "#,                       // Node's thrown errors: "Error: listen EADDRINUSE…"
        #"PHP (Fatal|Parse) error"#,
        #"Unhandled(Promise)?Rejection"#,
        #"\bUncaught\b"#,
        #"(^|["\s])(GET|POST|PUT|PATCH|DELETE)\s+\S+.*\s5\d\d(\s|$)"#,
        #"\[(error|fatal)\]"#,
        #"can't open file|No such file or directory|\[Errno \d+\]|command not found|Cannot find module"#,
        // A Laravel queue worker's failed job: "App\Jobs\SendInvoice ..... 12.34ms FAIL", or before Laravel 9
        // "[2026-12-20 10:00:01][42] Failed:  App\Jobs\SendInvoice". The worker keeps running, so this is the only sign.
        #"\S\s\.{3,}.*\sFAIL\s*$"#,
        #"^\[[^\]]+\]\[[^\]]+\] Failed:\s+\S"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.anchorsMatchLines]) }

    /// Lines that mention errors without being one.
    private static let harmless = ["0 errors", "no errors", "error_reporting", "errors: 0", "ErrorBoundary", "onError", "console.error = "]

    public static func isError(_ line: String) -> Bool {
        let l = line.trimmingCharacters(in: .whitespaces)
        guard l.count > 3, !harmless.contains(where: { l.contains($0) }) else { return false }
        let r = NSRange(l.startIndex..., in: l)
        return patterns.contains { $0.firstMatch(in: l, range: r) != nil }
    }

    /// The job a Laravel queue worker's line says failed, such as "App\\Jobs\\SendInvoice"; nil for any other line.
    public static func failedJob(_ line: String) -> String? {
        let l = strip(line)
        if let m = l.firstMatch(of: #/(\S+)\s\.{3,}.*\sFAIL\s*$/#) { return String(m.1) }
        if let m = l.firstMatch(of: #/\] Failed:\s+(\S+)/#) { return String(m.1) }
        return nil
    }

    /// The error lines in some text, ANSI colours removed.
    public static func scan(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map(strip).filter(isError)
    }

    public static func strip(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
    }

    /// Follows log files: each call reads what was appended since the last one (at most 256 KB) and counts errors.
    public final class Watcher: @unchecked Sendable {
        private var offsets: [String: UInt64] = [:]
        private let lock = NSLock()
        public init() {}
        /// New error lines in `path` since the last call. The first call only notes where the file ends.
        public func new(in path: String) -> [String] {
            guard let h = FileHandle(forReadingAtPath: path) else { return [] }
            defer { try? h.close() }
            let end = (try? h.seekToEnd()) ?? 0
            lock.lock(); let from = offsets[path]; offsets[path] = end; lock.unlock()
            guard var start = from else { return [] }
            if end < start { start = 0 } // the log was cleared or rotated
            guard end > start else { return [] }
            start = max(start, end > 262_144 ? end - 262_144 : 0)
            try? h.seek(toOffset: start)
            guard let d = try? h.read(upToCount: Int(end - start)) else { return [] }
            return scan(String(decoding: d, as: UTF8.self))
        }
        public func forget(_ path: String) { lock.lock(); offsets[path] = nil; lock.unlock() }
    }
}
