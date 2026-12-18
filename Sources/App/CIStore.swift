import AppKit
import Engine
import SwiftUI

/// What GitHub said about each repository's runs. It is asked when the CI/CD page is open, when Check CI/CD is pressed
/// and after a push made here, until that push's runs have finished. Never otherwise.
@MainActor final class CIStore: ObservableObject {
    static let shared = CIStore()
    @Published private(set) var reports: [String: CIReport] = [:]       // by repository
    @Published private(set) var problems: [String: CIProblem] = [:]
    @Published private(set) var jobs: [Int: [CIJob]] = [:]              // by run
    @Published private(set) var logs: [Int: [String]] = [:]             // by job
    @Published private(set) var stepLogs: [Int: [Int: [String]]] = [:]  // by job, then step
    @Published private(set) var loading: Set<String> = []
    /// Runs being asked to run again or to stop.
    @Published private(set) var acting: Set<Int> = []
    @Published private(set) var actProblem: [Int: String] = [:]
    /// Checking every repository: how far along.
    @Published private(set) var sweep: (done: Int, of: Int)?
    @Published var sweepNote: GitWorkStore.Note?
    @Published private var watching: [String: Task<Void, Never>] = [:]
    /// How the last push that was followed ended, as its notification said it.
    private(set) var ended: [String: String] = [:]
    /// Tests hurry the waiting.
    var pace = 1.0

    static func repo(_ s: GitState) -> CIRepo? { CIRepo(s.web) }
    /// The branch's name on the remote.
    static func branch(_ s: GitState) -> String? {
        s.remoteBranch
    }
    /// What was said about the branch you're on; nothing after switching to another, until that is asked about.
    func report(_ s: GitState) -> CIReport? { reports[s.id].flatMap { $0.branch == Self.branch(s) ? $0 : nil } }
    func state(_ s: GitState) -> CIState? {
        guard let r = report(s), let c = r.state else { return nil }
        // "Running" from a while ago says nothing about now.
        return c == .running && -r.at.timeIntervalSinceNow > 180 && !isWatching(s.id) && !Demo.on ? nil : c
    }

    func load(_ s: GitState, brief: Bool = false) async {
        if Demo.on { reports[s.id] = CIDemo.report(s); return }
        guard !loading.contains(s.id) else { return }
        guard let repo = Self.repo(s) else {
            problems[s.id] = CIProblem(.unsupported, "Devtop reads CI/CD from GitHub.", s.web == nil ? "This repository has no remote yet." : "This one is on \(s.web?.host ?? "another host"). Its runs open in the browser."); return
        }
        loading.insert(s.id); defer { loading.remove(s.id) }
        let branch = Self.branch(s)
        let r = await GitWorkStore.away { Result { try CI.read(repo, branch: branch, brief: brief) } }
        switch r {
        case .success(var new):
            // Checking everything asks less; what the page already knew stays.
            if brief, let old = reports[s.id], old.branch == branch { let ids = Set(new.runs.map(\.id)); new.runs = (new.runs + old.runs.filter { !ids.contains($0.id) }).sorted { $0.started > $1.started }; new.pull = old.pull }
            problems[s.id] = nil; reports[s.id] = new
        case .failure(let e): problems[s.id] = e as? CIProblem ?? CIProblem(.other, "GitHub couldn't be read.", e.localizedDescription)
        }
    }
    func loadJobs(_ s: GitState, _ run: CIRun) async {
        if Demo.on { jobs[run.id] = CIDemo.jobs(run); return }
        guard let repo = Self.repo(s) else { return }
        let id = run.id
        if let j = await GitWorkStore.away({ try? CI.jobs(repo, run: id) }) { jobs[id] = j }
    }
    @discardableResult func loadLog(_ s: GitState, _ job: CIJob) async -> [String] {
        if let l = logs[job.id] { return l }
        if Demo.on { logs[job.id] = CIDemo.log; return CIDemo.log }
        guard let repo = Self.repo(s) else { return [] }
        let id = job.id
        let l = await GitWorkStore.away { () -> (lines: [String], keep: Bool) in do { return (try CI.log(repo, failed: job), true) } catch { return ([error.localizedDescription], false) } }
        if l.keep || logs[id] == nil { logs[id] = l.lines.isEmpty ? ["The log is empty."] : l.lines }
        return l.keep ? l.lines : []
    }
    /// The output of the steps that have ended since the last look. One GitHub hasn't put away yet is asked for next time.
    func loadSteps(_ s: GitState, _ job: CIJob) async {
        if Demo.on { stepLogs[job.id] = CIDemo.steps(job); return }
        guard let repo = Self.repo(s) else { return }
        let want = job.unread(Set((stepLogs[job.id] ?? [:]).keys)).map(\.number), id = job.id
        // The newest first, a few at a time, each shown as it arrives.
        await withTaskGroup(of: Void.self) { g in
            var rest = want.reversed()[...]
            func next() {
                guard let n = rest.popFirst() else { return }
                g.addTask { if let l = await GitWorkStore.away({ try? CI.log(repo, job: id, step: n) }) { await self.keep(l, id, n) } }
            }
            for _ in 0..<4 { next() }
            while await g.next() != nil { next() }
        }
    }
    private func keep(_ l: [String], _ job: Int, _ step: Int) { stepLogs[job, default: [:]][step] = l }
    func forgetLog(_ job: Int) { logs[job] = nil }

    func act(_ s: GitState, _ project: String, _ run: CIRun, _ a: CI.Action) async {
        guard !Demo.on else { actProblem[run.id] = "Demo mode: nothing is started or stopped."; return }
        guard let repo = Self.repo(s), !acting.contains(run.id) else { return }
        acting.insert(run.id); actProblem[run.id] = nil
        let id = run.id
        let p = await GitWorkStore.away { () -> String? in do { try CI.act(repo, run: id, a); return nil } catch { return (error as? CIProblem).map { $0.title + " " + $0.detail } ?? error.localizedDescription } }
        if p == nil { try? await Task.sleep(for: .seconds(2)) } // GitHub takes a moment to say it began
        acting.remove(run.id); actProblem[run.id] = p
        await load(s); await loadJobs(s, run)
        if p == nil, a != .cancel { watch(s, project, run: run.id) }
    }

    /// Follows a push until its runs are done and says how they ended. Stops when nothing has begun after two minutes.
    func watch(_ s: GitState, _ project: String, run: Int? = nil) {
        guard !Demo.on, let repo = Self.repo(s), CI.binary != nil, let branch = Self.branch(s), run != nil || CI.hasWorkflows(s.repo.root) else { return }
        watching[s.id]?.cancel()
        let sha = s.head ?? "", name = GitWorkStore.name(project, s), began = Date(), pace = pace
        func waited() -> Double { -began.timeIntervalSinceNow / pace }
        func say(_ title: String, _ body: String) { ended[s.id] = title; Notifier.build(project: project, repo: s.id, title: title, body: body) }
        ended[s.id] = nil
        Notifier.askOnceForBuilds()
        watching[s.id] = Task {
            defer { if !Task.isCancelled { watching[s.id] = nil } }
            while !Task.isCancelled, waited() < 3600 {
                try? await Task.sleep(for: .seconds((waited() < 120 ? 8 : 20) * pace))
                guard !Task.isCancelled, Module.git.isOn else { return }
                guard let r = await GitWorkStore.away({ try? CI.read(repo, branch: branch, brief: true) }) else { continue }
                if let now = GitWorkStore.shared.state(s.id), Self.branch(now) == branch {
                    var r = r
                    if let old = reports[s.id], old.branch == branch { let ids = Set(r.runs.map(\.id)); r.runs = (r.runs + old.runs.filter { !ids.contains($0.id) }).sorted { $0.started > $1.started }; r.pull = old.pull }
                    reports[s.id] = r
                }
                let mine = r.runs.filter { run == nil ? $0.sha.hasPrefix(sha) && !sha.isEmpty && !$0.automatic : $0.id == run }
                if mine.isEmpty { if waited() > 120 { return }; continue }
                // A short wait, so a second workflow begun by the same push is counted too.
                guard !mine.contains(where: { $0.state.active }), waited() > 20 else { continue }
                let bad = mine.filter { $0.state == .failed }, held = mine.filter { $0.state == .waiting }
                if !bad.isEmpty { say("\(name): \(bad.map(\.workflow).joined(separator: ", ")) failed", "On \(branch) · \(bad[0].title)") }
                else if !held.isEmpty { say("\(name): \(held[0].workflow) waits for approval", "On \(branch) · \(held[0].title)") }
                else if mine.contains(where: { $0.state == .passed }) { say("\(name): \(mine.count == 1 ? mine[0].workflow : "\(mine.count) workflows") passed", "On \(branch) · \(mine[0].title)") }
                return
            }
        }
    }
    func isWatching(_ repo: String) -> Bool { watching[repo] != nil }

    /// Keeps the menu panel and the Builds widget honest: every saved project's repositories are asked about now and
    /// then, a few at a time and briefly, so a failed deploy shows without opening its page first. Off with Git, and
    /// with "Show CI/CD on a project's Overview".
    func keepUp(_ model: Model) {
        guard !Demo.on, keeping == nil else { return }
        keeping = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            while !Task.isCancelled {
                if Module.git.isOn, UserDefaults.standard.object(forKey: "ciOnPages") as? Bool ?? true { await self?.catchUp(model) }
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
    }
    private var keeping: Task<Void, Never>?
    private func catchUp(_ model: Model) async {
        var due: [GitState] = []
        for st in model.stacks.stacks {
            if GitWorkStore.shared.states[st.root] == nil { await GitWorkStore.shared.refresh(st.root) }
            for g in GitWorkStore.shared.states[st.root] ?? [] where Self.repo(g) != nil && Self.branch(g) != nil {
                if let r = reports[g.id], r.branch == Self.branch(g), -r.at.timeIntervalSinceNow < 14 * 60 { continue }
                due.append(g)
            }
        }
        await withTaskGroup(of: Void.self) { group in
            var rest = due[...]
            func next() { if let s = rest.popFirst() { group.addTask { await self.load(s, brief: true) } } }
            for _ in 0..<3 { next() }
            while await group.next() != nil { next() }
        }
    }

    /// Asks about the branch each repository is on, a few at a time.
    func check(_ list: [GitState]) {
        let l = list.filter { Self.repo($0) != nil && Self.branch($0) != nil }
        guard sweep == nil, !l.isEmpty else { return }
        sweep = (0, l.count); sweepNote = nil
        Task {
            await withTaskGroup(of: Void.self) { g in
                var rest = l[...]
                func next() { if let s = rest.popFirst() { g.addTask { await self.load(s, brief: true); await self.step() } } }
                for _ in 0..<6 { next() }
                while await g.next() != nil { next() }
            }
            sweep = nil
            let failed = l.filter { problems[$0.id] != nil }, bad = l.filter { state($0) == .failed }, some = l.filter { state($0) != nil }.count
            if let p = failed.first.flatMap({ problems[$0.id] }), failed.count == l.count { sweepNote = .init(tone: .warning, title: p.title, text: p.detail); return }
            let names = { (x: [GitState]) in x.map(\.repo.name).sorted().joined(separator: ", ") }
            sweepNote = .init(tone: bad.isEmpty && failed.isEmpty ? .good : .warning, title: some == 0 ? "No CI/CD on the branches you're on" : bad.isEmpty ? "Nothing is failing in \(some) \(some == 1 ? "repository" : "repositories") with CI/CD" : "Failing in \(bad.count) of \(some) with CI/CD",
                              text: [bad.isEmpty ? nil : names(bad), failed.isEmpty ? nil : "Couldn't be read: \(names(failed))"].compactMap { $0 }.joined(separator: "\n"))
        }
    }
    private func step() { if let w = sweep { sweep = (w.done + 1, w.of) } }
}

enum CILook {
    static func icon(_ s: CIState) -> String { switch s { case .passed: "checkmark.circle.fill"; case .failed: "xmark.circle.fill"; case .running: "circle.dotted"; case .queued: "clock"; case .waiting: "hand.raised.fill"; case .cancelled: "slash.circle"; case .skipped: "arrow.right.circle" } }
    static func tone(_ s: CIState) -> Tone { switch s { case .passed: .good; case .failed: .critical; case .running, .queued: .info; case .waiting: .warning; case .cancelled, .skipped: .neutral } }
    static func word(_ s: CIState) -> String { switch s { case .passed: "Passed"; case .failed: "Failed"; case .running: "Running"; case .queued: "Queued"; case .waiting: "Waiting for approval"; case .cancelled: "Cancelled"; case .skipped: "Skipped" } }
    static func span(_ t: TimeInterval) -> String { let s = Int(t.rounded()); return s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m \(s % 60)s" : "\(s / 3600)h \(s % 3600 / 60)m" }
    /// "push" and "workflow_dispatch" as a person would say them.
    static func cause(_ r: CIRun) -> String {
        switch r.event { case "push": "push"; case "pull_request", "pull_request_target": "pull request"; case "schedule": "schedule"; case "workflow_dispatch", "repository_dispatch": "started by hand"; case "workflow_run": "after another workflow"; case "release": "release"; default: r.event.replacingOccurrences(of: "_", with: " ") }
    }
}

@MainActor enum CIDemo {
    static func report(_ s: GitState) -> CIReport {
        func run(_ id: Int, _ w: String, _ t: String, _ st: CIState, _ ago: Double, _ took: Double, branch: String, auto: Bool = false) -> CIRun {
            let d = Date().addingTimeInterval(-ago)
            return CIRun(id: id, workflow: w, title: t, branch: branch, sha: "\(id)f2a9c1", event: "push", actor: "robin", state: st, number: id, started: d, updated: d.addingTimeInterval(took), url: URL(string: "https://example.com"), automatic: auto)
        }
        let b = CIStore.branch(s) ?? s.branch ?? "main", shop = s.repo.root == Demo.shop
        var r = CIReport(branch: b)
        if shop { r.runs = [CIRun(id: 49, workflow: "Preview", title: "Show the delivery time at checkout", branch: b, sha: "49f2a9c1", event: "push", actor: "robin", state: .running, number: 49, started: Date().addingTimeInterval(-62), url: URL(string: "https://example.com"))]
            + [1, 2, 3].map { run(30 + $0, "Preview", "Release 2.\($0)", .passed, 200000 + Double($0) * 9000, 95 + Double($0), branch: "main") } }
        r.runs += [run(48, "Tests", "Show the delivery time at checkout", shop ? .failed : .passed, 5200, 134, branch: b), run(47, "Build", "Show the delivery time at checkout", .passed, 5200, 71, branch: b),
                  run(46, "Deploy", "Release 2.3", .passed, 86000, 212, branch: "main"), run(45, "Tests", "Release 2.3", .passed, 86100, 141, branch: "main"), run(44, "Dependabot", "Update vite", .passed, 90000, 40, branch: "main", auto: true)]
        if shop { r.checks = [CICheck(name: "Vercel", state: .passed, detail: "Deployment has completed", url: URL(string: "https://example.com"))]; r.pull = CIPull(number: 128, title: "Delivery times", draft: false, url: URL(string: "https://example.com")) }
        return r
    }
    static func jobs(_ r: CIRun) -> [CIJob] {
        r.state == .running ? [CIJob(id: r.id * 10, name: "preview", state: .running, steps: [.init(name: "Check out the code", state: .passed, took: 2, number: 1), .init(name: "Install packages", state: .passed, took: 38, number: 2), .init(name: "Build the site", state: .running, number: 3, started: Date().addingTimeInterval(-22)), .init(name: "Publish the preview", state: .queued)], url: URL(string: "https://example.com"))] :
        [CIJob(id: r.id * 10, name: "Unit tests", state: r.state, steps: [.init(name: "Check out the code", state: .passed, took: 2), .init(name: "Install packages", state: .passed, took: 38), .init(name: "Run npm test", state: r.state, took: 64), .init(name: "Upload the report", state: r.state == .failed ? .skipped : .passed, took: 1)], took: 105, url: URL(string: "https://example.com")),
         CIJob(id: r.id * 10 + 1, name: "Lint", state: .passed, steps: [.init(name: "Run npm run lint", state: .passed, took: 19)], took: 29, url: URL(string: "https://example.com"))]
    }
    static func steps(_ j: CIJob) -> [Int: [String]] {
        j.name != "preview" ? [:] : [1: ["Syncing repository: robin/shop", "HEAD is now at 49f2a9c Show the delivery time at checkout"], 2: ["Run npm ci", "added 412 packages, and audited 413 packages in 36s", "found 0 vulnerabilities"]]
    }
    static let log = ["Run npm test", " FAIL  src/checkout/Delivery.test.tsx", "  ✕ says when there is no delivery (12 ms)", "", "    Expected: \"No delivery to this address yet\"", "    Received: undefined", "", "Tests: 1 failed, 86 passed, 87 total", "Error: Process completed with exit code 1."]
}
