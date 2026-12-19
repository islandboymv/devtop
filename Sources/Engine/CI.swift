import Foundation

/// Where a run, a job, a step or another service's check stands.
public enum CIState: String, Sendable, Equatable {
    case queued, running, waiting, passed, failed, cancelled, skipped
    /// GitHub's status and conclusion as one.
    init(_ status: String?, _ conclusion: String?) {
        switch status ?? "" {
        case "completed":
            switch conclusion ?? "" {
            case "success", "neutral": self = .passed
            case "skipped", "stale": self = .skipped
            case "cancelled": self = .cancelled
            case "action_required": self = .waiting
            default: self = .failed // failure, timed_out, startup_failure
            }
        case "in_progress": self = .running
        case "waiting", "action_required": self = .waiting
        default: self = .queued // queued, requested, pending
        }
    }
    public var active: Bool { self == .queued || self == .running }
}

/// One run of a workflow.
public struct CIRun: Sendable, Equatable, Identifiable {
    public let id: Int
    public var workflow = "", title = "", branch = "", sha = "", event = "", actor = ""
    public var state = CIState.queued
    public var number = 0, attempt = 1
    public var started = Date(), updated = Date()
    public var url: URL?
    /// Dependabot and GitHub's own housekeeping, not a workflow somebody wrote for the project.
    public var automatic = false
    public init(id: Int, workflow: String = "", title: String = "", branch: String = "", sha: String = "", event: String = "", actor: String = "", state: CIState = .queued, number: Int = 0, attempt: Int = 1,
                started: Date = Date(), updated: Date = Date(), url: URL? = nil, automatic: Bool = false) {
        self.id = id; self.workflow = workflow; self.title = title; self.branch = branch; self.sha = sha; self.event = event; self.actor = actor; self.state = state; self.number = number
        self.attempt = attempt; self.started = started; self.updated = updated; self.url = url; self.automatic = automatic
    }
    /// How long it ran, or has been running. A run left waiting for approval (or queued) for more than a day is
    /// measured to when GitHub last touched it: months of waiting isn't a run time. GitHub also touches old runs
    /// long after they ended, so a span of days says nothing, and the list leaves it out.
    public var took: TimeInterval {
        let live = (state.active || state == .waiting) && Date().timeIntervalSince(started) < 86_400
        return max(0, (live ? Date() : updated).timeIntervalSince(started))
    }
}
/// What another service said about a commit: Vercel, Netlify, CircleCI…
public struct CICheck: Sendable, Equatable, Identifiable {
    public let name: String, state: CIState, detail: String, url: URL?
    public var id: String { name }
    public init(name: String, state: CIState, detail: String = "", url: URL? = nil) { self.name = name; self.state = state; self.detail = detail; self.url = url }
}
public struct CIJob: Sendable, Equatable, Identifiable {
    public struct Step: Sendable, Equatable { public let name: String, state: CIState; public let took: TimeInterval?
        /// GitHub's number for it, which its log is asked by; 0 when not known.
        public let number: Int, started: Date?
        public init(name: String, state: CIState, took: TimeInterval? = nil, number: Int = 0, started: Date? = nil) { self.name = name; self.state = state; self.took = took; self.number = number; self.started = started } }
    public let id: Int, name: String, state: CIState, steps: [Step], took: TimeInterval?, url: URL?
    public init(id: Int, name: String, state: CIState, steps: [Step] = [], took: TimeInterval? = nil, url: URL? = nil) { self.id = id; self.name = name; self.state = state; self.steps = steps; self.took = took; self.url = url }
}
extension CIJob {
    /// The steps that have begun, up to the one that failed: what a log of the job shows.
    public var begun: [Step] {
        let l = steps.filter { ![.queued, .skipped, .waiting].contains($0.state) }
        return l.firstIndex { $0.state == .failed }.map { Array(l[...$0]) } ?? l
    }
    /// Steps whose output can be read and hasn't been. GitHub shares a step's output when it ends, also while the job goes on.
    public func unread(_ known: Set<Int>, last: Int = 8) -> [Step] {
        begun.filter { $0.number > 0 && !$0.state.active }.suffix(last).filter { !known.contains($0.number) }
    }
}
extension [CIJob] {
    /// What a run is doing: "Unit tests › Run npm test", and how many of its known steps are done.
    public var now: (text: String, done: Int, of: Int)? {
        guard let j = first(where: { $0.state == .running }) else { return nil }
        let step = j.steps.first { $0.state == .running } ?? j.steps.first { $0.state == .queued }
        return (step.map { count > 1 ? "\(j.name) › \($0.name)" : $0.name } ?? j.name, j.steps.filter { ![.running, .queued].contains($0.state) }.count, j.steps.count)
    }
    /// Where it went wrong: "deploy › Run the deploy script".
    public var stopped: String? {
        guard let j = first(where: { $0.state == .failed }) else { return nil }
        return j.steps.first { $0.state == .failed }.map { count > 1 ? "\(j.name) › \($0.name)" : $0.name } ?? j.name
    }
}
public struct CIPull: Sendable, Equatable { public let number: Int, title: String, draft: Bool, url: URL?
    public init(number: Int, title: String, draft: Bool, url: URL?) { self.number = number; self.title = title; self.draft = draft; self.url = url } }

/// A repository's CI/CD as its host last told it.
public struct CIReport: Sendable, Equatable {
    /// The branch on the remote; nil when yours isn't there yet.
    public var branch: String?
    public var runs: [CIRun] = []
    public var checks: [CICheck] = []
    public var pull: CIPull?
    public var at = Date()
    public init(branch: String? = nil, runs: [CIRun] = [], checks: [CICheck] = [], pull: CIPull? = nil) { self.branch = branch; self.runs = runs; self.checks = checks; self.pull = pull }

    /// Each workflow's newest run on the branch.
    public var current: [CIRun] {
        guard let branch else { return [] }
        var seen = Set<String>()
        return runs.filter { !$0.automatic && $0.branch == branch && $0.event != "pull_request_target" && seen.insert($0.workflow).inserted }
    }
    /// The branch in one word: failed when anything failed, else running, else waiting, else passed. Nil with nothing to say.
    public var state: CIState? {
        let all = current.map(\.state) + checks.map(\.state)
        for s in [CIState.failed, .running, .queued, .waiting, .passed, .cancelled] where all.contains(s) { return s == .queued ? .running : s }
        return nil
    }
    /// What a project's page shows: everything running now, then each workflow's newest run, on your branch when it has
    /// one there. Failed ones come before the rest.
    public var latest: [CIRun] {
        let own = runs.filter { !$0.automatic }, active = own.filter { $0.state.active || $0.state == .waiting && $0.branch == branch }
        var seen = Set(active.map(\.workflow))
        let here = current.filter { seen.insert($0.workflow).inserted }
        // Workflows for other branches or for releases show where they last ran.
        let elsewhere = own.filter { seen.insert($0.workflow).inserted }
        return active + here.filter { $0.state == .failed } + here.filter { $0.state != .failed } + elsewhere
    }
    /// How long a workflow usually takes: the middle of its last passes. Nil until it has passed twice.
    public func usual(_ workflow: String) -> TimeInterval? {
        let t = runs.filter { $0.workflow == workflow && $0.state == .passed }.prefix(9).map(\.took).sorted()
        return t.count < 2 ? nil : t[t.count / 2]
    }
    public var failing: [String] { current.filter { $0.state == .failed }.map(\.workflow) + checks.filter { $0.state == .failed }.map(\.name) }
}

public struct CIProblem: LocalizedError, Equatable, Sendable {
    public enum Kind: Sendable { case noTool, signIn, notFound, offline, limit, gone, unsupported, other }
    public let kind: Kind, title: String, detail: String
    public init(_ kind: Kind, _ title: String, _ detail: String) { self.kind = kind; self.title = title; self.detail = detail }
    public var errorDescription: String? { title + " " + detail }
}

/// A repository on GitHub, or on a company's own GitHub server.
public struct CIRepo: Sendable, Hashable {
    public let host: String, path: String
    public init?(_ web: URL?) {
        guard let web, var h = web.host?.lowercased() else { return nil }
        // "github.com-work" is an SSH alias people use to keep two accounts apart.
        if h == "ssh.github.com" || h == "www.github.com" || h.hasPrefix("github.com-") { h = "github.com" }
        let p = web.path.split(separator: "/")
        guard p.count == 2, p.allSatisfy({ $0 != ".." && $0 != "." }) else { return nil } // a GitLab group can be deeper
        host = h; path = p.joined(separator: "/")
    }
    /// Where the runs are on the web, for hosts this doesn't read too.
    public static func page(_ web: URL) -> URL {
        let h = web.host ?? ""
        return web.appendingPathComponent(h.contains("gitlab") ? "-/pipelines" : h.contains("bitbucket") ? "pipelines" : "actions")
    }
}

/// Reads GitHub Actions through GitHub's own `gh`, with the account it is signed in to. Devtop never sees the token.
public enum CI {
    nonisolated(unsafe) static var tool: String?? // tests put their own here
    public static var binary: String? {
        if let tool { return tool }
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin"] + (AgentCLI.loginPath ?? "").split(separator: ":").map(String.init)
        return dirs.map { $0 + "/gh" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// A workflow file in the repository: without one, and nothing told by the host, there is no CI/CD to show.
    public static func hasWorkflows(_ root: String) -> Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: root + "/.github/workflows")) ?? []).contains { $0.hasSuffix(".yml") || $0.hasSuffix(".yaml") }
    }

    // MARK: Reading

    /// The runs and, for the branch, what other services say and its pull request. `brief` asks only about the branch.
    public static func read(_ repo: CIRepo, branch: String?, brief: Bool = false) throws -> CIReport {
        struct Runs: Decodable { let workflowRuns: [Run] }
        struct Run: Decodable { let id: Int, name: String?, displayTitle: String?, headBranch: String?, headSha: String, event: String, status: String?, conclusion: String?
            let runNumber: Int, runAttempt: Int?, createdAt: Date, runStartedAt: Date?, updatedAt: Date, htmlUrl: String, path: String?, actor: Actor?
            struct Actor: Decodable { let login: String } }
        func runs(_ query: String) throws -> [CIRun] {
            try get(repo, "actions/runs?\(query)", Runs.self).workflowRuns.map { r in
                let auto = r.event == "dynamic" || r.path?.hasPrefix("dynamic/") == true
                return CIRun(id: r.id, workflow: auto ? (r.path?.contains("dependabot") == true || r.actor?.login == "dependabot[bot]" ? "Dependabot" : "GitHub") : r.name ?? "Workflow", title: r.displayTitle ?? "", branch: r.headBranch ?? "", sha: r.headSha, event: r.event,
                             actor: r.actor?.login ?? "", state: CIState(r.status, r.conclusion), number: r.runNumber, attempt: r.runAttempt ?? 1,
                             started: (r.runAttempt ?? 1) > 1 ? r.runStartedAt ?? r.createdAt : r.createdAt, updated: r.updatedAt, url: URL(string: r.htmlUrl), automatic: auto)
            }
        }
        var out = CIReport(branch: branch)
        if !brief { out.runs = try runs("per_page=60") }
        guard let branch else { return out }
        // Dependabot alone can fill the newest page, so the branch's own pushes are asked for as well.
        let mine = try runs("per_page=\(brief ? 20 : 40)&branch=\(escape(branch))")
        let known = Set(out.runs.map(\.id))
        out.runs = (out.runs + mine.filter { !known.contains($0.id) }).sorted { $0.started > $1.started }

        struct Status: Decodable { let statuses: [One]; struct One: Decodable { let context: String, state: String, description: String?, targetUrl: String? } }
        struct Checks: Decodable { let checkRuns: [One]; struct One: Decodable { let name: String, status: String, conclusion: String?, htmlUrl: String?, app: App?, output: Output? }
            struct App: Decodable { let slug: String?, name: String? }; struct Output: Decodable { let title: String? } }
        var seen = Set<String>()
        // A token without access to one of these still has the runs.
        for s in (try? get(repo, "commits/\(escape(branch))/status", Status.self))?.statuses ?? [] where seen.insert(s.context).inserted {
            out.checks.append(CICheck(name: s.context, state: s.state == "success" ? .passed : s.state == "pending" ? .running : .failed, detail: s.description ?? "", url: s.targetUrl.flatMap(URL.init(string:))))
        }
        for c in (try? get(repo, "commits/\(escape(branch))/check-runs?per_page=100", Checks.self))?.checkRuns ?? [] where c.app?.slug != "github-actions" {
            let name = c.app?.name.map { $0 == c.name ? $0 : "\($0): \(c.name)" } ?? c.name
            if seen.insert(name).inserted { out.checks.append(CICheck(name: name, state: CIState(c.status, c.conclusion), detail: c.output?.title ?? "", url: c.htmlUrl.flatMap(URL.init(string:)))) }
        }
        if !brief {
            struct Pull: Decodable { let number: Int, title: String, draft: Bool?, htmlUrl: String }
            let owner = repo.path.split(separator: "/")[0]
            if let p = (try? get(repo, "pulls?state=open&per_page=1&head=\(escape("\(owner):\(branch)"))", [Pull].self))?.first { out.pull = CIPull(number: p.number, title: p.title, draft: p.draft ?? false, url: URL(string: p.htmlUrl)) }
        }
        return out
    }

    public static func jobs(_ repo: CIRepo, run: Int) throws -> [CIJob] {
        struct Jobs: Decodable { let jobs: [Job] }
        struct Job: Decodable { let id: Int, name: String, status: String, conclusion: String?, startedAt: Date?, completedAt: Date?, htmlUrl: String?, steps: [Step]? }
        struct Step: Decodable { let name: String, status: String, conclusion: String?, number: Int?, startedAt: Date?, completedAt: Date? }
        func took(_ a: Date?, _ b: Date?) -> TimeInterval? { a.flatMap { a in b.map { max(0, $0.timeIntervalSince(a)) } } }
        return try get(repo, "actions/runs/\(run)/jobs?per_page=100", Jobs.self).jobs.map { j in
            CIJob(id: j.id, name: j.name, state: CIState(j.status, j.conclusion), steps: (j.steps ?? []).map { .init(name: $0.name, state: CIState($0.status, $0.conclusion), took: took($0.startedAt, $0.completedAt), number: $0.number ?? 0, started: $0.startedAt) },
                  took: took(j.startedAt, j.completedAt), url: j.htmlUrl.flatMap(URL.init(string:)))
        }
    }

    /// The lines of a job's log around what went wrong. When GitHub no longer has the log, the errors it noted.
    public static func log(_ repo: CIRepo, job: Int) throws -> [String] {
        do { return failing(String(decoding: try call(repo, ["repos/\(repo.path)/actions/jobs/\(job)/logs"], timeout: 60), as: UTF8.self)) }
        catch let p as CIProblem where p.kind == .gone || p.kind == .notFound {
            struct Note: Decodable { let path: String?, startLine: Int?, annotationLevel: String?, message: String? }
            let notes = ((try? get(repo, "check-runs/\(job)/annotations", [Note].self)) ?? []).filter { $0.annotationLevel == "failure" }.compactMap(\.message)
            guard !notes.isEmpty else { throw CIProblem(.gone, "GitHub no longer has this log.", "Logs are deleted after a while. Run it again to get a new one.") }
            return ["GitHub no longer has the full log. It noted:", ""] + notes.flatMap { $0.components(separatedBy: "\n") }
        }
    }
    /// Why a job failed, from its failed step, which is there before the job's whole log is.
    public static func log(_ repo: CIRepo, failed j: CIJob) throws -> [String] {
        if let n = j.steps.first(where: { $0.state == .failed })?.number, n > 0, let t = try? stepText(repo, j.id, n) { let l = failing(t); if !l.isEmpty { return l } }
        return try log(repo, job: j.id)
    }
    /// What one finished step printed, also while its job is still running. Its last lines when it is long.
    public static func log(_ repo: CIRepo, job: Int, step: Int, limit: Int = 200) throws -> [String] {
        let l = plain(clean(try stepText(repo, job, step))[...]).trimmed
        return l.count > limit ? ["… \(l.count - limit) earlier lines"] + l.suffix(limit) : l
    }
    private static func stepText(_ repo: CIRepo, _ job: Int, _ step: Int) throws -> String {
        String(decoding: try call(repo, ["repos/\(repo.path)/actions/jobs/\(job)/steps/\(step)/logs"], timeout: 40), as: UTF8.self)
    }
    /// From the start of the step that failed to its error, without timestamps, colours and GitHub's markers.
    static func failing(_ log: String, limit: Int = 200) -> [String] {
        let lines = clean(log)
        var from = 0, to = lines.count
        if let first = lines.firstIndex(where: { $0.hasPrefix("##[error]") }) {
            // A step's errors may be many; the ones after its last belong to the cleaning up.
            to = first + 1
            while to < lines.count, !lines[to].hasPrefix("##[group]Run "), !lines[to].hasPrefix("Post job cleanup"), to - first < 60 { to += 1 }
            from = lines[..<first].lastIndex { $0.hasPrefix("##[group]Run ") } ?? 0
        }
        return plain(lines[from..<to]).suffix(limit).map { $0 }.trimmed
    }
    private static func clean(_ log: String) -> [String] {
        let stamp = #/^\x{FEFF}?\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+Z ?/#, colour = #/\x{1B}(?:\[[0-?]*[ -\/]*[@-~]|\][^\x{07}\x{1B}]*(?:\x{07}|\x{1B}\\)?|.)|[\x{00}-\x{08}\x{0B}-\x{1F}\x{7F}]/#
        return log.split(omittingEmptySubsequences: false) { $0.isNewline }.map { String($0).replacing(stamp, with: "").replacing(colour, with: "") }
    }
    private static func plain(_ lines: ArraySlice<String>) -> [String] {
        lines.compactMap { l -> String? in
            if l.hasPrefix("##[endgroup]") { return nil }
            for (a, b) in [("##[error]", "Error: "), ("##[warning]", "Warning: "), ("##[group]", ""), ("##[command]", "$ "), ("##[debug]", "")] where l.hasPrefix(a) { return b + l.dropFirst(a.count) }
            return l
        }
    }

    // MARK: Doing

    public enum Action: Sendable { case rerunFailed, rerun, cancel }
    public static func act(_ repo: CIRepo, run: Int, _ a: Action) throws {
        _ = try call(repo, ["-X", "POST", "repos/\(repo.path)/actions/runs/\(run)/" + (a == .cancel ? "cancel" : a == .rerun ? "rerun" : "rerun-failed-jobs")])
    }

    // MARK: gh

    static func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? s }
    private static func get<T: Decodable>(_ repo: CIRepo, _ path: String, _: T.Type) throws -> T {
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; d.dateDecodingStrategy = .iso8601
        do { return try d.decode(T.self, from: call(repo, ["repos/\(repo.path)/\(path)"])) }
        catch let p as CIProblem { throw p }
        catch { throw CIProblem(.other, "GitHub's answer couldn't be read.", "\(error)") }
    }
    static func call(_ repo: CIRepo, _ args: [String], timeout: Double = 25) throws -> Data {
        guard let gh = binary else { throw CIProblem(.noTool, "GitHub's command line tool isn't installed.", "Devtop reads GitHub through gh, so it never handles your password or a token.") }
        var env = GitCLI.environment(reading: true)
        env["GH_PROMPT_DISABLED"] = "1"; env["GH_NO_UPDATE_NOTIFIER"] = "1"; env["NO_COLOR"] = "1"; env["GH_PAGER"] = "cat"; env["GH_REPO"] = nil; env["GH_HOST"] = nil; env["GH_DEBUG"] = nil
        let colours = "--allow-escape-sequences", isLog = args.last?.hasSuffix("/logs") == true
        // Once this gh is known to want the word, a log isn't asked for twice.
        if isLog, wantsWord.has(gh) { let r = GitCLI.launch(gh, ["api", "--hostname", repo.host, colours] + args, environment: env, timeout: timeout); if r.ok { return r.data }; throw problem(r, repo) }
        var r = GitCLI.launch(gh, ["api", "--hostname", repo.host] + args, environment: env, timeout: timeout)
        // Newer versions of gh hold back a log with colours in it unless told it's wanted; older ones don't know the word.
        if !r.ok, r.err.contains(colours) { wantsWord.add(gh); r = GitCLI.launch(gh, ["api", "--hostname", repo.host, colours] + args, environment: env, timeout: timeout) }
        guard !r.ok else { return r.data }
        throw problem(r, repo)
    }
    private static let wantsWord = Tools()
    private final class Tools: @unchecked Sendable {
        private let lock = NSLock(); private var known = Set<String>()
        func has(_ t: String) -> Bool { lock.withLock { known.contains(t) } }
        func add(_ t: String) { lock.withLock { _ = known.insert(t) } }
    }
    static func problem(_ r: GitCLI.Output, _ repo: CIRepo) -> CIProblem {
        let e = r.err.lowercased()
        if r.timedOut || ["error connecting", "dial tcp", "no such host", "timeout", "network is unreachable", "connection re"].contains(where: e.contains) { return CIProblem(.offline, "GitHub didn't answer.", "Check the connection and try again.") }
        if e.contains("gh auth login") || e.contains("http 401") || e.contains("not logged") {
            return repo.host == "github.com" ? CIProblem(.signIn, "gh isn't signed in to GitHub.", "Sign in once in Terminal and Devtop can read your runs.")
                : CIProblem(.unsupported, "Devtop reads CI/CD from GitHub.", "\(repo.host) isn't a GitHub server gh is signed in to.")
        }
        if e.contains("rate limit") { return CIProblem(.limit, "GitHub asks to slow down.", "It allows a number of questions an hour. It works again within the hour.") }
        if e.contains("http 410") { return CIProblem(.gone, "GitHub no longer has this.", "") }
        if e.contains("http 404") { return CIProblem(.notFound, "GitHub doesn't show \(repo.path) to this account.", "The account gh is signed in to can't see it, or it was moved. `gh auth switch` changes the account.") }
        if e.contains("http 403") { return CIProblem(.other, "GitHub refused.", r.err.replacingOccurrences(of: "gh: ", with: "")) }
        return CIProblem(.other, "GitHub couldn't do that.", r.err.replacingOccurrences(of: "gh: ", with: ""))
    }
}

private extension Array where Element == String {
    var trimmed: [String] {
        let blank: (String) -> Bool = { $0.allSatisfy(\.isWhitespace) }
        return Array(reversed().drop(while: blank).reversed().drop(while: blank))
    }
}
