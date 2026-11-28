import Foundation

/// A log file worth following for a process or project.
public struct LogSource: Hashable, Sendable, Identifiable {
    public let name: String, path: String
    public var id: String { path }
    public init(name: String, path: String) { self.name = name; self.path = path }
}

public enum LogFinder {
    /// Output of stack parts this app started, log files the process has open, then the project's usual log folders.
    public static func sources(for p: Proc?, root: String?, started: [StackRunner.Started] = []) -> [LogSource] {
        var out: [LogSource] = [], seen = Set<String>()
        func add(_ n: String, _ path: String) {
            guard seen.insert(path).inserted, FileManager.default.isReadableFile(atPath: path) else { return }
            out.append(LogSource(name: n, path: path))
        }
        if let p {
            for s in started where s.pid == p.pid || ProcTree.isAncestor(s.pid, of: p) { add("Output of \(s.part)", s.log) }
            for f in Kernel.openFiles(p.pid).files {
                let path = String(f.drop { $0 != " " }.drop { $0 == " " })
                if path.hasSuffix(".log") || path.contains("/logs/") || path.contains("/Logs/") { add((path as NSString).lastPathComponent, path) }
            }
        }
        if let root {
            for s in started where s.root == root { add("Output of \(s.part)", s.log) }
            for dir in ["storage/logs", "logs", "log", "var/log", "tmp/logs"] {
                let d = root + "/" + dir
                let files = ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".log") }
                    .map { (d + "/" + $0, modified(d + "/" + $0)) }.sorted { $0.1 > $1.1 }.prefix(4)
                for (f, _) in files { add("\(dir)/\((f as NSString).lastPathComponent)", f) }
            }
            for f in ["npm-debug.log", "yarn-error.log", "debug.log"] { add(f, root + "/" + f) }
            // Previous runs of stack parts, even when nothing is running now.
            let d = StackRunner.logs + "/" + (root as NSString).lastPathComponent
            for f in ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter({ $0.hasSuffix(".log") }).sorted() { add("Last run of \(f.dropLast(4))", d + "/" + f) }
        }
        let name = p?.name.lowercased() ?? ""
        if ["nginx", "php-fpm"].contains(where: name.hasPrefix) {
            let h = NSHomeDirectory() + "/Library/Application Support/Herd/Log"
            add("Herd nginx errors", h + "/nginx-error.log"); add("Herd PHP-FPM", h + "/php-fpm.log")
        }
        if ["postgres", "mysqld", "mariadbd", "redis-server"].contains(name), let p {
            let data = p.cwd.contains("DBngin") ? p.cwd : (p.command.components(separatedBy: " ").first { $0.contains("com.tinyapp.DBngin/Engines/") } ?? "")
            for f in ((try? FileManager.default.contentsOfDirectory(atPath: data)) ?? []) where f.hasSuffix(".log") || f.hasSuffix(".err") { add(f, data + "/" + f) }
        }
        return out
    }
    static func modified(_ p: String) -> Date { ((try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date) ?? .distantPast }
}

extension ProcTree {
    /// True when `pid` is `p` or one of its ancestors. Walks parents with the kernel, so it works without a snapshot.
    static func isAncestor(_ pid: Int32, of p: Proc) -> Bool {
        var cur = p.ppid, n = 0
        while cur > 1, n < 32 {
            if cur == pid { return true }
            var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, cur]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
            cur = info.kp_eproc.e_ppid; n += 1
        }
        return false
    }
}

/// Reads the end of a log and then only what is appended, so following a big log stays cheap.
public final class LogTail: @unchecked Sendable {
    public let path: String
    private var offset: UInt64 = 0
    private var inode: UInt64 = 0
    public init(path: String) { self.path = path }

    /// The last `bytes` of the file the first time, then anything new. Starts again when the file is replaced or truncated.
    public func read(initial bytes: UInt64 = 96 * 1024) -> (text: String, reset: Bool) {
        var st = stat()
        guard stat(path, &st) == 0 else { return ("", false) }
        let size = UInt64(st.st_size)
        var reset = false
        if UInt64(st.st_ino) != inode || size < offset { inode = UInt64(st.st_ino); offset = size > bytes ? size - bytes : 0; reset = true }
        guard size > offset, let h = FileHandle(forReadingAtPath: path) else { return ("", reset) }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        let d = h.readData(ofLength: Int(min(size - offset, 4 << 20)))
        offset += UInt64(d.count)
        var text = String(decoding: d, as: UTF8.self)
        if reset, offset > UInt64(d.count), let nl = text.firstIndex(of: "\n") { text = String(text[text.index(after: nl)...]) } // drop the cut-off first line
        return (LogText.clean(text), reset)
    }
}

public enum LogText {
    /// Removes terminal colour codes and carriage-return redraws.
    public static func clean(_ s: String) -> String {
        guard s.contains("\u{1B}") || s.contains("\r") else { return s }
        // Work on scalars: in Swift "\r\n" is one Character.
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView(), i = 0
        while i < u.count {
            let c = u[i]
            if c == "\u{1B}" {
                i += 1
                if i < u.count, u[i] == "[" {
                    i += 1
                    while i < u.count, !(("a"..."z").contains(u[i]) || ("A"..."Z").contains(u[i])) { i += 1 }
                    i += 1
                }
                continue
            }
            if c == "\r" {
                if i + 1 < u.count, u[i + 1] == "\n" { i += 1; continue } // a line end
                // A lone carriage return redraws the line.
                if let nl = out.lastIndex(of: "\n") { out = String.UnicodeScalarView(out[...nl]) } else { out = .init() }
                i += 1; continue
            }
            out.append(c); i += 1
        }
        return String(out)
    }
    public enum Level: Sendable { case error, warning, normal }
    public static func level(_ line: Substring) -> Level {
        let l = line.lowercased()
        if ["error", "exception", "fatal", "panic", "failed", "traceback", "uncaught", "err!", "critical", "sqlstate"].contains(where: l.contains) { return .error }
        if ["warn", "deprecated"].contains(where: l.contains) { return .warning }
        return .normal
    }
}
