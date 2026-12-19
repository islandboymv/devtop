import Engine
import SwiftUI

/// The tabs of a project's page. Dumps shows only for PHP projects; the others always show, and say what they need
/// when the project doesn't have it yet.
enum ProjectTab: String, CaseIterable, Hashable {
    case overview = "Overview", git = "Git", health = "Health", jobs = "Jobs", tests = "Tests", dumps = "Dumps", mail = "Mail", traffic = "Traffic", snapshots = "Snapshots"
    /// The tab each project was left on, so going back to Projects and returning keeps it, across launches too.
    @MainActor static var last: [String: ProjectTab] {
        get { (UserDefaults.standard.dictionary(forKey: "projectTabs") as? [String: String] ?? [:]).compactMapValues(ProjectTab.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue.mapValues(\.rawValue), forKey: "projectTabs") }
    }
    var help: String {
        switch self {
        case .overview: "The stack, its load, and one line for each of the other tabs"
        case .git: "What changed, commits, pull and push, branches and history, for each repository in the project"
        case .health: "Can it run: .env, packages, versions, databases, ports and addresses, each with its fix"
        case .tests: "Run its tests and see what failed, with each failure's file and line"
        case .jobs: "Scheduled tasks, and for Laravel the queue worker, the scheduler and failed jobs"
        case .dumps: "What dump() printed, with the request and line it came from"
        case .mail: "The emails it sent, caught on this Mac instead of reaching anyone"
        case .traffic: "How fast each page answers through its local address, and sleeping when idle"
        case .snapshots: "Copies of its database, saved before migrations and on branch switches"
        }
    }
}

/// A Laravel project's background work in one line: failed jobs and whether a worker runs.
struct JobsSummary: Equatable {
    var failed: Int
    var worker: Bool
    /// Every app here runs its jobs as they're sent, so no worker is missing.
    var atOnce = false
    @MainActor private static var cache: [String: (at: Date, failed: Int, atOnce: Bool)] = [:]
    /// Failed jobs come from `php artisan queue:failed`, so they're read at most once a minute per project.
    @MainActor static func load(_ root: String, stack: Stack?, stacks: StackStore, procs: [Proc]) async -> JobsSummary {
        let worker = stack?.parts.contains { p in
            guard LaravelJobs.workerWords.contains(where: { p.command.contains($0) }) else { return false }
            if case .stopped = stacks.state(p, root, procs: procs) { return false }
            return true
        } ?? false
        if Demo.on { return JobsSummary(failed: 2, worker: worker) }
        if let c = cache[root], Date().timeIntervalSince(c.at) < 60 { return JobsSummary(failed: c.failed, worker: worker, atOnce: c.atOnce) }
        let (failed, atOnce) = await Task.detached {
            let apps = LaravelJobs.folders(root).map { LaravelJobs.path(root, $0) }
            return (apps.reduce(0) { $0 + LaravelJobs.failed($1).count }, !apps.isEmpty && apps.allSatisfy(LaravelJobs.runsAtOnce))
        }.value
        cache[root] = (Date(), failed, atOnce)
        return JobsSummary(failed: failed, worker: worker, atOnce: atOnce)
    }
    /// After a retry or clear on the Jobs tab, so Overview reads them again.
    @MainActor static func forget(_ root: String) { cache[root] = nil }
}

/// Page traffic in one line: requests, the slowest page and server errors.
struct TrafficSummary {
    let requests: Int, errors: Int, slowest: TrafficStats.Page?
    /// Requests came in on more than one domain, so a path alone doesn't say which page it is.
    private let several: Bool
    @MainActor init(_ traffic: TrafficStore, root: String) {
        let list = Demo.on ? traffic.entries : traffic.entries(for: root)
        let pages = TrafficStats.pages(list)
        requests = list.count
        several = TrafficStats.domains(list).count > 1
        errors = pages.reduce(0) { $0 + $1.errors }
        slowest = pages.max { $0.p95 < $1.p95 }
    }
    var tone: Tone { errors > 0 ? .critical : (slowest?.p95 ?? 0) > 1000 ? .warning : requests == 0 ? .neutral : .good }
    var text: String {
        if requests == 0 { return "No requests yet" }
        if errors > 0 { return errors == 1 ? "1 server error" : "\(errors) server errors" }
        if let s = slowest, s.p95 > 1000 { return "\(several ? s.domain : "")\(several && s.path == "/" ? "" : s.path) slow: \(s.p95) ms" }
        return requests == 1 ? "1 request, quick" : "\(requests) requests, all quick"
    }
}

/// The tab strip under the project's header, with a dot on a tab that has something to look at.
struct ProjectTabBar: View {
    let tabs: [ProjectTab]
    @Binding var selection: ProjectTab
    let root: String
    @ObservedObject var health: HealthSummaryStore
    @ObservedObject var traffic: TrafficStore
    let jobs: JobsSummary?
    @ObservedObject private var dumps = DumpStore.shared
    @ObservedObject private var tests = TestStore.shared
    var body: some View {
        HStack {
            Segments(options: tabs, selection: $selection, width: 92, help: { t in "\(t.help)  ⌥⌘\((tabs.firstIndex(of: t) ?? 0) + 1)" }) { t, on in
                HStack(spacing: 5) {
                    Text(t.rawValue).font(.callout.weight(on ? .semibold : .regular)).foregroundStyle(on ? Color.primary : .secondary)
                    if let tone = flag(t) { Dot(tone: tone) }
                    if t == .dumps, case let n = fresh, n > 0, !on { Text(verbatim: "\(n)").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(Color.accentColor) }
                }
            }
            Spacer()
        }
    }
    /// Dumps for this project since its tab was last open.
    private var fresh: Int {
        let since = dumps.seen[root] ?? .distantPast
        return dumps.dumps.filter { $0.time > since && ($0.file?.hasPrefix(root + "/") ?? false) }.count
    }
    private func flag(_ t: ProjectTab) -> Tone? {
        switch t {
        case .health: (health.issues[root] ?? 0) > 0 ? .warning : nil
        case .jobs: (jobs?.failed ?? 0) > 0 ? .critical : nil
        case .tests: tests.results(root).contains { !$0.ok } ? .critical : nil
        case .traffic: TrafficSummary(traffic, root: root).errors > 0 ? .critical : nil
        default: nil
        }
    }
}

/// The side column of a project's page, on every tab: one line each for its health, jobs, pages and snapshots
/// (opening their tabs), then where else it shows up (opening those screens).
struct ProjectGlance: View {
    let root: String
    let model: Model
    let tabs: [ProjectTab]
    @ObservedObject var health: HealthSummaryStore
    @ObservedObject var traffic: TrafficStore
    let jobs: JobsSummary?
    let routes: [DomainRoute]
    let databases: [ProjectDB]
    let agents: [AgentSession]
    let git: GitInfo?
    let processes: Int
    var ports: [UInt16] = []
    var python: [PythonJobs.Report] = []
    let open: (ProjectTab) -> Void
    @State private var snapshots: (count: Int, latest: Date?)?
    /// The agents that worked here before, latest first.
    @State private var used: [AgentUse.Last] = []
    @State private var noTests = false
    @ObservedObject private var tasks = TaskStore.shared
    @ObservedObject private var mail: MailStore
    @ObservedObject private var docker: DockerStore
    @ObservedObject private var tests = TestStore.shared
    private var name: String { (root as NSString).lastPathComponent }
    init(root: String, model: Model, tabs: [ProjectTab], health: HealthSummaryStore, traffic: TrafficStore, jobs: JobsSummary?, routes: [DomainRoute],
         databases: [ProjectDB], agents: [AgentSession], git: GitInfo?, processes: Int, ports: [UInt16] = [], python: [PythonJobs.Report] = [],
         open: @escaping (ProjectTab) -> Void) {
        self.python = python; self.root = root; self.model = model; self.tabs = tabs; self.health = health; self.traffic = traffic; self.jobs = jobs; self.routes = routes
        self.databases = databases; self.agents = agents; self.git = git; self.processes = processes; self.ports = ports; self.open = open
        mail = model.mail; docker = model.docker
    }
    /// The project's name as the Processes and Agents filters take it.
    private var filter: String { "project:" + name.replacingOccurrences(of: " ", with: "") }
    var body: some View {
        SectionCard("At a glance") {
            VStack(spacing: 0) {
                let issues = health.issues[root]
                GlanceRow(symbol: "stethoscope", title: "Health",
                          value: issues.map { $0 == 0 ? "Ready to run" : $0 == 1 ? "1 to fix" : "\($0) to fix" } ?? "Checking…",
                          tone: issues.map { $0 == 0 ? .good : .warning }, action: { open(.health) })
                if tabs.contains(.jobs) {
                    RowDivider()
                    GlanceRow(symbol: "tray.full", title: "Jobs", value: jobsText, tone: taskFailed ? .critical : jobs.map { $0.failed > 0 ? .critical : $0.worker ? .good : .neutral } ?? pythonTone,
                              action: { open(.jobs) })
                }
                if tabs.contains(.tests) {
                    RowDivider()
                    let t = testsGlance
                    GlanceRow(symbol: "checkmark.seal", title: "Tests", value: t.text, tone: t.tone, action: { open(.tests) })
                }
                if tabs.contains(.traffic) {
                    RowDivider()
                    if !routes.isEmpty || Demo.on {
                        let t = TrafficSummary(traffic, root: root)
                        GlanceRow(symbol: "speedometer", title: "Pages", value: t.text, tone: t.requests == 0 ? nil : t.tone, action: { open(.traffic) })
                    } else {
                        GlanceRow(symbol: "speedometer", title: "Pages", value: "Needs a local address", action: { open(.traffic) })
                    }
                }
                if tabs.contains(.mail) {
                    RowDivider()
                    let n = mail.mails.filter { $0.project.map { $0 == root || $0.hasPrefix(root + "/") } ?? false }.count
                    GlanceRow(symbol: "envelope", title: "Mail", value: n == 0 ? "None yet" : n == 1 ? "1 email" : "\(n) emails", action: { open(.mail) })
                }
                if tabs.contains(.snapshots) {
                    RowDivider()
                    GlanceRow(symbol: "clock.arrow.circlepath", title: "Snapshots", value: snapshotText, action: { open(.snapshots) })
                }
                RowDivider()
                // Whole names, one per line: a name broken at its hyphen reads as two.
                GlanceRow(symbol: "link", title: "Domains", value: routes.isEmpty ? "None" : routes.count <= 2 ? routes.map(\.sampleHost).joined(separator: "\n")
                          : "\(routes[0].sampleHost) +\(routes.count - 1)", action: { model.show(.domains) })
                RowDivider()
                PublicLinksRow(shares: model.shares, tunnels: model.digests.digest.tunnels, ports: ports, open: { open(.overview) })
                if Module.docker.isOn, case let c = ContainersBlock.of(root, docker.containers), !c.isEmpty {
                    RowDivider()
                    let up = c.filter(\.running).count
                    GlanceRow(symbol: "shippingbox", title: "Containers", value: up == c.count ? "\(up) running" : "\(up) of \(c.count) running",
                              tone: up == c.count ? .good : .neutral, action: { open(.overview) })
                }
                RowDivider()
                GlanceRow(symbol: "sparkles", title: "Agents", value: agentsText,
                          tone: agents.isEmpty ? nil : agents.contains(where: \.working) ? .good : .neutral, action: { model.show(.agents, query: agents.isEmpty ? "" : filter) })
                    .help(used.isEmpty ? "No coding agent has worked here yet, as far as Devtop can tell"
                          : used.map { "\($0.tool): \($0.at.formatted(date: .abbreviated, time: .shortened))" }.joined(separator: "\n"))
                RowDivider()
                GlanceRow(symbol: "arrow.triangle.branch", title: "Git", value: git?.summary ?? "Not a repository",
                          tone: git.map { $0.dirty ? .warning : .neutral }, action: tabs.contains(.git) ? { open(.git) } : nil)
                if tabs.contains(.git) { CIGlance(root: root, model: model) }
                RowDivider()
                GlanceRow(symbol: "list.bullet", title: "Processes", value: "\(processes)",
                          action: { model.show(.processes, query: filter) })
                RowDivider()
                GlanceRow(symbol: "doc.text", title: "Logs", action: { model.showProjectLogs(root) })
            }
            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 4)
        }
        // The full check, as the Health tab runs it, so this line never says "Ready" while the tab finds a problem.
        .task(id: root) {
            let (root, model) = (root, model)
            // Counted again when the package audit started here finishes, so this line and the Health tab agree.
            _ = await HealthCard.gather(root, model: model, stacks: model.stacks, audited: {
                Task { _ = await HealthCard.gather(root, model: model, stacks: model.stacks) }
            })
        }
        .task(id: root) { noTests = Demo.on ? false : await Task.detached { [root] in TestDetect.plans(root).isEmpty }.value }
        .task(id: "\(root)|\(agents.count)") {
            if !agents.isEmpty { try? await Task.sleep(for: .seconds(1)) } // the live state comes first
            used = Demo.on ? [.init(tool: "Claude Code", at: Date().addingTimeInterval(-7200)), .init(tool: "Codex", at: Date().addingTimeInterval(-3 * 86400))]
                : await Task.detached { [root] in AgentUse.last(root) }.value
        }
        .task(id: databases.compactMap(\.database).joined(separator: ",")) {
            let dbs = databases.compactMap { d in d.database.map { (d.port, $0) } }
            snapshots = Demo.on ? (4, Date().addingTimeInterval(-7200))
                : await Task.detached { dbs.reduce((count: 0, latest: Date?.none)) { acc, d in
                    let s = DBTools.snapshots(port: d.0, db: d.1)
                    return (acc.count + s.count, [acc.latest, s.latest].compactMap { $0 }.max())
                } }.value
        }
    }
    /// "Claude Code working", else who was here last and when: "Claude Code · 2 hours ago", "Codex +1 · yesterday".
    private var agentsText: String {
        if !agents.isEmpty {
            let working = agents.filter(\.working), list = working.isEmpty ? agents : working
            let tools = Set(list.map(\.tool)).sorted()
            return (tools.count == 1 ? tools[0] : "\(list.count) agents") + (working.isEmpty ? " idle" : " working")
        }
        guard let last = used.first else { return "None yet" }
        return last.tool + (used.count > 1 ? " +\(used.count - 1)" : "") + " · " + last.at.formatted(.relative(presentation: .named))
    }
    /// The last runs of the project's tests: running, failures, all passed, or not run.
    private var testsGlance: (text: String, tone: Tone?) {
        if tests.running.keys.contains(where: { $0 == root || $0.hasPrefix(root + "/") }) { return ("Running", .info) }
        let runs = tests.results(root)
        guard !runs.isEmpty else { return (noTests ? "None found" : "Not run yet", nil) }
        let failed = runs.reduce(0) { $0 + ($1.report?.failed ?? ($1.ok ? 0 : 1)) }
        if failed > 0 { return (failed == 1 ? "1 failed" : "\(failed) failed", .critical) }
        let passed = runs.reduce(0) { $0 + ($1.report?.passed ?? 0) }
        return (passed > 0 ? "\(passed) passed" : "Passed", .good)
    }
    /// A scheduled task whose last run failed.
    private var taskFailed: Bool { tasks.tasks(root).contains { t in tasks.last(t).map { !$0.ok && !$0.skipped } ?? false } }
    private var jobsText: String {
        let list = tasks.tasks(root)
        if taskFailed { return "A task failed" }
        guard let jobs else {
            if !python.isEmpty {
                if python.contains(where: { r in r.runners.contains { PythonJobs.part($0, folder: r.folder, in: model.stacks.stacks.first { $0.root == root }) == nil } }) { return "A worker isn't set up" }
                if python.contains(where: { !$0.unset.isEmpty }) { return "Settings not set" }
                let n = python.reduce(0) { $0 + $1.jobs.count }
                return n > 0 ? (n == 1 ? "1 timed job" : "\(n) timed jobs") : python.flatMap(\.runners).map(\.title).joined(separator: ", ")
            }
            return list.isEmpty ? "No scheduled tasks" : list.count == 1 ? "1 scheduled task" : "\(list.count) scheduled tasks"
        }
        if jobs.failed > 0 { return jobs.failed == 1 ? "1 failed" : "\(jobs.failed) failed" }
        return jobs.worker ? "Worker running" : jobs.atOnce ? "None failed" : "No worker running"
    }
    private var pythonTone: Tone? {
        guard !python.isEmpty else { return nil }
        let st = model.stacks.stacks.first { $0.root == root }
        let missing = python.contains { r in r.runners.contains { PythonJobs.part($0, folder: r.folder, in: st) == nil } }
        if missing || python.contains(where: { !$0.unset.isEmpty }) { return .warning }
        return .neutral
    }
    private var snapshotText: String {
        guard databases.contains(where: { $0.database != nil }) else { return "No database" }
        guard let s = snapshots else { return "…" }
        guard s.count > 0, let l = s.latest else { return "None yet" }
        return "\(s.count) · last \(l.formatted(.relative(presentation: .named)))"
    }
}

/// A tab with nothing to show yet, in a card like the tabs that have something.
struct ProjectTabEmpty<Actions: View>: View {
    let symbol: String, title: String, text: String
    @ViewBuilder var actions: Actions
    var body: some View {
        Empty(title: title, icon: symbol, text: text) { actions }
            .padding(.vertical, 20)
            .contentPanel(cornerRadius: Metrics.radius)
    }
}

/// The project's public links: how many, from which port, and whether their requests are recorded.
struct PublicLinksRow: View {
    @ObservedObject var shares: ShareStore
    /// Tunnels started outside Devtop (ngrok, cloudflared…), which the Overview card lists too.
    var tunnels: [Tunnel] = []
    let ports: [UInt16]
    let open: () -> Void
    var body: some View {
        let all = PublicLinks.links(tunnels, shares).filter { l in l.port.map(ports.contains) ?? false }
        let live = all.filter { $0.url != nil }.count, failed = all.contains { $0.problem != nil }
        GlanceRow(symbol: "globe", title: "Public links",
                  value: all.isEmpty ? "None" : live == all.count ? "\(live) public" : "\(live) of \(all.count) public",
                  tone: all.isEmpty ? nil : failed ? .warning : live > 0 ? .info : .neutral, action: open)
            .help(all.isEmpty ? "Share a port from Add › Public Link" : all.map { l in "\(l.hostname ?? l.url?.host ?? l.pending?.host ?? "starting") → :\(l.port ?? 0)" + (l.off ? " (off)" : "") }.joined(separator: "\n"))
    }
}
