import Foundation

/// One plain-language reason the Mac may feel slow.
public struct Finding: Identifiable, Sendable, Equatable {
    public enum Severity: Int, Sendable, Comparable { case info, warning, critical
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue } }
    public let severity: Severity, title: String, text: String
    public var key: ProcKey?
    public var id: String { title }
}

public enum Diagnose {
    public struct Capture: Sendable {
        public var samples: [Snapshot] = []
        public var thermal: ProcessInfo.ThermalState = .nominal
        public var swapStart: UInt64 = 0
        public init() {}
    }

    /// Average CPU and latest memory for each process across the capture.
    struct Usage { let proc: Proc; let cpu: Double }
    static func usage(_ c: Capture) -> [Usage] {
        var sum: [ProcKey: Double] = [:], n: [ProcKey: Int] = [:], last: [ProcKey: Proc] = [:]
        for s in c.samples.dropFirst() { for p in s.procs { if let v = p.cpu { sum[p.key, default: 0] += v; n[p.key, default: 0] += 1 }; last[p.key] = p } }
        let count = Double(max(1, c.samples.count - 1))
        return last.values.map { Usage(proc: $0, cpu: (sum[$0.key] ?? 0) / count) }.sorted { $0.cpu > $1.cpu }
    }

    /// What a busy process usually means, for processes people don't recognise.
    static func explain(_ p: Proc) -> (String, String)? {
        let n = p.name.lowercased(), c = p.command.lowercased()
        if n == "kernel_task" { return ("macOS is holding the CPU back to cool down", "kernel_task uses CPU time on purpose when the Mac is hot, which slows everything else. Check for blocked vents or a very busy process.") }
        if n == "windowserver" { return ("Drawing the screen is expensive", "WindowServer is busy. Many open windows, extra displays, transparency or a page with heavy animation can cause this.") }
        if n.hasPrefix("mds") || n.hasPrefix("mdworker") || n == "corespotlightd" { return ("Spotlight is indexing", "Spotlight is reading files, often after big changes such as installing node_modules. Adding your projects folder to Spotlight's Privacy list stops this.") }
        if n == "backupd" || n.hasPrefix("backupd") { return ("A Time Machine backup is running", "It should calm down when the backup finishes.") }
        if ["sourcekitservice", "sourcekit-lsp", "xcbbuildservice", "swift-frontend", "clang", "ld", "swift-build"].contains(n) { return ("Xcode or Swift is building or indexing", "Compiling and indexing use every core for a while. It eases off when the build ends.") }
        if n.contains("virtualization") || n.hasPrefix("qemu") || n.hasPrefix("com.docker") || n == "vpnkit-bridge" || n.hasPrefix("orbstack") { return ("Containers are busy", "The Docker or OrbStack virtual machine is using the CPU. The Docker screen shows which container.") }
        if n.contains("helper (renderer)") || n.contains("web content") || n.contains("webkit.webcontent") { return ("A browser tab is busy", "A web page is using a lot of CPU. Closing or reloading heavy tabs usually helps.") }
        if ["photoanalysisd", "mediaanalysisd", "photolibraryd"].contains(n) { return ("Photos is analysing your library", "This runs in the background and stops on its own.") }
        if n.hasPrefix("softwareupdate") { return ("macOS is preparing an update", "It eases off when the download finishes.") }
        if ["node", "bun", "deno", "esbuild", "watchman", "fsevents"].contains(n) || c.contains("webpack") || c.contains("vite") || c.contains("next") || c.contains("tsc") {
            return ("A dev server or file watcher is busy", "\(p.label)\(p.project.map { " in \($0)" } ?? "") is using a lot of CPU. Watchers can spin when they watch node_modules or a folder that keeps changing.")
        }
        return nil
    }

    public static func run(_ c: Capture) -> [Finding] {
        guard let last = c.samples.last else { return [] }
        var out: [Finding] = []
        let use = usage(c)
        let avgCPU = c.samples.dropFirst().map(\.system.cpu).reduce(0, +) / Double(max(1, c.samples.count - 1))
        let top = use.prefix(3).filter { $0.cpu >= 15 }
        if avgCPU > 70 {
            out.append(.init(severity: avgCPU > 88 ? .critical : .warning, title: "The CPU is \(Int(avgCPU))% busy",
                             text: top.isEmpty ? "Many small processes add up." : "Most of it: " + top.map { "\($0.proc.label) (\(Int($0.cpu))%)" }.joined(separator: ", ") + ".", key: top.first?.proc.key))
        }
        var explained = Set<String>()
        for u in use.prefix(8) where u.cpu >= 40 {
            if let (t, x) = explain(u.proc), explained.insert(t).inserted { out.append(.init(severity: u.cpu > 90 ? .critical : .warning, title: t, text: x, key: u.proc.key)) }
            else if explain(u.proc) == nil {
                out.append(.init(severity: u.cpu > 90 ? .critical : .warning, title: "\(u.proc.label) is using \(Int(u.cpu))% of a core",
                                 text: (u.proc.project.map { "It belongs to \($0). " } ?? "") + "If you didn't expect it to be busy, inspect or stop it.", key: u.proc.key))
            }
        }
        let s = last.system
        if s.pressure >= 2 {
            let big = last.procs.sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }.prefix(3)
            out.append(.init(severity: s.pressure >= 4 ? .critical : .warning, title: "Memory is running short",
                             text: "macOS is compressing memory and swapping to disk. The largest: " + big.map { "\($0.label) (\(mem($0.memory)))" }.joined(separator: ", ") + ".", key: big.first?.key))
        }
        if s.swapUsed > c.swapStart + (256 << 20), c.swapStart > 0 {
            out.append(.init(severity: .warning, title: "Swap grew during the check", text: "\(mem(s.swapUsed - c.swapStart)) more was written to disk in a few seconds, which makes apps stutter."))
        } else if s.swapUsed > 6 << 30 {
            out.append(.init(severity: .info, title: "\(mem(s.swapUsed)) of swap in use", text: "Memory was short earlier. Restarting a big app or two returns it."))
        }
        switch c.thermal {
        case .serious, .critical: out.append(.init(severity: .critical, title: "The Mac is hot", text: "macOS reports a \(c.thermal == .critical ? "critical" : "serious") thermal state and is slowing the CPU to cool down."))
        case .fair: out.append(.init(severity: .info, title: "The Mac is warm", text: "Performance may drop slightly until it cools."))
        default: break
        }
        if let d = last.procs.max(by: { ($0.diskWrite ?? 0) + ($0.diskRead ?? 0) < ($1.diskWrite ?? 0) + ($1.diskRead ?? 0) }), (d.diskWrite ?? 0) + (d.diskRead ?? 0) > 80e6 {
            out.append(.init(severity: .warning, title: "\(d.label) is using the disk heavily", text: "About \(Int(((d.diskWrite ?? 0) + (d.diskRead ?? 0)) / 1e6)) MB/s. Other apps may wait for the disk.", key: d.key))
        }
        let devs = Dictionary(grouping: last.procs.filter { ["node", "php", "python3", "python", "ruby", "bun"].contains($0.name) && $0.projectRoot != nil }, by: { $0.projectRoot! })
        for (root, g) in devs where g.count >= 12 {
            out.append(.init(severity: .info, title: "\(g.count) \(g[0].name) processes in \((root as NSString).lastPathComponent)",
                             text: "Old dev servers or watchers may have been left behind. The Projects screen can stop them together."))
        }
        if out.isEmpty { out.append(.init(severity: .info, title: "Nothing stands out", text: "CPU, memory, disk and temperature all look normal. If it still feels slow, try again while it is happening.")) }
        return out.sorted { $0.severity > $1.severity }
    }
    static func mem(_ v: UInt64?) -> String { let m = Double(v ?? 0) / 1_048_576; return m >= 1024 ? String(format: "%.1f GB", m / 1024) : "\(Int(m)) MB" }
}

/// Notices processes that stay busy for minutes, or whose memory keeps climbing for half an hour.
public final class Trends: @unchecked Sendable {
    private var busySince: [ProcKey: Date] = [:]
    private var memory: [ProcKey: [(Date, UInt64)]] = [:]
    private var lastPoint: [ProcKey: Date] = [:]
    public var busyMinutes = 5.0, climbMinutes = 30.0
    /// A dev server's memory once it had settled, ten minutes after it started. Kept by the app between launches (see
    /// `settledChanged`), or a server that outlives a restart of Devtop would be measured from its swollen size.
    public var settled: [ProcKey: UInt64] = [:]
    public var settledChanged: (([ProcKey: UInt64]) -> Void)?
    private var largeSince: [ProcKey: Date] = [:]
    /// Grown past this, and to three times its settled size, is worth a word: 4 GB, or less on a Mac with little memory.
    public var largeSize = max(2 << 30, min(4 << 30, ProcessInfo.processInfo.physicalMemory / 6))
    public init() {}

    public func update(_ procs: [Proc], now: Date = Date()) -> [Insight] {
        var out: [Insight] = [], alive = Set<ProcKey>()
        for p in procs {
            alive.insert(p.key)
            if let c = p.cpu, c >= 90 {
                let since = busySince[p.key] ?? now; busySince[p.key] = since
                let m = now.timeIntervalSince(since) / 60
                if m >= busyMinutes {
                    out.append(.init(kind: .runaway, title: "\(p.label) has been busy for \(Int(m)) minutes",
                                     text: "Over 90% of a core without a break\(p.project.map { " in \($0)" } ?? ""). It may be stuck in a loop.", key: p.key))
                }
            } else if (p.cpu ?? 0) < 60 { busySince[p.key] = nil } // brief dips don't reset it
            guard let mem = p.memory else { continue }
            if mem > 100 << 20, now.timeIntervalSince(lastPoint[p.key] ?? .distantPast) >= 60 {
                lastPoint[p.key] = now
                var pts = memory[p.key] ?? []
                pts.append((now, mem))
                pts.removeAll { now.timeIntervalSince($0.0) > climbMinutes * 60 + 90 }
                memory[p.key] = pts
            }
            // Checked every tick so the alert stays up between the once-a-minute points.
            if let pts = memory[p.key], let first = pts.first, now.timeIntervalSince(first.0) >= climbMinutes * 60 - 30,
               Self.climbing(pts.map(\.1) + (pts.last?.1 == mem ? [] : [mem])) {
                out.append(.init(kind: .leak, title: "\(p.label) memory has climbed for \(Int(climbMinutes)) minutes",
                                 text: "From \(Diagnose.mem(first.1)) to \(Diagnose.mem(mem))\(p.project.map { " in \($0)" } ?? ""), and it hasn't dropped back. It may be leaking.", key: p.key))
            } else if let g = grown(p, mem, now) { out.append(g) }
        }
        for k in busySince.keys where !alive.contains(k) { busySince[k] = nil }
        for k in memory.keys where !alive.contains(k) { memory[k] = nil; lastPoint[k] = nil }
        for k in largeSince.keys where !alive.contains(k) { largeSince[k] = nil }
        let kept = settled.filter { alive.contains($0.key) }
        if !procs.isEmpty, kept.count != settled.count { settled = kept; settledChanged?(settled) }
        return out
    }

    /// A project's server that has grown far past the size it settled at, however slowly, and stayed there for five
    /// minutes: half a gigabyte an hour never trips the half-hour climb above, and still fills the Mac in a day.
    private func grown(_ p: Proc, _ mem: UInt64, _ now: Date) -> Insight? {
        guard p.projectRoot != nil, DevServer.matches(p), !DevServer.isService(p), !DevServer.isContainerHost(p) else { return nil }
        let started = Date(timeIntervalSince1970: Double(p.key.start) / 1e6)
        guard let base = settled[p.key] else {
            if now.timeIntervalSince(started) >= 600 { settled[p.key] = mem; settledChanged?(settled) }
            return nil
        }
        guard mem >= largeSize, mem / 3 >= base else { largeSince[p.key] = nil; return nil }
        let since = largeSince[p.key] ?? now; largeSince[p.key] = since
        guard now.timeIntervalSince(since) >= 300 else { return nil }
        // The folder says which part it is: "account in shop", not "node".
        let folder = (p.cwd as NSString).lastPathComponent, inside = p.projectRoot.map { p.cwd.hasPrefix($0 + "/") } ?? false
        let name = inside ? "\(folder)\(p.project.map { " in \($0)" } ?? "")" : p.project ?? p.label
        return .init(kind: .leak, title: "\(name) has grown to \(Diagnose.mem(mem))",
                     text: "It used \(Diagnose.mem(base)) soon after it started. Dev servers can hold on to memory for every page they build; restarting it gives the memory back.",
                     key: p.key, port: p.listeners.first?.port ?? 0)
    }

    /// Up by at least 50% and 200 MB overall, mostly rising, and never falling back much.
    static func climbing(_ v: [UInt64]) -> Bool {
        guard v.count >= 10, let a = v.first, let b = v.last, b > a, b - a >= 200 << 20, Double(b) >= Double(a) * 1.5 else { return false }
        var rises = 0, peak = a
        for (x, y) in zip(v, v.dropFirst()) {
            if y > x { rises += 1 }
            peak = max(peak, y)
            if Double(y) < Double(peak) * 0.9 { return false }
        }
        return Double(rises) >= Double(v.count - 1) * 0.6
    }
}

/// A build, install or test run, timed from its start to when it disappeared.
public struct BuildRun: Sendable, Equatable, Identifiable {
    public let project: String, command: String, started: Date, seconds: Double
    public var id: String { "\(project)|\(command)|\(started.timeIntervalSince1970)" }
    public init(project: String, command: String, started: Date, seconds: Double) { self.project = project; self.command = command; self.started = started; self.seconds = seconds }
}

public final class BuildTracker: @unchecked Sendable {
    private var active: [ProcKey: (project: String, command: String)] = [:]
    private var known: [ProcKey: String?] = [:] // command lines rarely change, so each is classified once
    public init() {}
    private func classify(_ p: Proc) -> String? {
        if let c = known[p.key] { return c }
        let c = Self.command(p); known[p.key] = c; return c
    }

    /// Returns runs that finished since the last call.
    public func update(_ procs: [Proc], now: Date = Date()) -> [BuildRun] {
        let byPid = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<ProcKey>()
        for p in procs {
            guard p.projectRoot != nil, let cmd = classify(p), let root = p.projectRoot else { continue }
            // Count only the outermost build: "npm run build" and the "next build" it starts are one run.
            var up = p.ppid, nested = false, n = 0
            while let a = byPid[up], n < 16 { if classify(a) != nil { nested = true; break }; up = a.ppid; n += 1 }
            if nested { continue }
            seen.insert(p.key)
            if active[p.key] == nil { active[p.key] = (root, cmd) }
        }
        if known.count > procs.count * 2 { let alive = Set(procs.map(\.key)); known = known.filter { alive.contains($0.key) } }
        var done: [BuildRun] = []
        for (k, v) in active where !seen.contains(k) {
            active[k] = nil
            let start = Date(timeIntervalSince1970: Double(k.start) / 1e6)
            let secs = now.timeIntervalSince(start)
            if secs >= 1, secs < 6 * 3600 { done.append(.init(project: v.project, command: v.command, started: start, seconds: secs)) }
        }
        return done
    }

    static let runtimes: Set<String> = ["node", "php", "python", "python3", "ruby", "bun", "deno", "npx", "pnpx", "bunx", "env", "sh", "zsh", "bash"]
    static let packageManagers: Set<String> = ["npm", "pnpm", "yarn", "bun"]
    static let tools: [String: Set<String>] = [
        "next": ["build"], "vite": ["build"], "nuxt": ["build", "generate"], "nuxi": ["build", "generate"], "astro": ["build"], "remix": ["build"],
        "tsc": [""], "webpack": [""], "rollup": [""], "esbuild": [""], "turbo": ["build", "test"],
        "composer": ["install", "update"], "swift": ["build", "test"], "xcodebuild": [""], "cargo": ["build", "test"], "go": ["build", "test"],
        "gradle": ["build", "assemble", "test"], "gradlew": ["build", "assemble", "test"], "mvn": ["package", "install", "test"],
        "pest": [""], "phpunit": [""], "jest": [""], "vitest": ["run"], "pytest": [""], "playwright": ["test"], "docker": ["build"],
    ]

    /// A short, stable name such as "npm run build" or "composer install"; nil for anything that isn't a one-off build, install or test.
    public static func command(_ p: Proc) -> String? {
        var t = p.command.split(separator: " ").map(String.init)
        guard !t.isEmpty else { return nil }
        let lower = p.command.lowercased()
        if ["--watch", " -w", "watch", " dev", "serve", "start", "--ui"].contains(where: lower.contains) { return nil }
        t = t.map { ($0 as NSString).lastPathComponent }
        while let f = t.first, runtimes.contains(f.lowercased()) || f.hasPrefix("-") { t.removeFirst() }
        if let f = t.first, f.hasSuffix(".js") || f.hasSuffix(".cjs") || f.hasSuffix(".mjs") { t[0] = String(f.split(separator: ".").first ?? "") }
        guard let tool = t.first?.lowercased() else { return nil }
        let args = t.dropFirst().filter { !$0.hasPrefix("-") }.map { $0.lowercased() }
        if packageManagers.contains(tool) {
            if args.first == "run", let s = args.dropFirst().first, ["build", "test", "lint", "typecheck"].contains(where: s.hasPrefix) { return "\(tool) run \(s)" }
            if let a = args.first, ["install", "ci", "i", "add", "build", "test"].contains(a) { return "\(tool) \(a == "i" ? "install" : a)" }
            return nil
        }
        if tool == "artisan", args.first == "test" { return "artisan test" }
        if tool == "docker", args.first == "compose", args.dropFirst().first == "build" { return "docker compose build" }
        guard let subs = tools[tool] else { return nil }
        if subs == [""] { return tool }
        guard let a = args.first, subs.contains(a) else { return nil }
        return "\(tool) \(a)"
    }
}

/// Why a build or test took longer than usual, from what else ran at the same time.
public enum SlowBuild {
    /// `others` is each project's or app's average CPU (percent of one core) during the run, as History keeps it.
    /// Nil when nothing else stands out: then the run itself was slower.
    public static func reason(_ r: BuildRun, system: Double?, others: [(name: String, cpu: Double)], runs: [BuildRun]) -> String? {
        let end = r.started.addingTimeInterval(r.seconds)
        let overlap = runs.filter { $0.id != r.id && $0.started < end && $0.started.addingTimeInterval($0.seconds) > r.started }
            .sorted { $0.seconds > $1.seconds }
        var parts: [String] = []
        if let o = overlap.first {
            parts.append("ran alongside \(o.command)\(o.project != r.project ? " in \(name(o.project))" : "")" + (overlap.count > 1 ? " and \(overlap.count - 1) more" : ""))
        }
        // The run's own project is the run itself; anything else using half a core or more was competing with it.
        let busy = others.filter { $0.name != r.project && $0.name != History.system && $0.cpu >= 50 }.prefix(2).map { name($0.name) }
        if !busy.isEmpty {
            let mac = system.map { $0 >= 50 ? " (the Mac at \(Int($0.rounded()))% CPU)" : "" } ?? ""
            parts.append("\(busy.joined(separator: " and ")) \(busy.count == 1 ? "was" : "were") busy\(mac)")
        }
        guard let first = parts.first else { return nil }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: "; ")
    }
    static func name(_ key: String) -> String { key.hasPrefix("app:") ? String(key.dropFirst(4)) : (key as NSString).lastPathComponent }
}
