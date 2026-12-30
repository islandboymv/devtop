import Foundation

/// Something that went wrong in a project's part while Devtop was watching: it crashed, or it printed an error.
public struct Problem: Sendable, Equatable {
    public enum Kind: String, Sendable {
        /// Exited on its own with an error code or a signal.
        case crashed
        /// Gone from the running parts without Devtop seeing how it ended.
        case vanished
        /// A new error line in its output.
        case error
    }
    /// Its place in the order problems were seen; cursors count these.
    public let seq: Int
    public let root: String, part: String
    public let kind: Kind
    public let at: Date
    /// "Exited with code 1", "Logged an error".
    public let summary: String
    /// The error lines with a few lines around them, or the last output before a crash. Error lines start with "> ".
    public let lines: [String]
    public let finding: StartDiagnosis.Finding?
    public var project: String { (root as NSString).lastPathComponent }

    public var text: String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        var s = "\(project) · \(part): \(summary) (\(f.string(from: at)))"
        if let finding {
            s += "\nWhy: \(finding.title). \(finding.detail)"
            if case .command(let c) = finding.fix { s += " Fix: run `\(c)` in the part's folder, then restart it." }
        }
        if !lines.isEmpty {
            s += "\n" + (kind == .error ? "Output:" : "Last output:") + "\n" + lines.map { $0.hasPrefix("> ") ? $0 : "  " + $0 }.joined(separator: "\n")
        }
        return s
    }
}

/// Watches every saved project for problems as they happen: parts that crash or vanish (from running.json and
/// exits.jsonl, which the app and devtopd write) and new error lines in their logs (followed from where each file
/// ended, through rotation and truncation). One poll every half second, reading only what was appended.
public final class ProblemWatch: @unchecked Sendable {
    /// File access, so tests can use files that live only in memory.
    public struct Files: Sendable {
        /// The file's identity (inode) and size, or nil when it doesn't exist.
        public var stat: @Sendable (String) -> (id: UInt64, size: UInt64)?
        /// Up to `count` bytes from `offset`.
        public var read: @Sendable (_ path: String, _ offset: UInt64, _ count: Int) -> Data?
        public init(stat: @escaping @Sendable (String) -> (id: UInt64, size: UInt64)?, read: @escaping @Sendable (String, UInt64, Int) -> Data?) {
            self.stat = stat; self.read = read
        }
        public static let disk = Files(stat: { path in
            guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
            return ((a[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0, (a[.size] as? NSNumber)?.uint64Value ?? 0)
        }, read: { path, offset, count in
            guard let h = FileHandle(forReadingAtPath: path) else { return nil }
            defer { try? h.close() }
            try? h.seek(toOffset: offset)
            return try? h.read(upToCount: count)
        })
    }

    /// Where problems come from; tests point these elsewhere.
    public struct Sources: Sendable {
        public var stacks: @Sendable () -> [Stack] = { StackFile.load() }
        /// Everything in running.json, dead entries included.
        public var running: @Sendable () -> [StackRunner.Started]
        public var alive: @Sendable (StackRunner.Started) -> Bool = { $0.isAlive }
        public var exits: String
        public var logPath: @Sendable (_ root: String, _ part: String) -> String = { StackRunner.logPath($0, $1) }
        public var files: Files = .disk
        public var now: @Sendable () -> Date = { Date() }
        public var interval: TimeInterval = 0.5
        public init(support: String = Paths.support) {
            let file = support + "/running.json"
            running = { StackRunner.read(file) }
            exits = StackRunner.exitsFile(running: file)
        }
    }

    public let sources: Sources
    /// Tells cursors from an earlier `devtop mcp` apart from this one's.
    public let session: String

    /// Where a watch had got to, for the watch of a newer `devtop mcp` that takes over its connection: the cursors it
    /// handed out keep working.
    public struct Resume: Codable, Equatable, Sendable {
        public var session: String, seq: Int
        public var since: Date?
        /// The last problem seen: when, and "project · part".
        public var last: Date?, lastWhere: String?
        public var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        public init?(text: String) {
            guard let r = try? JSONDecoder().decode(Resume.self, from: Data(text.utf8)) else { return nil }
            self = r
        }
        public init(session: String, seq: Int, since: Date?, last: Date?, lastWhere: String?) {
            self.session = session; self.seq = seq; self.since = since; self.last = last; self.lastWhere = lastWhere
        }
    }
    private let resumed: Resume?

    public init(_ sources: Sources = Sources(), resume: Resume? = nil) {
        self.sources = sources
        session = resume?.session ?? String(UUID().uuidString.prefix(8)).lowercased()
        resumed = resume
        seq = resume?.seq ?? 0
    }

    /// What a watch taking over from this one needs.
    public var resume: Resume {
        cond.lock(); defer { cond.unlock() }
        let last = problems.last
        return Resume(session: session, seq: seq, since: _since, last: last?.at ?? (seq == resumed?.seq ? resumed?.last : nil),
                      lastWhere: last.map { "\($0.project) · \($0.part)" } ?? (seq == resumed?.seq ? resumed?.lastWhere : nil))
    }

    // Followed by poll(), one at a time.
    private struct Tail { var id: UInt64?; var offset: UInt64; var partial = ""; var before: [String] = [] }
    private let pollLock = NSLock(), startLock = NSLock()
    private var tails: [String: Tail] = [:]
    private var exitsTail: Tail?
    private var seenExits = Set<String>()
    private var dead: [String: Int] = [:]         // process → polls seen dead while still listed as running
    /// Processes ("pid@start") already reported as crashed or vanished, or noted as asked to stop. Keyed with the
    /// start time, so a later process that gets the same pid is a new one.
    private var reported = Set<String>()
    private var starts: [Int32: UInt64] = [:]     // pid → start time, from running.json, for older exit records
    private var stacks: [Stack] = []
    private var polls = 0

    // Shared with waiters.
    private let cond = NSCondition()
    private var problems: [Problem] = []
    private var seq = 0
    private var listeners: [@Sendable (Problem) -> Void] = []
    private var thread: Thread?
    private var stopped = false
    private var waiters = 0
    /// After taking over: the position after the first look, below which nothing counts as new (what that look found
    /// happened before, while the earlier watch was in charge).
    private var floor = 0
    private var _since: Date?
    /// When the watch began.
    public var since: Date? { cond.lock(); defer { cond.unlock() }; return _since }
    /// Callers blocked in wait() right now (tests wait for this before making something happen).
    public var waiting: Int { cond.lock(); defer { cond.unlock() }; return waiters }

    /// Starts watching, once: the first poll notes where every file ends now, so only what follows is new.
    public func start() {
        // Held through the first poll, so a second caller can't take a cursor before the baseline exists.
        startLock.lock(); defer { startLock.unlock() }
        cond.lock()
        guard thread == nil, !stopped else { cond.unlock(); return }
        let t = Thread { [weak self] in
            while let self, !self.isStopped {
                // This thread never ends, so without a pool of its own nothing a poll autoreleases (an NSError for every
                // log that doesn't exist yet) would ever be freed.
                autoreleasepool { self.poll() }
                self.cond.lock(); if !self.stopped { _ = self.cond.wait(until: Date().addingTimeInterval(self.sources.interval)) }; self.cond.unlock()
            }
        }
        t.name = "Devtop problem watch"; t.qualityOfService = .utility
        thread = t
        cond.unlock()
        poll()
        t.start()
    }
    public func stop() { cond.lock(); stopped = true; cond.broadcast(); cond.unlock() }
    private var isStopped: Bool { cond.lock(); defer { cond.unlock() }; return stopped }

    /// Called (on the watcher's thread) for each new problem.
    public func observe(_ f: @escaping @Sendable (Problem) -> Void) { cond.lock(); listeners.append(f); cond.unlock() }

    /// Wakes waiters so they look at their cancellation.
    public func wake() { cond.lock(); cond.broadcast(); cond.unlock() }

    // MARK: - Cursors

    public var current: Int { cond.lock(); defer { cond.unlock() }; return seq }
    public func cursor(_ n: Int) -> String { "\(session)-\(n)" }
    /// The position a cursor names, or nil when it is from another session (or isn't a cursor).
    public func position(_ cursor: String) -> Int? {
        let p = cursor.trimmingCharacters(in: .whitespaces).split(separator: "-")
        guard p.count == 2, p[0] == session[...], let n = Int(p[1]), n >= 0 else { return nil }
        cond.lock(); defer { cond.unlock() }
        return max(min(n, seq), floor)
    }

    /// What a cursor's position means, for answers: "no problems recorded since 11:48:31" or "last problem 11:50:02,
    /// in shop · web", and how many came after it.
    public func describe(_ n: Int) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        cond.lock(); defer { cond.unlock() }
        var s: String
        if let p = problems.first(where: { $0.seq == n }) {
            s = "last problem \(f.string(from: p.at)), in \(p.project) · \(p.part)"
        } else if let r = resumed, n == r.seq, let at = r.last {
            s = "last problem \(f.string(from: at))" + (r.lastWhere.map { ", in \($0)" } ?? "")
        } else if n <= floor || n == 0 {
            s = "no problems recorded" + (_since.map { " since \(f.string(from: $0))" } ?? "")
        } else {
            s = "problem \(n) of this session"
        }
        let after = seq - n
        if after > 0 { s += "; \(after) recorded since, which wait_for_problem with this cursor shows" }
        return s
    }

    /// The problems seen so far, newest last.
    public func recent(_ root: String? = nil, limit: Int = 20) -> [Problem] {
        cond.lock(); defer { cond.unlock() }
        return Array(problems.filter { root == nil || $0.root == root }.suffix(limit))
    }

    /// Blocks until a problem after `after` shows up in one of `roots` (nil: any project), the deadline passes or the
    /// call is cancelled. Returns what it found and the position to wait from next.
    public func wait(after: Int, roots: Set<String>?, until deadline: Date, cancelled: @Sendable () -> Bool = { false }) -> (problems: [Problem], next: Int) {
        cond.lock(); waiters += 1
        defer { waiters -= 1; cond.unlock() }
        while true {
            let found = problems.filter { $0.seq > after && (roots?.contains($0.root) ?? true) }
            let left = deadline.timeIntervalSince(sources.now())
            if !found.isEmpty || left <= 0 || cancelled() || stopped { return (found, seq) }
            _ = cond.wait(until: Date().addingTimeInterval(min(left, 0.25)))
        }
    }

    // MARK: - Polling

    /// One look at everything. Called by the watcher's thread; tests call it directly.
    public func poll() {
        pollLock.lock(); defer { pollLock.unlock() }
        let first = polls == 0
        if polls % 10 == 0 { stacks = sources.stacks() }
        polls += 1
        var found: [(root: String, part: String, kind: Problem.Kind, summary: String, lines: [String], finding: StartDiagnosis.Finding?, at: Date, quiet: Bool)] = []
        let now = sources.now()
        cond.lock(); let began = _since; cond.unlock()

        // Logs of saved parts and of anything running.
        let running = sources.running()
        for s in running where s.start != 0 { starts[s.pid] = s.start }
        func id(_ pid: Int32, _ start: UInt64?) -> String { "\(pid)@\(start ?? starts[pid] ?? 0)" }
        var targets: [String: (root: String, part: String)] = [:]
        for st in stacks { for p in st.parts { targets[sources.logPath(st.root, p.name)] = (st.root, p.name) } }
        for s in running where !s.log.isEmpty { targets[s.log] = (s.root, s.part) }
        for (path, t) in targets.sorted(by: { $0.key < $1.key }) {
            let lines = follow(path)
            guard let errs = Self.errors(in: lines.new, before: lines.before) else { continue }
            let finding = StartDiagnosis.diagnose(errs.map { $0.hasPrefix("> ") ? String($0.dropFirst(2)) : $0 }, root: folder(t.root, t.part))
            let summary = errs.lazy.compactMap { LogErrors.failedJob($0) }.first.map { "A queue job failed: \($0)" } ?? "Logged an error"
            found.append((t.root, t.part, .error, summary, errs, finding, now, false))
        }

        // Exits the app and devtopd noted.
        let exitsNew = follow(sources.exits, raw: true).new
        for r in exitsNew.compactMap({ StackRunner.readExits(Data($0.utf8)).first }) {
            guard seenExits.insert("\(r.pid)@\(r.at.timeIntervalSince1970)@\(r.asked)").inserted else { continue }
            // Asked to stop (perhaps by another process than the one that started it): its end is no problem.
            if r.asked { reported.insert(id(r.pid, r.start)); continue }
            guard r.exit.crashed else { continue }
            // Before the watch began: kept for the resource, never announced. An hour back at most.
            let old = first || r.at < (began ?? now)
            if old && now.timeIntervalSince(r.at) > 3600 { continue }
            guard reported.insert(id(r.pid, r.start)).inserted else { continue }
            let tail = tailLines(r.log, 12)
            found.append((r.root, r.part, .crashed, r.exit.summary, tail, StartDiagnosis.diagnose(tail, root: folder(r.root, r.part)), r.at, old))
        }

        // Parts still listed as running whose process is gone: whoever started them wasn't there to see them end.
        var listed = Set<String>()
        for s in running {
            let k = id(s.pid, s.start)
            listed.insert(k)
            if sources.alive(s) { dead[k] = 0; continue }
            if first { reported.insert(k); continue }
            let n = (dead[k] ?? 0) + 1
            dead[k] = n
            // Three polls: the one that started it gets time to reap it and note how it ended.
            guard n >= 3, reported.insert(k).inserted else { continue }
            let tail = tailLines(s.log, 12)
            found.append((s.root, s.part, .vanished, "Stopped unexpectedly", tail, StartDiagnosis.diagnose(tail, root: folder(s.root, s.part)), now, false))
        }
        dead = dead.filter { listed.contains($0.key) }
        if reported.count > 2000 { reported = reported.intersection(listed) }

        if first { cond.lock(); _since = resumed?.since ?? now; cond.unlock() }
        // Taking over: whatever the first look finds happened before, so it isn't new to any cursor.
        defer { if first && resumed != nil { cond.lock(); floor = seq; cond.unlock() } }
        guard !found.isEmpty else { return }
        cond.lock()
        var fresh: [Problem] = []
        for f in found {
            seq += 1
            let p = Problem(seq: seq, root: f.root, part: f.part, kind: f.kind, at: f.at, summary: f.summary, lines: f.lines, finding: f.finding)
            problems.append(p)
            if !f.quiet { fresh.append(p) }
        }
        if problems.count > 200 { problems.removeFirst(problems.count - 200) }
        let tell = listeners
        cond.broadcast()
        cond.unlock()
        for p in fresh { for l in tell { l(p) } }
    }

    /// The folder a part runs in, for StartDiagnosis to look for lock files.
    private func folder(_ root: String, _ part: String) -> String {
        guard let f = stacks.first(where: { $0.root == root })?.parts.first(where: { $0.name == part })?.folder, !f.isEmpty else { return root }
        return root + "/" + f
    }

    /// Whole lines added to a file since the last look, and the lines that came just before them. A log seen for the
    /// first time (when the watch starts, or a project saved since) is read from its end, so only what follows is new;
    /// one that was missing and then appears (a part's first start), from its beginning. `raw` files (exits.jsonl) are
    /// always read from the beginning the first time.
    private func follow(_ path: String, raw: Bool = false) -> (new: [String], before: [String]) {
        let isExits = path == sources.exits
        let tracked = isExits ? exitsTail : tails[path]
        var t = tracked ?? Tail(id: nil, offset: 0)
        defer { if isExits { exitsTail = t } else { tails[path] = t } }
        guard let st = sources.files.stat(path) else { t = Tail(id: nil, offset: 0); return ([], []) }
        if tracked == nil && !raw { t = Tail(id: st.id, offset: st.size); return ([], []) }
        if t.id != st.id || st.size < t.offset { t = Tail(id: st.id, offset: 0) } // a new file (rotated), or cleared
        guard st.size > t.offset else { return ([], []) }
        let cap: UInt64 = 262_144
        var from = t.offset
        if st.size - from > cap { from = st.size - cap; t.partial = "" }
        guard let d = sources.files.read(path, from, Int(st.size - from)) else { return ([], []) }
        t.offset = from + UInt64(d.count)
        var text = t.partial + String(decoding: d, as: UTF8.self)
        t.partial = ""
        if !text.hasSuffix("\n") {
            if let nl = text.lastIndex(of: "\n") { t.partial = String(text[text.index(after: nl)...]); text = String(text[...nl]) }
            else if text.utf8.count < 8192 { t.partial = text; return ([], t.before) }
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { raw ? String($0) : LogText.clean(LogErrors.strip(String($0))) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let before = t.before
        // A fresh start ("── date · command") begins a new run: nothing before it is context.
        let tailEnd = lines.lastIndex { $0.hasPrefix("── ") }.map { lines[($0 + 1)...] } ?? lines[...]
        t.before = Array((before + tailEnd).suffix(3))
        return (lines, before)
    }

    /// The error lines in new output, each group with three lines before and after, error lines marked with "> ".
    /// Nil when there are none. At most 40 lines.
    static func errors(in lines: [String], before: [String]) -> [String]? {
        let all = before + lines.filter { !$0.hasPrefix("── ") }
        let first = before.count
        let hits = all.indices.filter { $0 >= first && LogErrors.isError(all[$0]) }
        guard !hits.isEmpty else { return nil }
        var keep = Set<Int>()
        for i in hits { for j in max(0, i - 3)...min(all.count - 1, i + 3) { keep.insert(j) } }
        let errorSet = Set(hits)
        var out: [String] = [], last = -1
        for i in keep.sorted() {
            if last >= 0 && i > last + 1 { out.append("…") }
            out.append(errorSet.contains(i) ? "> " + all[i] : all[i])
            last = i
        }
        if out.count > 40 { out = Array(out.prefix(39)) + ["… (more in read_logs)"] }
        return out
    }

    private func tailLines(_ path: String, _ n: Int) -> [String] {
        guard let st = sources.files.stat(path), st.size > 0 else { return [] }
        let from = st.size > 8192 ? st.size - 8192 : 0
        guard let d = sources.files.read(path, from, Int(st.size - from)) else { return [] }
        return Array(String(decoding: d, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { LogText.clean(LogErrors.strip(String($0))).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("── ") }.suffix(n))
    }
}
