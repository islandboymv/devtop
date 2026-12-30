import AppKit
import Carbon.HIToolbox
import Engine
import SwiftUI

let supportFolder = Paths.support

/// Trackers fed by every full sample, on the sampler's queue.
final class Watchers: @unchecked Sendable {
    let agents = AgentTracker(file: ProcessInfo.processInfo.environment["DEVTOP_HISTORY"] == nil ? supportFolder + "/agents.json" : nil)
    let trends = Trends(), builds = BuildTracker()
    private var lastSave = Date()
    private var running = 0
    private var sentRecords = false
    init() {
        // "pid:start" → bytes, so growth is still measured from the right size after Devtop restarts.
        guard !Demo.on else { return }
        for (k, v) in UserDefaults.standard.dictionary(forKey: "settledMemory") ?? [:] {
            let p = k.split(separator: ":")
            if p.count == 2, let pid = Int32(p[0]), let start = UInt64(p[1]), let n = v as? NSNumber { trends.settled[ProcKey(pid: pid, start: start)] = n.uint64Value }
        }
        trends.settledChanged = { s in
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: s.map { ("\($0.key.pid):\($0.key.start)", NSNumber(value: $0.value)) }), forKey: "settledMemory")
        }
    }
    struct Result { var leftovers: [Leftover] = []; var insights: [Insight] = []; var records: [AgentRecord]?; var finished: [BuildRun] = []; var sessions: [AgentSession] = [] }

    func update(_ procs: [Proc], history: History?) -> Result {
        var r = Result()
        // Each part runs only while its module is on.
        if Module.agents.isOn {
            r.sessions = AgentSession.all(procs)
            // The first time always: with every running session already on file, nothing "changes" and the saved
            // history never reached the screen.
            if agents.update(r.sessions) || !sentRecords { r.records = agents.records; sentRecords = true }
            r.leftovers = agents.leftovers(procs)
            // A session that ended is on file straight away, for the project's "last used".
            if r.sessions.count < running { lastSave = .distantPast }
            running = r.sessions.count
        }
        if Module.alerts.isOn { r.insights = trends.update(procs) }
        for l in r.leftovers where !l.proc.listeners.isEmpty {
            r.insights.append(Insight(kind: .leftover, title: "\(l.proc.label) was left running",
                                      text: "\(l.reason). It still holds port \(Set(l.proc.listeners.map(\.port)).sorted().map(String.init).joined(separator: ", "))\(l.idleFor().map { " and has been idle for \($0)" } ?? "").", key: l.proc.key))
        }
        if Module.history.isOn {
            r.finished = builds.update(procs)
            for b in r.finished { history?.addBuild(b) }
        }
        if Module.agents.isOn, -lastSave.timeIntervalSinceNow > 60 { lastSave = Date(); agents.save() }
        return r
    }
    func save() { agents.save() }
}

@MainActor final class ExtrasStore: ObservableObject {
    @Published var leftovers: [Leftover] = []
    @Published var records: [AgentRecord] = []
    @Published var builds = 0 // bumps when a build finishes, so History reloads
    /// Per agent: when its current stretch of work began and when it last worked, to tell when it has finished.
    private var bursts: [Int32: (start: Date, last: Date, session: AgentSession)] = [:]
    func apply(_ r: Watchers.Result) {
        watchAgents(r.sessions)
        if r.leftovers != leftovers { leftovers = r.leftovers }
        if let rec = r.records { records = rec }
        if !r.finished.isEmpty { builds += r.finished.count }
    }

    /// An agent has finished when it worked for at least a minute and a half and then stayed quiet for a minute
    /// (or exited). One alert per stretch of work.
    private func watchAgents(_ sessions: [AgentSession]) {
        let now = Date(), live = Set(sessions.map(\.proc.pid))
        for s in sessions {
            if s.working {
                bursts[s.proc.pid] = (bursts[s.proc.pid]?.start ?? now, now, s)
            } else if let b = bursts[s.proc.pid], now.timeIntervalSince(b.last) >= 60 {
                if b.last.timeIntervalSince(b.start) >= 90 { Notifier.agentFinished(b.session, worked: b.last.timeIntervalSince(b.start), exited: false) }
                bursts[s.proc.pid] = nil
            }
        }
        for (pid, b) in bursts where !live.contains(pid) {
            if b.last.timeIntervalSince(b.start) >= 90 { Notifier.agentFinished(b.session, worked: b.last.timeIntervalSince(b.start), exited: true) }
            bursts[pid] = nil
        }
    }
}

// MARK: Stacks

@MainActor final class StackStore: ObservableObject {
    @Published var stacks: [Stack]
    @Published var suggestions: [Stack] = []
    @Published var problems: [String: String] = [:] // "root|part" → why it didn't start
    /// Parts whose port was taken when they were asked to start: "root|part" → the port, to offer Stop That or Use Another.
    @Published var clashes: [String: UInt16] = [:]
    /// Parts that stopped on their own with an error: "root|part" → how, and their last lines.
    @Published var crashes: [String: Crash] = [:]
    struct Crash: Equatable { let exit: StackRunner.Exit, at: Date, tail: [String], log: String }
    let runner: StackRunner
    init() {
        // Tests keep everything next to their own history file.
        if let h = ProcessInfo.processInfo.environment["DEVTOP_HISTORY"] {
            let d = (h as NSString).deletingLastPathComponent
            StackFile.path = d + "/stacks.json"; StackRunner.logs = d + "/logs"
            runner = StackRunner(file: d + "/running.json")
        } else { runner = StackRunner() }
        stacks = StackFile.load(); stacksSeen = StackFile.stamp()
        if Demo.on, Demo.scene == nil { // one crash and one port clash, so both can be seen and captured
            crashes[Demo.ml + "|worker"] = Crash(exit: .init(code: 1, signal: nil), at: Date().addingTimeInterval(-240),
                                                  tail: ["celery worker starting", "redis.exceptions.ConnectionError: Error 61 connecting to localhost:6380. Connection refused."], log: StackRunner.logPath(Demo.ml, "worker"))
            clashes[Demo.admin + "|web"] = 4003
            logErrors[Demo.shop + "|web"] = LogErrors.Found(count: 2, last: "TypeError: Cannot read properties of undefined (reading 'map') at ProductList (app/products/page.tsx:18:22)", at: Date().addingTimeInterval(-50))
            if UserDefaults.standard.bool(forKey: "demoPortMove"), let st = stacks.first(where: { $0.root == Demo.shop }), let p = st.parts.first {
                pendingMove = PendingMove(stack: st, part: p, port: 4005, folder: st.root, changes: Demo.portMove(4000, 4005))
            }
        }
        runner.exited = { [weak self] s, e in
            guard e.crashed else { return }
            let tail = StackRunner.tail(s.log)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.crashed(s, e, tail) } }
        }
    }

    private func crashed(_ s: StackRunner.Started, _ e: StackRunner.Exit, _ tail: [String]) {
        let k = s.root + "|" + s.part
        crashes[k] = Crash(exit: e, at: Date(), tail: tail, log: s.log)
        // Restarted on its own when the stack asks for it, unless the cause needs a fix first.
        if let st = stacks.first(where: { $0.root == s.root }), st.autoRestart == true,
           let p = st.parts.first(where: { $0.name == s.part }) {
            let finding = StartDiagnosis.diagnose(tail, root: s.root + (p.folder.isEmpty ? "" : "/" + p.folder))
            var b = backoff[k] ?? RestartBackoff()
            if finding == nil, let wait = b.next() { // a known cause needs its fix first; restarting would only fail again
                backoff[k] = b
                restarting[k] = Date().addingTimeInterval(wait)
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                    guard let self, self.restarting[k] != nil else { return }
                    self.restarting[k] = nil
                    self.autoRestarts[k, default: 0] += 1
                    let procs = Delegate.current?.model.live.snapshot?.procs ?? []
                    self.start(st, parts: [p], procs: procs)
                }
                return
            }
            backoff[k] = b
        }
        Notifier.crash(project: (s.root as NSString).lastPathComponent, part: s.part, root: s.root, what: e.summary, last: tail.last)
    }
    private var backoff: [String: RestartBackoff] = [:]
    /// Parts waiting to be restarted on their own: "root|part" → when.
    @Published var restarting: [String: Date] = [:]
    /// How many times each part was restarted on its own this session.
    @Published var autoRestarts: [String: Int] = [:]
    func setAutoRestart(_ root: String, _ on: Bool) {
        guard var st = stacks.first(where: { $0.root == root }) else { return }
        st.autoRestart = on ? true : nil
        save(st)
    }
    /// Restarts a part when its code changes, or stops doing so. A Laravel queue worker switches to queue:work
    /// (one boot, faster than queue:listen) while it's watched, and back to queue:listen when it isn't.
    func setWatch(_ root: String, _ part: String, _ on: Bool, model: Model) {
        guard var st = stacks.first(where: { $0.root == root }), let i = st.parts.firstIndex(where: { $0.name == part }) else { return }
        let was = st.parts[i]
        st.parts[i].watch = on ? true : nil
        st.parts[i].command = LaravelJobs.watched(was.command, on)
        save(st)
        syncWatchers()
        if st.parts[i].command != was.command, case .ours = state(was, root, procs: model.live.snapshot?.procs ?? []) {
            relaunch(st, st.parts[i], model: model)
        }
    }
    /// One watcher per part set to restart when its code changes, as "root|part".
    private var watchers: [String: CodeWatch] = [:]
    /// How many times each part was restarted for a code change this session, and the files that last did it.
    @Published var codeRestarts: [String: (count: Int, files: [String])] = [:]
    /// Starts and stops watchers to match the saved parts. Cheap when nothing changed, so it runs on every tick.
    func syncWatchers() {
        var want: [String: (path: String, ignore: [String])] = [:]
        if !Demo.on {
            for st in stacks {
                for p in st.parts where p.watch == true {
                    let dir = p.folder.isEmpty ? st.root : st.root + "/" + p.folder
                    want[st.root + "|" + p.name] = (dir, p.watchIgnore ?? [])
                }
            }
        }
        for (k, watch) in watchers where want[k]?.path != watch.path || want[k]?.ignore != watch.watchIgnore { watchers[k] = nil }
        for (k, config) in want where watchers[k] == nil {
            watchers[k] = CodeWatch(path: config.path, watchIgnore: config.ignore) { [weak self] files in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.codeChanged(k, files) } }
            }
        }
    }
    private func codeChanged(_ k: String, _ files: [String]) {
        guard let model = Delegate.current?.model,
              let st = stacks.first(where: { k.hasPrefix($0.root + "|") }), let p = st.parts.first(where: { st.root + "|" + $0.name == k }), p.watch == true,
              restarting[k] == nil else { return }
        // Only a part Devtop started and that is running: a stopped one picks up the code when it's started.
        guard case .ours = state(p, st.root, procs: model.live.snapshot?.procs ?? []) else { return }
        codeRestarts[k] = ((codeRestarts[k]?.count ?? 0) + 1, Array(files.prefix(3)))
        relaunch(st, p, model: model)
    }
    /// Starts a crashed or stopped part again.
    /// A part Devtop didn't start (devtopd at login) went away: shown and alerted like a crash, with what its log last said.
    func lost(_ stack: Stack, _ part: StackPart, label: String) {
        let k = stack.root + "|" + part.name, log = StackRunner.logPath(stack.root, part.name)
        let tail = StackRunner.tail(log)
        crashes[k] = Crash(exit: .init(code: nil, signal: nil), at: Date(), tail: tail, log: log)
        Notifier.crash(project: stack.name, part: part.name, root: stack.root, what: "\(label) stopped unexpectedly", last: tail.last)
    }

    /// Stops a running part, waits for it to go, and starts it again: so it picks up a change in how it starts.
    func relaunch(_ stack: Stack, _ part: StackPart, model: Model) {
        let procs = model.live.snapshot?.procs ?? []
        guard case .ours(let s) = state(part, stack.root, procs: procs) else {
            if case .stopped = state(part, stack.root, procs: procs) { start(stack, parts: [part], procs: procs) } else { stop(stack, parts: [part], model: model) }
            return
        }
        stop(stack, parts: [part], model: model)
        restarting[stack.root + "|" + part.name] = Date()
        Task {
            for _ in 0..<40 where Stop.alive(s.key) { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .milliseconds(300)) // the port is let go a moment after the process
            restarting[stack.root + "|" + part.name] = nil
            start(stack, parts: [part], procs: model.live.snapshot?.procs ?? [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.tick(full: true) }
        }
    }
    /// Parts whose PHP is getting Xdebug built for it, as "root|part".
    @Published var installingXdebug: Set<String> = []
    /// Turns Xdebug on or off for a PHP part and restarts it. Says so when its PHP has no Xdebug to turn on.
    func setXdebug(_ on: Bool, _ stack: Stack, _ part: StackPart, model: Model) {
        let k = stack.root + "|" + part.name
        PHPDev.setXdebug(on, root: stack.root, part: part.name)
        guard on, !Demo.on else { relaunch(stack, part, model: model); return }
        let root = stack.root
        Task {
            var st = await Task.detached { PHPDev.xdebug(root: root, path: AgentCLI.loginPath) }.value
            if case .installable(let v, let pecl) = st {
                // Homebrew's PHP: build Xdebug once with its pecl, without switching it on in php.ini.
                let a = NSAlert(); a.messageText = "Install Xdebug for PHP \(v)?"
                a.informativeText = "Homebrew's PHP doesn't include it. Devtop builds it with pecl (about a minute) and leaves php.ini as it is, so Xdebug stays off everywhere except parts you start with it."
                a.addButton(withTitle: "Install"); a.addButton(withTitle: "Cancel")
                guard model.ask(a) else { PHPDev.setXdebug(false, root: root, part: part.name); return }
                installingXdebug.insert(k); problems[k] = nil
                let r = await Task.detached { PHPDev.installXdebug(pecl: pecl) }.value
                installingXdebug.remove(k)
                switch r {
                case .success(let so): st = .available(v, so: so)
                case .failure(let e):
                    PHPDev.setXdebug(false, root: root, part: part.name)
                    problems[k] = "Xdebug couldn't be installed for PHP \(v): \(e.message)"
                    return
                }
            }
            PHPDev.setXdebugFile(nil, root: root, part: part.name)
            if case .available(_, let so) = st { PHPDev.setXdebugFile(so, root: root, part: part.name) }
            if case .missing(let v) = st {
                PHPDev.setXdebug(false, root: root, part: part.name)
                problems[k] = Brew.installed
                    ? "PHP \(v) here has no Xdebug. Install it with “pecl install xdebug”, then try again."
                    : "PHP \(v) here has no Xdebug, and nothing on this Mac can build it. Herd's PHP includes it; with Homebrew's PHP, Devtop builds it for you."
                return
            }
            if case .noPHP = st { PHPDev.setXdebug(false, root: root, part: part.name); problems[k] = "Couldn't run PHP in this project to check for Xdebug."; return }
            problems[k] = nil
            relaunch(stack, part, model: model)
        }
    }

    func restart(root: String, part: String, procs: [Proc]) {
        guard let st = stacks.first(where: { $0.root == root }), let p = st.parts.first(where: { $0.name == part }) else { return }
        start(st, parts: [p], procs: procs)
    }
    /// The saved part a process serves, by the ports it listens on.
    func part(of key: ProcKey, procs: [Proc]) -> (stack: Stack, part: StackPart)? {
        guard let proc = procs.first(where: { $0.key == key }) else { return nil }
        let ports = Set(proc.listeners.map(\.port))
        for st in stacks where proc.projectRoot == st.root || proc.cwd == st.root || proc.cwd.hasPrefix(st.root + "/") {
            if let p = st.parts.first(where: { $0.port.map(ports.contains) ?? false }) { return (st, p) }
        }
        return nil
    }
    /// Stops a running part and starts it again once it has really gone; leaves it alone if it doesn't go.
    func restartRunning(_ stack: Stack, _ part: StackPart, model: Model) {
        stop(stack, parts: [part], model: model)
        Task {
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(500))
                let procs = model.live.snapshot?.procs ?? []
                if case .stopped = state(part, stack.root, procs: procs), !(part.port.map { Health.connects($0, timeout: 0.2) } ?? false) {
                    start(stack, parts: [part], procs: procs); return
                }
            }
        }
    }
    /// A port move waiting for the user to look at the file edits it needs.
    struct PendingMove: Identifiable { let stack: Stack, part: StackPart, port: UInt16, folder: String, changes: [PortMove.Change]; var id: String { stack.root + "|" + part.name } }
    @Published var pendingMove: PendingMove?

    /// Moves a part to the next free port and starts it there. When the project's .env or dev scripts name the old
    /// port, those edits are shown first (pendingMove) and made only once confirmed.
    func useAnotherPort(_ stack: Stack, _ part: StackPart, taken: Set<UInt16>, registry: PortRegistry?) {
        guard let old = part.port, registry?.locked.contains(old) != true else { return }
        // Ports in the registry and ports other saved projects start on are left for them.
        let reserved = Set(registry?.entries.keys.map { $0 } ?? []).union(SavedPorts.others(stacks, besides: stack.root))
        guard let new = (old + 1...min(UInt16.max - 1, old + 200)).first(where: { !taken.contains($0) && !reserved.contains($0) && !Self.unsafe.contains($0) && !DevtopPorts.own.contains($0) }) else { return }
        let folder = part.folder.isEmpty ? stack.root : stack.root + "/" + part.folder
        let changes = Demo.on ? Demo.portMove(old, new) : PortMove.plan(folder: folder, from: old, to: new)
        if !changes.isEmpty { pendingMove = PendingMove(stack: stack, part: part, port: new, folder: folder, changes: changes); return }
        move(stack, part, to: new)
    }
    /// Makes the confirmed edits, then moves and starts the part.
    func confirm(_ m: PendingMove, edits: [PortMove.Change]) throws {
        pendingMove = nil
        if !Demo.on { try PortMove.apply(edits, folder: m.folder) }
        move(m.stack, m.part, to: m.port)
    }
    private func move(_ stack: Stack, _ part: StackPart, to new: UInt16) {
        var st = stack
        guard let i = st.parts.firstIndex(where: { $0.name == part.name }) else { return }
        st.parts[i] = part.moved(to: new)
        save(st)
        clashes[stack.root + "|" + part.name] = nil
        start(st, parts: [st.parts[i]], procs: [])
    }
    /// Ports browsers refuse or macOS owns.
    private static let unsafe: Set<UInt16> = [5000, 7000, 6000, 6665, 6666, 6667, 6668, 6669, 10080]

    /// Called after a stack is saved for the first time (the model gives it the domains its .devtop.yaml names).
    var added: (Stack, ProjectConfig) -> Void = { _, _ in }

    func save(_ s: Stack) {
        var s = s
        let isNew = !stacks.contains { $0.root == s.root }
        let config = isNew ? ProjectConfig.load(s.root) : nil
        if let c = config, s.autoStart == nil, c.autoStart == true { s.autoStart = true }
        defer { if let config { added(s, config) } }
        // Saved into the list as it is on disk, so a project added meanwhile by `devtop mcp` or the command line stays.
        let saved = StackFile.update { all in
            if let i = all.firstIndex(where: { $0.root == s.root }) { all[i] = s } else { all.append(s) }
        }
        stacks = saved.sorted { $0.name.lowercased() < $1.name.lowercased() }
        stacksSeen = StackFile.stamp()
        suggestions.removeAll { $0.root == s.root }
    }
    func remove(_ s: Stack) {
        stacks = StackFile.update { $0.removeAll { $0.root == s.root } }.sorted { $0.name.lowercased() < $1.name.lowercased() }
        stacksSeen = StackFile.stamp()
    }

    /// When the saved list was last read or written here.
    private var stacksSeen: StackFile.Stamp?
    /// Picks up projects added, changed or removed outside the window (`devtop mcp`, the command line, a hand edit).
    /// New ones get what their .devtop.yaml names, as if they had been added here.
    func reloadIfChanged() {
        let m = StackFile.stamp()
        guard m != stacksSeen else { return }
        stacksSeen = m
        let disk = StackFile.load().sorted { $0.name.lowercased() < $1.name.lowercased() }
        guard disk != stacks else { return }
        let known = Set(stacks.map(\.root))
        stacks = disk
        suggestions.removeAll { s in disk.contains { $0.root == s.root } }
        for s in disk where !known.contains(s.root) { if let c = ProjectConfig.load(s.root) { added(s, c) } }
    }

    /// Projects in the dev folder that have something to run, and no saved stack yet.
    /// `running` adds projects found from what is running, wherever they live (a monorepo app two folders down).
    private var suggestRead = Date.distantPast, suggestFor: Set<String> = []
    func suggest(scope: String?, registry: PortRegistry?, taken: Set<UInt16> = [], running: [String: [UInt16]] = [:]) {
        if Demo.on { suggestions = Demo.scene == nil ? Demo.suggestions : []; return } // never scan real folders in demo mode
        guard let scope else { return }
        let saved = Set(stacks.map(\.root))
        // Reading every folder takes a while, and new projects are rare: not again for each visit to Projects.
        guard -suggestRead.timeIntervalSinceNow > 60 || suggestFor != saved else { return }
        suggestRead = Date(); suggestFor = saved
        Task.detached {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: scope)) ?? []).filter { !$0.hasPrefix(".") }.sorted { $0.lowercased() < $1.lowercased() }
            // Each suggestion gets ports of its own, different from every other suggestion's.
            var used = taken
            var roots = names.map { scope + "/" + $0 }
            for r in running.keys.sorted() where !roots.contains(r) { roots.append(r) }
            let found = roots.filter { !saved.contains($0) }.compactMap { root -> Stack? in
                // A folder that holds a saved project: that project is already there, so only the rest is suggested.
                let inside = saved.filter { $0.hasPrefix(root + "/") }.map { String($0.dropFirst(root.count + 1)) }
                let p = StackSuggest.parts(root: root, registry: registry, taken: used, own: running[root] ?? [])
                    .filter { part in !inside.contains { part.folder == $0 || part.folder.hasPrefix($0 + "/") } }
                used.formUnion(p.compactMap(\.port))
                return p.isEmpty ? nil : Stack(root: root, parts: p)
            }
            await MainActor.run { if found != self.suggestions { self.suggestions = found } }
        }
    }

    // MARK: Errors in logs

    /// New errors in each part's output since it started or was last looked at: "root|part" → how many and the last.
    @Published var logErrors: [String: LogErrors.Found] = [:]
    private let errorWatch = LogErrors.Watcher()
    private var scanned = Date.distantPast, scanning = false
    /// Errors for a whole project, every part together.
    func errors(_ root: String) -> LogErrors.Found? {
        let list = logErrors.filter { $0.key.hasPrefix(root + "|") }.values
        guard let latest = list.max(by: { $0.at < $1.at }) else { return nil }
        return LogErrors.Found(count: list.reduce(0) { $0 + $1.count }, last: latest.last, at: latest.at)
    }
    func clearErrors(_ root: String) { for k in logErrors.keys where k.hasPrefix(root + "|") { logErrors[k] = nil } }
    /// Every five seconds: the output of each running part Devtop started, and a Laravel app's own log.
    func scanLogs() {
        guard !Demo.on, !scanning, -scanned.timeIntervalSinceNow >= 5 else { return }
        scanned = Date(); scanning = true
        var files = runner.running.map { ($0.root + "|" + $0.part, $0.log) }
        for st in stacks { let l = st.root + "/storage/logs/laravel.log"; if FileManager.default.fileExists(atPath: l) { files.append((st.root + "|laravel.log", l)) } }
        let watch = errorWatch
        Task.detached {
            let found = files.map { ($0.0, watch.new(in: $0.1)) }.filter { !$0.1.isEmpty }
            await MainActor.run {
                for (k, lines) in found {
                    let n = (self.logErrors[k]?.count ?? 0) + lines.count
                    self.logErrors[k] = LogErrors.Found(count: n, last: String(lines.last!.prefix(300)), at: Date())
                    if self.logErrors[k]!.count == lines.count { Notifier.firstError(k, line: lines.last!) }
                }
                self.scanning = false
            }
        }
    }

    // MARK: Pick up where you left off

    /// What was running when Devtop last looked ("root|part"), saved every half minute and on quit. Read once at
    /// launch, so after a restart Devtop can offer to start the same parts again.
    let lastSession: [String] = UserDefaults.standard.stringArray(forKey: "lastSession") ?? []
    @Published var resumeDismissed = false
    private var remembered = Date.distantPast
    /// Only once something has been seen running in this session does it replace the saved list, so opening Devtop
    /// after a restart (with nothing running yet) doesn't erase what to offer.
    private var seenRunning = false
    func remember(_ procs: [Proc], now: Bool = false) {
        guard !Demo.on, now || -remembered.timeIntervalSinceNow >= 30 else { return }
        remembered = Date()
        var up: [String] = []
        for st in stacks { for p in st.parts { if case .stopped = state(p, st.root, procs: procs) {} else if case .blocked = state(p, st.root, procs: procs) {} else { up.append(st.root + "|" + p.name) } } }
        if !up.isEmpty { seenRunning = true }
        if seenRunning { UserDefaults.standard.set(up, forKey: "lastSession") }
    }
    /// Parts from last time that aren't running now, grouped by stack.
    func resumable(_ procs: [Proc]) -> [(Stack, [StackPart])] {
        let wanted = Demo.scene == .running ? [] : Demo.scene == .ready ? stacks.flatMap { s in s.parts.map { s.root + "|" + $0.name } } : Demo.on ? [Demo.shop + "|search", Demo.api + "|queue", Demo.ml + "|worker"] : lastSession
        guard !wanted.isEmpty, !resumeDismissed else { return [] }
        return stacks.compactMap { st in
            let parts = st.parts.filter { p in
                guard wanted.contains(st.root + "|" + p.name) else { return false }
                if Demo.on { return true }
                if case .stopped = state(p, st.root, procs: procs) { return true }
                return false
            }
            return parts.isEmpty ? nil : (st, parts)
        }
    }

    /// Whether any part runs, started here or elsewhere; nil when the project isn't saved.
    func isUp(_ root: String, procs: [Proc]) -> Bool? {
        guard let s = stacks.first(where: { $0.root == root }) else { return nil }
        return s.parts.contains { p in switch state(p, root, procs: procs) { case .ours, .elsewhere: true; default: false } }
    }
    enum State { case stopped, ours(StackRunner.Started), elsewhere(Proc), blocked(Proc) }
    func state(_ part: StackPart, _ root: String, procs: [Proc]) -> State {
        if let s = runner.started(root, part.name) { return .ours(s) }
        guard let port = part.port, let p = procs.first(where: { $0.listeners.contains { $0.port == port } }) else { return .stopped }
        return p.projectRoot == root || (p.projectRoot.map { $0.hasPrefix(root + "/") } ?? false) ? .elsewhere(p) : .blocked(p)
    }

    /// While a whole stack waits for what it needs: "Starting PostgreSQL…", by project root.
    @Published var preparing: [String: String] = [:]
    /// Why a whole stack couldn't start, by project root ("Docker Desktop is paused").
    @Published var blocked: [String: String] = [:]
    /// Set by the model: whether Docker Desktop is paused.
    var dockerPaused: () -> Bool = { false }

    /// Starts a stack. Started whole, it first starts the database servers its .env files name (Devtop's own, DBngin or Homebrew),
    /// and doesn't start containers while Docker Desktop is paused.
    func start(_ stack: Stack, parts: [StackPart]? = nil, procs: [Proc]) {
        guard parts == nil, !Demo.on else { startParts(stack, parts: parts, procs: procs); return }
        guard preparing[stack.root] == nil else { return }
        let root = stack.root
        blocked[root] = nil
        if dockerPaused(), stack.parts.contains(where: { $0.command.hasPrefix("docker") }) {
            blocked[root] = "Docker Desktop is paused. Resume it from its menu, then start \(stack.name) again."
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Docker.app"))
            return
        }
        preparing[root] = "Checking its databases…"
        Task {
            let needed = await Task.detached { () -> [DBServer] in
                let dbs = ProjectDB.read(root)
                guard !dbs.isEmpty else { return [] }
                let servers = DBControl.all(procs: procs).databases
                return StartNeeds.servers(dbs, servers, listening: ProjectService.listening)
            }.value
            for s in needed {
                preparing[root] = "Starting \(s.type)…"
                let err = await Task.detached { DBControl.start(s) }.value
                if let err { blocked[root] = "\(s.type) on port \(s.port) didn't start: \(err)" }
            }
            if !needed.isEmpty { try? await Task.sleep(for: .seconds(2)) } // a moment to accept connections
            preparing[root] = nil
            startParts(stack, parts: nil, procs: procs)
        }
    }

    /// Whether something accepts connections on this port on 127.0.0.1 or [::1].
    nonisolated static func answers(_ port: UInt16) -> Bool {
        SystemLookup.connects(host: "127.0.0.1", port: port, timeout: 0.3) || SystemLookup.connects(host: "::1", port: port, timeout: 0.3)
    }

    /// Who listens on a port, as a message says it: "next dev in shop-web".
    private static func holder(of port: UInt16, _ procs: [Proc]) -> String {
        procs.first { $0.listeners.contains { $0.port == port } }.map { "\($0.label)\($0.project.map { " in \($0)" } ?? "")" } ?? "another process"
    }

    /// Parts waiting for what they start after: "root|part" → "Waiting for logto…".
    @Published var waiting: [String: String] = [:]

    private func startParts(_ stack: Stack, parts: [StackPart]?, procs: [Proc], tries: Int = 0, ordered: Bool = false) {
        if Demo.on { for p in parts ?? stack.parts { problems[stack.root + "|" + p.name] = "Demo mode: nothing is started." }; return }
        let chosen = parts ?? stack.parts
        if !ordered, tries == 0 {
            // Parts of other saved projects named in `after` start first (or are waited for when they are starting).
            let order = StartOrder.plan(chosen, of: stack, stacks: stacks)
            if order.steps.count > 1 || order.nodes.count > chosen.count || chosen.contains(where: { !($0.waitFor ?? []).isEmpty }) {
                for u in order.unresolved { StackRunner.note(u.text + ".", root: u.node.root, part: u.node.part.name) }
                startInOrder(stack, order, procs: procs); return
            }
        }
        var later: [StackPart] = []
        for part in parts ?? stack.parts {
            let k = stack.root + "|" + part.name
            var st = state(part, stack.root, procs: procs)
            switch st {
            case .ours(let s) where runner.isStopping(s):
                // Stopped a moment ago (a restart): start it once the old process has exited.
                if tries < 40 { later.append(part) }
                continue
            case .elsewhere, .blocked:
                // The snapshot can be a moment old: a server that has just stopped still shows on its port.
                if let port = part.port, !Self.answers(port) { st = .stopped }
            default: break
            }
            // Another program holds its port: said at once, not passed over.
            if case .blocked = st, let port = part.port {
                problems[k] = "Port \(port) is already used by \(Self.holder(of: port, procs))."; clashes[k] = port
                continue
            }
            if case .stopped = st {} else { continue }
            crashes[k] = nil; clashes[k] = nil; logErrors[k] = nil; restarting[k] = nil
            Notifier.askOnce() // crash alerts need permission, asked the first time something is started
            do {
                _ = try runner.start(part, in: stack.root) { port in
                    // Asked of the port itself: the snapshot can be seconds old (longer while the window is closed),
                    // and still show a server that has just stopped.
                    guard Self.answers(port) else { return nil }
                    return Self.holder(of: port, procs)
                }
                problems[k] = nil
            } catch StackRunner.Failure.portTaken(let p, let o) { problems[k] = "Port \(p) is already used by \(o)."; clashes[k] = p }
            catch StackRunner.Failure.missingFolder(let f) { problems[k] = "The folder \(f) doesn't exist." }
            catch { problems[k] = "It couldn't be started." }
        }
        if !later.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.startParts(stack, parts: later, procs: [], tries: tries + 1, ordered: true) }
        }
        objectWillChange.send()
    }

    /// Starts parts after the parts they name in `after` are ready (their port answers, or their health path), and
    /// after their `waitFor` ports answer: each waits up to a minute, then starts anyway with a note in its log.
    private func startInOrder(_ stack: Stack, _ order: StartOrder.Ordered, procs: [Proc]) {
        Task { @MainActor in
            for step in order.steps {
                let begun = Date()
                for n in step {
                    let k = n.key
                    // A part of another project starts as part of that project (its folder, its log).
                    let home = n.root == stack.root ? stack : (stacks.first { $0.root == n.root } ?? Stack(root: n.root, parts: [n.part]))
                    // A part that couldn't be started isn't waited for.
                    let wanted = (order.waits[k] ?? []).filter { problems[$0.key] == nil }
                    let ports = n.part.waitFor ?? []
                    var note: String?
                    if !wanted.isEmpty || !ports.isEmpty {
                        waiting[k] = "Waiting for " + (wanted.map { $0.root == n.root ? $0.part.name : $0.label } + ports.map { ":\($0)" }).joined(separator: ", ") + "…"
                        let left = max(0, StartOrder.timeout - Date().timeIntervalSince(begun))
                        let ready = await Task.detached { StartOrder.wait(timeout: left) { wanted.allSatisfy { StartOrder.isReady($0.part) } && StartOrder.open(ports) } }.value
                        // Stopped while it waited: it stays stopped.
                        if waiting[k] == nil || (stoppedHere[k].map { $0 > begun } ?? false) { waiting[k] = nil; continue }
                        waiting[k] = nil
                        if !ready { note = StartOrder.waitedNote(n, wanted: wanted) }
                    }
                    // Already running (another project's part someone started): left as it is, and waited for.
                    startParts(home, parts: [n.part], procs: Delegate.current?.model.live.snapshot?.procs ?? procs, ordered: true)
                    if let note { StackRunner.note(note, root: n.root, part: n.part.name) }
                }
            }
        }
    }

    /// Stops what this app started; asks before stopping a part that something else started.
    /// Parts stopped from Devtop recently, so their going away isn't taken for a crash.
    var stoppedHere: [String: Date] = [:]
    func stop(_ stack: Stack, parts: [StackPart]? = nil, model: Model) {
        var others: [Proc] = []
        for part in parts ?? stack.parts {
            stoppedHere[stack.root + "|" + part.name] = Date()
            restarting[stack.root + "|" + part.name] = nil
            waiting[stack.root + "|" + part.name] = nil
            switch state(part, stack.root, procs: model.live.snapshot?.procs ?? []) {
            case .ours(let s):
                runner.stop(s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [runner] in if Stop.alive(s.key) { runner.stop(s, force: true) } }
            case .elsewhere(let p): others.append(p)
            default: break
            }
        }
        // Stopping the whole project ends everything Devtop started for it, even a part since removed or renamed.
        if parts == nil {
            for s in runner.running where s.root == stack.root && !stack.parts.contains(where: { $0.name == s.part }) {
                _ = runner.stop(s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [runner] in if Stop.alive(s.key) { _ = runner.stop(s, force: true) } }
            }
        }
        if !others.isEmpty {
            let procs = others.flatMap { ProcTree.subtree(of: $0.key, in: model.live.snapshot?.procs ?? []) }
            model.stop(procs.isEmpty ? others : procs, what: stack.name, force: false, note: "These were started outside Devtop.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.objectWillChange.send(); model.tick(full: true) }
    }
}

// MARK: Logs

struct LogRequest: Identifiable {
    let id = UUID()
    let title: String, sources: [LogSource]
    /// The project, so file:line references in the output can be found and opened.
    var root: String? = nil, folders: [String] = []
    /// Opens on every source together rather than the first.
    var merged = false
}

// MARK: Response checks

/// Times one request to each watched server every 30 seconds. Only servers the person chose are checked.
@MainActor final class CheckStore: ObservableObject {
    @AppStorage("watched") private var stored = ""
    @Published var last: [String: String] = [:]
    var watched: [String] { stored.split(separator: "\n").map(String.init) }
    private var timer: Timer?
    weak var model: Model?

    func isWatched(_ port: UInt16) -> Bool { watched.contains("port:\(port)") }
    func toggle(_ port: UInt16) {
        var w = watched, t = "port:\(port)"
        if let i = w.firstIndex(of: t) { w.remove(at: i) } else { w.append(t) }
        stored = w.joined(separator: "\n")
        schedule()
        if w.contains(t) { run([t]) }
    }
    func schedule() {
        timer?.invalidate(); timer = nil
        guard !watched.isEmpty, Module.history.isOn else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.run(self?.watched ?? []) } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func run(_ targets: [String]) {
        if Demo.on { for t in targets { last[t] = "200 · \(30 + abs(t.hashValue % 40)) ms" }; return }
        let history = model?.history
        for t in targets {
            guard let port = UInt16(t.dropFirst(5)), let url = URL(string: "http://localhost:\(port)/") else { continue }
            Task {
                let r = await Self.time(url)
                history?.addCheck(t, ms: r.ms, status: r.status)
                last[t] = r.status == 0 ? (r.ms == nil ? "timed out" : "no response") : "\(r.status) · \(Int(r.ms ?? 0)) ms"
            }
        }
    }
    nonisolated static func time(_ u: URL) async -> (ms: Double?, status: Int) {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 10
        let s = URLSession(configuration: c), t = Date()
        defer { s.finishTasksAndInvalidate() }
        do {
            let (_, r) = try await s.data(from: u)
            return (-t.timeIntervalSinceNow * 1000, (r as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let e as URLError { return (e.code == .timedOut ? nil : -t.timeIntervalSinceNow * 1000, 0) }
        catch { return (nil, 0) }
    }
}

// MARK: Sharing

/// Local servers shared on a public address. They stop when Devtop quits, so nothing stays open by accident.
@MainActor final class ShareStore: ObservableObject {
    /// `pending` is the address Cloudflare gave while its name is still being published; `url` is set once it resolves.
    struct Share: Identifiable {
        let id = UUID(), port: UInt16, started = Date()
        let tunnel: PublicTunnel; var url: URL?; var problem: String?; var pending: URL? = nil; var ngrok = false; var recorded: String? = nil
        /// Between the tunnel and the server: password, visitor count, one request per connection.
        var gate: LinkGate? = nil
        var ends: Date? = nil
    }
    /// The proxy port and domain to send a server's public traffic through, so it's recorded; set by the model.
    var captureRoute: (UInt16) -> (UInt16, String)? = { _ in nil }
    /// Temporary links, oldest first. A server can have several: one with a password for a client, one for webhooks.
    @Published private(set) var shares: [Share] = []
    func shares(on port: UInt16) -> [Share] { shares.filter { $0.port == port } }
    /// The address to hand out for a server, when one is open.
    func url(on port: UInt16) -> URL? { shares(on: port).lazy.compactMap(\.url).first }
    private func change(_ id: UUID, _ f: (inout Share) -> Void) { if let i = shares.firstIndex(where: { $0.id == id }) { f(&shares[i]) } }
    @Published var installing = false
    @Published var installProblem: String?
    var available: Bool { Demo.on || QuickTunnel.binary != nil }
    var ngrokAvailable: Bool { Demo.on || NgrokTunnel.binary != nil }
    @Published private(set) var ngrokSignedIn = Demo.on || NgrokTunnel.signedIn

    func share(_ port: UInt16, host: String? = nil, ngrok: Bool = false, password: String? = nil, hours: Int? = nil, unpublished: Bool = false) {
        if Demo.on {
            if unpublished { shares.append(Share(port: port, tunnel: QuickTunnel(port: port), problem: Self.unpublished)); return }
            shares.append(Share(port: port, tunnel: QuickTunnel(port: port), url: URL(string: ngrok ? "https://7f3a-203-0-113-9.ngrok-free.app" : shares(on: port).isEmpty ? "https://quiet-harbor-maple-17.trycloudflare.com" : "https://amber-field-north-\(20 + shares.count).trycloudflare.com"), ngrok: ngrok,
                                 gate: LinkGate(target: port, hostHeader: nil, password: password), ends: hours.map { Date().addingTimeInterval(Double($0) * 3600) }))
            return
        }
        let capture = host == nil ? captureRoute(port) : nil
        var to = capture?.0 ?? port, header = capture?.1 ?? host
        // Through the gate: the tunnel reaches the gate, the gate reaches the server (or Devtop's proxy).
        let gate = LinkGate(target: to, hostHeader: header, password: password)
        if let p = try? gate.start() { to = p; header = nil }
        let t: PublicTunnel = ngrok ? NgrokTunnel(port: to, host: header) : QuickTunnel(port: to, host: header)
        let ends = hours.map { Date().addingTimeInterval(Double($0) * 3600) }
        let share = Share(port: port, tunnel: t, ngrok: ngrok, recorded: capture?.1, gate: gate.port == 0 ? nil : gate, ends: ends), id = share.id
        shares.append(share)
        if let ends {
            DispatchQueue.main.asyncAfter(deadline: .now() + ends.timeIntervalSinceNow) { [weak self] in self?.stop(id) }
        }
        t.ready = { [weak self] url, problem in
            guard let url else { self?.change(id) { $0.problem = problem }; return }
            self?.change(id) { $0.pending = url }
            // Cloudflare takes up to a minute to publish a new name. Showing it sooner sends people to "server not
            // found", and the Mac then remembers that miss, so wait until the link answers.
            Task { [weak self] in
                let ok = await QuickTunnel.waitUntilReachable(url)
                guard let self, self.shares.contains(where: { $0.id == id }) else { return }
                self.change(id) { $0.pending = nil; if ok { $0.url = url } else { $0.problem = Self.unpublished } }
                if ok { Format.copy(url.absoluteString) } // ready to paste
                else { t.stop(); gate.stop() } // nobody can reach it: don't leave it running
            }
        }
        t.ended = { [weak self] in if self?.shares.contains(where: { $0.id == id && $0.url != nil }) == true { self?.stop(id) } }
        do { try t.start() } catch { change(id) { $0.problem = error.localizedDescription } }
    }
    /// Cloudflare gave an address but never put it in its DNS: nothing on this Mac can fix that.
    static let unpublished = "Cloudflare gave an address but didn't publish it, so nobody can open it. That's on Cloudflare's side: try again later, or use ngrok or a permanent link."
    func stop(_ id: UUID) {
        guard let i = shares.firstIndex(where: { $0.id == id }) else { return }
        let s = shares.remove(at: i)
        s.tunnel.stop(); s.gate?.stop()
    }
    /// The same link again, with a new address.
    func retry(_ id: UUID) {
        guard let s = shares.first(where: { $0.id == id }) else { return }
        stop(id)
        share(s.port, ngrok: s.ngrok, password: s.gate?.password, hours: s.ends.map { max(1, Int(($0.timeIntervalSinceNow / 3600).rounded())) })
    }
    func stopAll() { for s in shares { stop(s.id) }; connectorProcess.stop(); for t in ngrokRunning.values { t.stop() }; ngrokRunning = [:] }

    func signInNgrok(_ token: String) async -> String? {
        let problem = await Task.detached { NgrokTunnel.signIn(token) }.value
        ngrokSignedIn = NgrokTunnel.signedIn
        return problem
    }
    // MARK: Tools and accounts, for Settings › Sharing

    @Published private(set) var toolStatus: [SharingTool: SharingTool.Status] = [:]
    @Published private(set) var updatingTool: SharingTool?
    @Published var toolProblem: String?
    private var toolsRead = Date.distantPast
    /// For the share window, which opens often: asks Homebrew at most once an hour.
    func refreshToolsIfOld() async { if toolsRead.timeIntervalSinceNow < -3600 { await refreshTools() } }
    func refreshTools() async {
        toolsRead = Date()
        if Demo.on {
            toolStatus = [.cloudflared: .init(version: "2026.12.0", newer: nil, brew: true), .ngrok: .init(version: "3.39.13", newer: "3.40.0", brew: true)]
            return
        }
        let s = await Task.detached { Dictionary(uniqueKeysWithValues: SharingTool.allCases.map { ($0, $0.status()) }) }.value
        toolStatus = s
        ngrokSignedIn = NgrokTunnel.signedIn; accountConnected = CloudflareAccount.connected
    }
    func update(_ tool: SharingTool) async {
        guard !Demo.on, let s = toolStatus[tool] else { return }
        updatingTool = tool; toolProblem = nil
        let problem = await Task.detached { tool.update(s) }.value
        updatingTool = nil
        // Links that are on move to the new version; the old one serves until the new one has connected.
        if problem == nil, tool == .cloudflared, connector == .connected { restartConnector() }
        if let problem { toolProblem = "\(tool.rawValue) didn't update: \(problem)" }
        await refreshTools()
    }
    func installTool(_ tool: SharingTool) async {
        if tool == .ngrok { installNgrok() } else { install() }
        while installing { try? await Task.sleep(for: .milliseconds(500)) }
        toolProblem = installProblem
        await refreshTools()
    }
    func signOutNgrok() {
        guard !Demo.on else { return }
        do { try NgrokTunnel.signOut() } catch { toolProblem = error.localizedDescription }
        ngrokSignedIn = NgrokTunnel.signedIn
    }
    func signOutCloudflare() {
        guard !Demo.on else { return }
        CloudflareAccount.forgetDomain(); accountConnected = false; domain = nil
        UserDefaults.standard.removeObject(forKey: "permanentDomain")
    }

    /// Installs ngrok with Homebrew.
    func installNgrok() { install(cask: "ngrok") }

    // MARK: Permanent links

    /// Fixed addresses on the user's own domain, through one named Cloudflare tunnel. Saved, served while Devtop
    /// runs, and started again when it opens.
    @Published private(set) var permanent: [PermanentLink] = []
    enum Connector: Equatable { case off, starting, connected, failed(String) }
    @Published private(set) var connector: Connector = .off
    /// Links whose name Cloudflare's DNS already answers for.
    @Published private(set) var resolved: Set<String> = []
    private var checkingNames: Set<String> = []
    /// Links whose name Cloudflare still hadn't published after a few minutes.
    @Published private(set) var unpublishedNames: Set<String> = []
    @Published private(set) var accountConnected = CloudflareAccount.connected
    @Published private(set) var connecting = false
    private let connectorProcess = TunnelConnector()
    /// ngrok permanent links run one process each.
    private var ngrokRunning: [String: NgrokTunnel] = [:]
    @Published private(set) var ngrokProblems: [String: String] = [:]
    func ngrokStarting(_ hostname: String) -> Bool { ngrokRunning[hostname] != nil && !resolved.contains(hostname) }
    /// The domain the Cloudflare login approved; new links are subdomains of it.
    @Published private(set) var domain: String? = UserDefaults.standard.string(forKey: "permanentDomain")
    @Published private(set) var findingDomain = false
    func loadDomain() async {
        if Demo.on { domain = "example.com"; return }
        guard CloudflareAccount.connected else { domain = nil; return }
        findingDomain = true
        if let d = await CloudflareAccount.domain() { domain = d; UserDefaults.standard.set(d, forKey: "permanentDomain") }
        findingDomain = false
    }
    /// Whether a name is free, an earlier Devtop link, or used for something else.
    func use(of hostname: String) async -> CloudflareAccount.NameUse? {
        if Demo.on { return ["www.example.com": .taken("CNAME cname.vercel-dns.com")][hostname] ?? .free }
        return await CloudflareAccount.use(of: hostname, tunnel: tunnelID)
    }
    /// Log in again to pick another domain.
    func switchDomain() async -> String? {
        CloudflareAccount.forgetDomain(); accountConnected = false; domain = nil
        UserDefaults.standard.removeObject(forKey: "permanentDomain")
        let p = await connectAccount()
        await loadDomain()
        return p
    }
    private var tunnelID: String? {
        get { UserDefaults.standard.string(forKey: "permanentTunnelID") }
        set { UserDefaults.standard.set(newValue, forKey: "permanentTunnelID") }
    }

    init() {
        if Demo.on {
            permanent = [PermanentLink(hostname: "shop.example.com", port: 4000, name: "shop-web"),
                         PermanentLink(hostname: "api.example.com", port: 8100, name: "shop-api", on: false)]
            connector = .connected; resolved = ["shop.example.com"]; domain = "example.com"
            accountConnected = UserDefaults.standard.string(forKey: "demoPermanent") != "connect"
            return
        }
        if let d = UserDefaults.standard.data(forKey: "permanentLinks"), let l = try? JSONDecoder().decode([PermanentLink].self, from: d) { permanent = l }
        if permanent.contains(where: \.on) { Task { @MainActor in self.restartConnector(); self.syncNgrok() } }
    }

    func connectAccount() async -> String? {
        if Demo.on { return nil }
        connecting = true
        let problem = await CloudflareAccount.login()
        connecting = false
        accountConnected = CloudflareAccount.connected
        await loadDomain()
        return problem
    }

    /// Creates the DNS record and serves it. A note when Cloudflare used a different name than asked.
    func addPermanent(_ hostname: String, port: UInt16, hostHeader: String? = nil, name: String) async -> (ok: Bool, message: String?) {
        let host = hostname.trimmingCharacters(in: .whitespaces).lowercased()
        if Demo.on { permanent.append(PermanentLink(hostname: host, port: port, name: name)); resolved.insert(host); return (true, nil) }
        let result = await Task.detached { () -> Result<(String, String), Error> in
            do { let id = try CloudflareAccount.ensureTunnel(); return .success((id, try CloudflareAccount.route(host))) }
            catch { return .failure(error) }
        }.value
        switch result {
        case .failure(let e): return (false, e.localizedDescription)
        case .success(let (id, routed)):
            tunnelID = id
            permanent.removeAll { $0.hostname == routed }
            let capture = hostHeader == nil ? captureRoute(port) : nil
            var link = PermanentLink(hostname: routed, port: port, hostHeader: capture?.1 ?? hostHeader, name: name)
            link.via = capture?.0
            permanent.append(link)
            savePermanent(); restartConnector()
            return (true, routed == host ? nil : "Cloudflare created \(routed) instead of \(host). Remove it if that's not what you want.")
        }
    }
    func setOn(_ hostname: String, _ on: Bool) {
        guard let i = permanent.firstIndex(where: { $0.hostname == hostname }) else { return }
        permanent[i].on = on; unpublishedNames.remove(hostname); savePermanent()
        if permanent[i].ngrok { syncNgrok() } else { restartConnector() }
    }

    /// Points a permanent link at another server; the address stays the same.
    func retarget(_ hostname: String, port: UInt16, name: String) {
        guard let i = permanent.firstIndex(where: { $0.hostname == hostname }), permanent[i].port != port else { return }
        let capture = captureRoute(port)
        permanent[i].port = port; permanent[i].name = name; permanent[i].hostHeader = capture?.1; permanent[i].via = capture?.0
        savePermanent()
        guard permanent[i].on, !Demo.on else { return }
        if permanent[i].ngrok {
            ngrokRunning[hostname]?.stop(); ngrokRunning[hostname] = nil; resolved.remove(hostname)
            syncNgrok()
        } else { restartConnector() } // hands over without dropping; the name already resolves
    }

    /// A permanent link on the user's ngrok domain. Waits briefly so ngrok's refusal (a domain that isn't theirs,
    /// the free plan's limit) shows in the sheet.
    func addNgrokPermanent(_ domain: String, port: UInt16, hostHeader: String? = nil, name: String) async -> (ok: Bool, message: String?) {
        var host = domain.trimmingCharacters(in: .whitespaces).lowercased()
        for p in ["https://", "http://"] where host.hasPrefix(p) { host.removeFirst(p.count) }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if Demo.on { permanent.append(PermanentLink(hostname: host, port: port, name: name, provider: "ngrok")); resolved.insert(host); return (true, nil) }
        permanent.removeAll { $0.hostname == host }
        let capture = hostHeader == nil ? captureRoute(port) : nil
        var link = PermanentLink(hostname: host, port: port, hostHeader: capture?.1 ?? hostHeader, name: name, provider: "ngrok")
        link.via = capture?.0
        permanent.append(link)
        savePermanent(); syncNgrok()
        for _ in 0..<40 {
            if resolved.contains(host) { return (true, nil) }
            if let p = ngrokProblems[host] {
                permanent.removeAll { $0.hostname == host }; savePermanent(); ngrokProblems[host] = nil
                return (false, p)
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return (true, nil)
    }
    /// Starts ngrok links that are on, stops the rest.
    private func syncNgrok() {
        guard !Demo.on else { return }
        let wanted = Dictionary(permanent.filter { $0.ngrok && $0.on }.map { ($0.hostname, $0) }, uniquingKeysWith: { a, _ in a })
        for (h, t) in ngrokRunning where wanted[h] == nil { t.stop(); ngrokRunning[h] = nil; resolved.remove(h) }
        for (h, l) in wanted where ngrokRunning[h] == nil {
            let t = NgrokTunnel(port: l.via ?? l.port, url: h, host: l.hostHeader)
            ngrokRunning[h] = t; ngrokProblems[h] = nil
            t.ready = { [weak self] url, problem in
                if url != nil { self?.resolved.insert(h) } else { self?.ngrokProblems[h] = problem; self?.ngrokRunning[h] = nil }
            }
            t.ended = { [weak self] in
                guard let self, self.ngrokRunning[h] === t else { return }
                self.ngrokRunning[h] = nil; self.resolved.remove(h)
                if self.permanent.contains(where: { $0.hostname == h && $0.on }) { self.ngrokProblems[h] = "ngrok stopped. Turn it off and on to try again." }
            }
            do { try t.start() } catch { ngrokProblems[h] = error.localizedDescription; ngrokRunning[h] = nil }
        }
    }
    /// Stops serving it, forgets it, and deletes its DNS record when that still leads to Devtop's tunnel.
    /// A note when the record had to stay.
    func remove(_ hostname: String) async -> String? {
        let wasNgrok = permanent.first { $0.hostname == hostname }?.ngrok ?? false
        permanent.removeAll { $0.hostname == hostname }; resolved.remove(hostname)
        savePermanent()
        if wasNgrok { syncNgrok(); return nil } // the domain stays in the ngrok account; nothing to delete
        restartConnector()
        if Demo.on { return nil }
        guard CloudflareAccount.connected else { return "Not connected to Cloudflare, so \(hostname)'s DNS record is still there. Delete it in the Cloudflare dashboard." }
        return await CloudflareAccount.deleteRecord(hostname, tunnel: tunnelID)
    }
    /// What's left over after a removal, shown in Public links.
    @Published var removalNote: String?

    private func savePermanent() {
        guard !Demo.on, let d = try? JSONEncoder().encode(permanent) else { return }
        UserDefaults.standard.set(d, forKey: "permanentLinks")
    }
    private func restartConnector() {
        // A build being checked on this Mac's data leaves the links to the Devtop that serves them.
        guard !Demo.on, ProcessInfo.processInfo.environment["DEVTOP_CHECK"] != "1" else { return }
        let on = permanent.filter { $0.on && !$0.ngrok }
        // Names already answering keep their status; only new ones are checked.
        resolved = resolved.filter { h in on.contains { $0.hostname == h } || ngrokRunning[h] != nil }
        guard !on.isEmpty, let id = tunnelID else { connectorProcess.stop(); connector = .off; return }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Devtop")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("permanent-tunnel.yml").path
        do {
            try CloudflareAccount.config(tunnel: id, links: on).write(toFile: path, atomically: true, encoding: .utf8)
            if connector != .connected { connector = .starting } // a running connector keeps serving during the handover
            connectorProcess.connected = { [weak self] up, reason in
                guard let self else { return }
                if up {
                    self.connector = .connected
                    for l in self.permanent where l.on && !l.ngrok && !self.resolved.contains(l.hostname) && !self.checkingNames.contains(l.hostname) {
                        self.checkingNames.insert(l.hostname)
                        Task { [weak self] in
                            let ok = await QuickTunnel.waitUntilReachable(URL(string: "https://" + l.hostname)!)
                            self?.checkingNames.remove(l.hostname)
                            if ok { self?.resolved.insert(l.hostname); self?.unpublishedNames.remove(l.hostname) } else { self?.unpublishedNames.insert(l.hostname) }
                        }
                    }
                } else { self.connector = .failed(reason ?? "cloudflared stopped. Turn the link off and on to try again.") }
            }
            try connectorProcess.start(configPath: path)
        } catch { connector = .failed(error.localizedDescription) }
    }

    /// Installs cloudflared with Homebrew, the usual way to get it.
    func install(cask: String? = nil) {
        let what = cask ?? "cloudflared"
        guard Brew.installed else { installProblem = "Installing \(what) needs Homebrew. Get it from brew.sh, or download \(what) from its own site."; return }
        installing = true; installProblem = nil
        Task {
            // Homebrew's own words when it fails (no network, a locked folder, an old macOS), not just "it failed".
            let problem = await Task.detached { () -> String? in
                guard let r = Brew.run(cask.map { ["install", "--cask", $0] } ?? ["install", "cloudflared"], timeout: 900) else { return "Homebrew couldn't be started." }
                if r.status == 0 { return nil }
                let why = Brew.failure(r.errors, r.output)
                return why.isEmpty ? "Homebrew stopped with code \(r.status)." : why
            }.value
            installing = false
            if let problem { installProblem = "brew install \(what) didn't finish:\n\(problem)" }
            objectWillChange.send()
        }
    }
}

// MARK: Health

/// Checks every running part of a saved project on its own, with nothing to set up: does it answer, how fast,
/// and an alert once when it stops answering. Every 15 seconds it only connects to the port, which costs the app
/// nothing; a real request goes out when `Health.wantsRequest` says so. Those results also go into History.
@MainActor final class HealthStore: ObservableObject {
    @Published private(set) var results: [String: Health] = [:] // "root|part"
    /// Parts Devtop started that never opened their port.
    @Published private(set) var silent: Set<String> = []
    weak var model: Model?
    private var timer: Timer?
    private var running = false
    /// Each part's last real request, the process it went to and how many in a row found something wrong.
    private var asked: [String: (process: UInt64, at: Date, tries: Int)] = [:]
    private var watching: [String: String] = [:] // login-started parts seen running, by key
    static var alerts: Bool { UserDefaults.standard.object(forKey: "notifyHealth") as? Bool ?? true }

    func start() {
        if Demo.on { seedDemo(); return }
        timer?.invalidate()
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.run() } }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common); timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.run() }
    }
    func health(_ root: String, _ part: String) -> Health? { results[root + "|" + part] }
    /// The project's page was opened: ask its parts again, unless that was done in the last minute.
    func look(_ root: String) {
        guard !Demo.on else { return }
        let old = asked.filter { $0.key.hasPrefix(root + "|") && -$0.value.at.timeIntervalSinceNow > 60 }.keys
        guard !old.isEmpty else { return }
        for k in old { asked[k] = nil }
        run()
    }

    func run() {
        guard !running, let model, let procs = model.live.snapshot?.procs else { return }
        let listening = Set(procs.flatMap { $0.listeners.map(\.port) })
        var targets: [(key: String, stack: Stack, part: StackPart, port: UInt16, process: UInt64)] = []
        var quiet = Set<String>()
        for stack in model.stacks.stacks {
            for part in stack.parts {
                guard let port = part.port else { continue }
                let k = stack.root + "|" + part.name
                switch model.stacks.state(part, stack.root, procs: procs) {
                case .ours(let s):
                    if listening.contains(port) { targets.append((k, stack, part, port, UInt64(s.start))) }
                    // Started over a minute ago and still not listening: probably on another port or stuck.
                    else if Date().timeIntervalSince1970 - Double(s.start) / 1e6 > 60 { quiet.insert(k) }
                case .elsewhere(let p):
                    targets.append((k, stack, part, port, UInt64(p.key.start)))
                    if stack.autoStart == true { watching[k] = p.label }
                case .stopped:
                    // A part started at login that was running and is now gone, and nobody stopped it from Devtop.
                    if let label = watching.removeValue(forKey: k), -(model.stacks.stoppedHere[k] ?? .distantPast).timeIntervalSinceNow > 30 {
                        model.stacks.lost(stack, part, label: label)
                    }
                default: break
                }
            }
        }
        silent = quiet
        // Forget parts that stopped, so a later start begins fresh.
        let live = Set(targets.map(\.key))
        for k in results.keys where !live.contains(k) { results[k] = nil }
        for k in asked.keys where !live.contains(k) { asked[k] = nil }
        guard !targets.isEmpty else { return }
        running = true
        let history = model.history
        Task {
            await withTaskGroup(of: (Int, (status: Int, ms: Double?, answered: Bool), Bool).self) { g in
                for (i, t) in targets.enumerated() {
                    let tunnel = SSHConfig.tunnel(in: t.part.command) != nil
                    let before = asked[t.key].flatMap { $0.process == t.process ? $0 : nil }
                    let path = t.part.health?.trimmingCharacters(in: .whitespaces) ?? ""
                    let due = !tunnel && Health.wantsRequest(last: before?.at, state: results[t.key]?.state, tries: before?.tries ?? 0, ownPath: !path.isEmpty && path != "/")
                    g.addTask {
                        let port = await Health.check(port: t.port, connectOnly: true)
                        guard due, port.answered else { return (i, port, false) }
                        return (i, await Health.check(port: t.port, path: path.isEmpty ? nil : path), true)
                    }
                }
                for await (i, r, requested) in g {
                    let (k, stack, part, port, process) = targets[i]
                    if requested {
                        let before = asked[k].flatMap { $0.process == process ? $0.tries : nil } ?? 0
                        let fine = r.answered && r.status < 500 && (r.ms ?? 0) <= Health.slowAfter
                        asked[k] = (process, Date(), fine ? 0 : before + 1)
                    } else if !r.answered {
                        asked[k] = nil // ask properly as soon as the port is back
                    } else if SSHConfig.tunnel(in: part.command) == nil {
                        continue // still there; the last real answer stands
                    }
                    let h = Health.next(results[k], status: r.status, ms: r.ms, answered: r.answered)
                    results[k] = h
                    if requested || !r.answered { history?.addCheck("port:\(port)", ms: r.ms, status: r.status) }
                    if h.shouldAlert, Self.alerts { Notifier.unhealthy(project: stack.name, part: part.name, root: stack.root, port: port, what: h.label) }
                }
            }
            running = false
        }
    }

    private func seedDemo() {
        let now = Date()
        results = [Demo.shop + "|web": Health(state: .ok, status: 200, ms: 38, at: now, fails: 0),
                   Demo.ml + "|api": Health(state: .slow, status: 200, ms: 1840, at: now, fails: 0),
                   Demo.api + "|app": Demo.scene == nil ? Health(state: .failing(500), status: 500, ms: 64, at: now, fails: 3) : Health(state: .ok, status: 200, ms: 24, at: now, fails: 0),
                   Demo.billing + "|api": Health(state: .ok, status: 404, ms: 6, at: now, fails: 0),
                   Demo.blog + "|web": Health(state: .ok, status: 200, ms: 22, at: now, fails: 0),
                   Demo.mobile + "|metro": Health(state: .ok, status: 200, ms: 11, at: now, fails: 0)]
    }
}

// MARK: Network

@MainActor final class NetStore: ObservableObject {
    @Published var rates: [NetRate] = []
    private let top = NetTop()
    private var users = 0
    init() { top.onFrame = { r in DispatchQueue.main.async { MainActor.assumeIsolated { self.rates = r } } } }
    private var demoTimer: Timer?
    func begin() {
        users += 1
        guard users == 1 else { return }
        if Demo.on { demoRates(); demoTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.demoRates() } }; return }
        top.start()
    }
    private func demoRates() {
        let k: Double = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        let base: [(Int32, String, Double, Double)] = [(1210, "Safari", 420_000, 18_000), (2002, "node", 96_000, 60_000),
                                                       (3100, "com.docker.backend", 40_000, 12_000), (4001, "codex", 12_000, 3_000), (1240, "Mail", 2_000, 400),
                                                       (2402, "node", 64_000, 40_000), (2601, "python3", 38_000, 9_000), (4301, "aider", 6_000, 2_500), (3301, "ollama", 1_500, 800)]
        var out: [NetRate] = []
        for (pid, name, down, up) in base {
            let d: Double = down * (0.6 + 0.4 * sin(k / 5 + Double(pid)))
            out.append(NetRate(pid: pid, name: name, down: d, up: up, totalIn: UInt64(down * 900), totalOut: UInt64(up * 700)))
        }
        rates = out
    }
    func end() { users = max(0, users - 1); if users == 0 { top.stop(); demoTimer?.invalidate(); demoTimer = nil; rates = [] } }
}

// MARK: Global shortcut

/// ⌃⌥Space anywhere opens a small command window. Uses a Carbon hot key, which needs no Accessibility permission.
@MainActor final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private let model: Model
    init(_ m: Model) { model = m }

    var enabled: Bool { UserDefaults.standard.object(forKey: "hotKey") as? Bool ?? true }
    func refresh() {
        if enabled, ref == nil { register() } else if !enabled, let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
    private func register() {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
                guard let data else { return noErr }
                let me = Unmanaged<HotKey>.fromOpaque(data).takeUnretainedValue()
                DispatchQueue.main.async { MainActor.assumeIsolated { me.toggle() } }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x414D_5021), id: 1) // "AMP!"
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &ref)
    }

    func toggle() {
        if let p = panel, p.isVisible { p.orderOut(nil); return }
        let p = panel ?? makePanel()
        panel = p
        p.contentViewController = NSHostingController(rootView: QuickPanel(model: model) { [weak self] in self?.panel?.orderOut(nil) })
        // On the screen you are working on (where the pointer is), not the one Devtop's window is on.
        if let s = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main {
            let f = s.visibleFrame
            p.setFrameTopLeftPoint(NSPoint(x: f.midX - 320, y: f.maxY - f.height * 0.2))
        }
        // A non-activating panel takes the keyboard without making Devtop the active app, which would pull the
        // Space over to Devtop's own window (in full screen on another display, the panel went with it, unseen).
        p.makeKeyAndOrderFront(nil)
    }
    private func makePanel() -> NSPanel {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: true)
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true; p.isMovableByWindowBackground = true
        p.level = .floating; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false // Devtop never becomes active; it closes on losing the keyboard instead
        // Opens on the Space in front, over another app's full-screen window too, instead of switching Spaces (it
        // is ordered out whenever it closes, so joining every Space only matters while it is open).
        p.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        // Devtop isn't the active app while it is open, so close it when it loses the keyboard (a click elsewhere).
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak p] _ in
            MainActor.assumeIsolated { p?.orderOut(nil) }
        }
        p.standardWindowButton(.closeButton)?.isHidden = true; p.standardWindowButton(.miniaturizeButton)?.isHidden = true; p.standardWindowButton(.zoomButton)?.isHidden = true
        p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = true
        return p
    }
    final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { orderOut(nil) } // Esc, wherever the focus is inside it
    }
}

struct QuickPanel: View {
    let model: Model
    let close: () -> Void
    var body: some View {
        Palette(model: model, onClose: close, openMain: { close(); model.openMain(); NSApp.activate(ignoringOtherApps: true) })
            .fixedSize()
    }
}

/// Public URLs of running tunnels, asked from the tunnel agents' own local APIs (ngrok's inspector, cloudflared's
/// metrics server). Requests go only to 127.0.0.1, only while a tunnel is running, and at most every 10 seconds.
@MainActor final class TunnelStore {
    private(set) var known: [ProcKey: [Tunnel]] = [:]
    private var last = Date.distantPast
    private var busy = false
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 1; c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    func refresh(_ procs: [Proc]) {
        let agents = procs.filter { !Tunnels.apiPorts($0).isEmpty }
        // Forget tunnels that have stopped.
        let live = Set(procs.map(\.key)); known = known.filter { live.contains($0.key) }
        guard !Demo.on, !agents.isEmpty, !busy, -last.timeIntervalSinceNow > 10 else { return }
        busy = true; last = Date()
        let session = session
        Task {
            var found: [ProcKey: [Tunnel]] = [:]
            for p in agents {
                guard let k = Tunnels.kind(p) else { continue }
                for port in Tunnels.apiPorts(p) {
                    guard let u = URL(string: "http://127.0.0.1:\(port)\(Tunnels.apiPath(k))"),
                          let (data, r) = try? await session.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { continue }
                    if k == .ngrok {
                        let t = Tunnels.ngrokTunnels(data, key: p.key)
                        if !t.isEmpty { found[p.key] = t; break }
                    } else if let url = Tunnels.cloudflaredURL(data) {
                        var t = Tunnels.find([p]).first ?? Tunnel(kind: .cloudflared, key: p.key)
                        t.url = url; found[p.key] = [t]; break
                    }
                }
            }
            known = found; busy = false
        }
    }
}

// MARK: Backups before migrations

/// When a migration starts in a project, Devtop pauses it for a moment, backs up the databases the project's .env
/// names, and lets it carry on. The migration resumes even when the backup fails or takes too long.
@MainActor final class MigrationGuard {
    private var seen = Set<Int32>()
    /// Commands already looked at and found harmless: most processes never change theirs.
    private var harmless: [Int32: String] = [:]
    private var branches: [String: String] = [:]
    private var lastBranchCheck = Date.distantPast
    static var branchOn: Bool { UserDefaults.standard.object(forKey: "snapshotOnBranchSwitch") as? Bool ?? true }

    /// When a project's branch changes, saves its databases as they were on the branch it left, and offers the snapshot
    /// taken when the new branch was last left.
    func checkBranches(_ roots: Set<String>, procs: [Proc]) {
        guard !Demo.on, Self.branchOn, Module.databases.isOn, Date().timeIntervalSince(lastBranchCheck) > 4 else { return }
        lastBranchCheck = Date()
        for root in roots {
            guard let now = Git.branch(root) else { continue }
            defer { branches[root] = now }
            guard let before = branches[root], before != now else { continue }
            let name = (root as NSString).lastPathComponent
            Task.detached {
                let uses = ProjectDB.read(root).filter { $0.database != nil }
                guard !uses.isEmpty else { return }
                let servers = DBControl.all(procs: procs).databases.filter(\.running)
                let targets = uses.compactMap { u in servers.first { DatabaseAnalysis.uses(u, $0) }.map { ($0, u.database!) } }
                guard !targets.isEmpty else { return }
                var saved: [String] = []
                for (s, db) in targets where (try? DBTools.backup(s, db, note: DBTools.branchNote(before))) != nil { saved.append(db) }
                // A snapshot from when the new branch was last left.
                let restorable = targets.compactMap { s, db in
                    DBTools.backups(s, db).first { DBTools.note(of: $0) == DBTools.branchNote(now) }.map { (s, db, $0) }
                }
                let keep = saved, offer = restorable
                await MainActor.run {
                    Notifier.branchSnapshot(project: name, root: root, left: before, now: now, saved: keep,
                                            restore: offer.map { ["server": $0.0.id, "db": $0.1, "path": $0.2.path] })
                }
            }
        }
    }
    static var on: Bool { UserDefaults.standard.object(forKey: "backupBeforeMigrate") as? Bool ?? true }

    func check(_ procs: [Proc]) {
        guard !Demo.on, Self.on, Module.databases.isOn else { return }
        let live = Set(procs.map(\.pid))
        seen.formIntersection(live)
        if harmless.count > live.count { harmless = harmless.filter { live.contains($0.key) } }
        for p in procs where !seen.contains(p.pid) {
            // Only a project's processes matter, and each command is read once.
            guard let root = p.projectRoot, harmless[p.pid] != p.command else { continue }
            guard let kind = Migrations.kind(p.command) else { harmless[p.pid] = p.command; continue }
            seen.insert(p.pid)
            // Its parent may be the same migration (`php artisan migrate` under composer or npm); pause the process itself.
            let pid = p.pid, name = (root as NSString).lastPathComponent
            Task.detached {
                let uses = ProjectDB.read(root).filter { $0.database != nil }
                guard !uses.isEmpty else { return }
                let servers = DBControl.all(procs: procs).databases.filter(\.running)
                let targets = uses.compactMap { u in servers.first { DatabaseAnalysis.uses(u, $0) }.map { ($0, u.database!) } }
                guard !targets.isEmpty else { return }
                kill(pid, SIGSTOP)
                var done: [String] = [], failed: [String] = []
                for (s, db) in targets {
                    if (try? DBTools.backup(s, db, note: "before-migrate", quick: true)) != nil { done.append(db) } else { failed.append(db) }
                }
                kill(pid, SIGCONT)
                let saved = done, missed = failed
                await MainActor.run { Notifier.migrationBackup(project: name, kind: kind, done: saved, failed: missed) }
            }
        }
    }
}
