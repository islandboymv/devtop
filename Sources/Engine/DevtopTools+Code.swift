import Foundation

extension DevtopTools {
    /// What a project's code says: the parts it has come to need, its repositories, and its CI/CD.
    static func codeTools(_ env: Env) -> [MCPTool] {
        let project: [String: any Sendable] = ["type": "string", "description": "The project's folder name, such as shop. Leave out to use the project the folder below is in."]
        let folder: [String: any Sendable] = ["type": "string", "description": "The folder you are working in; Devtop picks the project it belongs to."]
        let repo: [String: any Sendable] = ["type": "string", "description": "One of the project's repositories, by its folder (api). Leave out for all of them."]
        return [
            MCPTool("review_projects", "Compare saved projects with their code: background parts the code needs but the project lacks (a scheduler, a queue worker, a websocket server) and parts whose folder is gone. Use it after adding a schedule or a queue, and when something that should happen in the background doesn't. Changes nothing.",
                    properties: ["project": ["type": "string", "description": "One project. Leave out for all of them."]]) { a in try review(a, env) },
            MCPTool("add_missing_parts", "Add the parts review_projects found to a project, or note that one isn't needed so Devtop stops mentioning it. Tell the developer what a scheduler would run first: scheduled commands can change or delete data. Doesn't start them.",
                    changes: true, properties: ["project": project, "folder": folder,
                                                "part": ["type": "string", "description": "Only this part, as review_projects names it. Leave out for all."],
                                                "not_needed": ["type": "boolean", "description": "Don't add it; stop mentioning it."]]) { a in try addMissing(a, env) },
            MCPTool("git_status", "Each repository of a project: its branch, what is to push or pull, changed files, and the latest commit. In a monorepo, also which apps changed. Reads only what is on this Mac; nothing is fetched. For GitHub Actions and deploys, use ci_status.",
                    properties: ["project": project, "folder": folder]) { a in try gitStatus(a, env) },
            MCPTool("ci_status", "A project's CI/CD on GitHub: what runs now and the step it is on, how each workflow's latest run ended and where a failed one stopped, what other services (Vercel) said, and the branch's pull request; then where the project goes live (servers over SSH, Vercel, Railway, Fly, Firebase, Expo EAS…) and the public addresses its web server config serves. Use it after a push. Asks GitHub through the developer's gh.",
                    properties: ["project": project, "folder": folder, "repository": repo]) { a in try ciStatus(a, env) },
            MCPTool("read_ci_log", "What a GitHub Actions run printed: for a failed one the lines around what went wrong, for one still running the output of the steps that have ended so far (GitHub shares a step's output when it ends).",
                    properties: ["project": project, "folder": folder, "repository": repo,
                                 "run": ["type": "integer", "description": "The run's id from ci_status. Leave out for the latest failed run, or the one running now."]]) { a in try ciLog(a, env) },
        ]
    }

    // MARK: Parts

    static func missing(_ s: Stack, _ env: Env) -> [StackReview.Missing] {
        StackReview.missing(s, registry: env.registry(), taken: SavedPorts.others(env.stacks(), besides: s.root))
    }
    /// Said under start_project and list_projects, so nobody has to think of asking.
    static func missingNote(_ s: Stack, _ env: Env) -> String? {
        let m = missing(s, env)
        return m.isEmpty ? nil : "\(s.name) lacks \(m.map(\.part.name).joined(separator: ", ")): " + m.map(\.why).joined(separator: "; ") + ". add_missing_parts adds \(m.count == 1 ? "it" : "them"), once the developer agrees."
    }
    static func review(_ a: [String: Any], _ env: Env) throws -> String {
        let list = a.string("project") != nil ? [try stack(a, env)] : env.stacks().sorted { $0.name.lowercased() < $1.name.lowercased() }
        guard !list.isEmpty else { return "No projects are saved in Devtop." }
        let found = list.compactMap { s -> String? in
            let lines = missing(s, env).map { "  • needs \($0.part.name) (\($0.part.folder.isEmpty ? "" : $0.part.folder + ": ")\($0.part.command)): \($0.why)" }
                + StackReview.gone(s).map { "  • \($0.name): its folder \($0.folder) is gone. Change or remove it with update_project" }
            return lines.isEmpty ? nil : s.name + "\n" + lines.joined(separator: "\n")
        }
        guard !found.isEmpty else { return list.count == 1 ? "\(list[0].name) has every background part its code needs." : "All \(list.count) projects have every background part their code needs." }
        return found.joined(separator: "\n") + "\n\nadd_missing_parts adds them, or notes that one isn't needed."
    }
    static func addMissing(_ a: [String: Any], _ env: Env) throws -> String {
        let s = try stack(a, env)
        var m = missing(s, env)
        if let p = a.string("part") {
            m = m.filter { $0.part.name.lowercased() == p.lowercased() }
            if m.isEmpty { throw ToolFailure("\(s.name) isn't missing a part called \(p). review_projects says what is.") }
        }
        guard !m.isEmpty else { return "\(s.name) has every background part its code needs." }
        let skip = a.bool("not_needed")
        StackReview.apply(m, to: s.root, notNeeded: skip)
        let names = m.map(\.part.name).joined(separator: ", ")
        return skip ? "Devtop won't mention \(names) for \(s.name) again."
            : "Added to \(s.name):\n" + m.map { "  • \($0.part.name) · \($0.part.folder.isEmpty ? "" : $0.part.folder + ": ")\($0.part.command)" }.joined(separator: "\n") + "\nstart_project with part starts one now; otherwise they start with the project."
    }

    // MARK: Git

    static func states(_ a: [String: Any], _ env: Env) throws -> [GitState] {
        let root = try projectRoot(a, env), repos = GitRepo.find(root)
        var list = repos.compactMap { r in GitState.read(r, inner: repos.filter { $0.root != r.root }) }
        guard !list.isEmpty else { throw ToolFailure("\((root as NSString).lastPathComponent) isn't in a git repository.") }
        if let want = a.string("repository") {
            let names = list.map(\.repo.name)
            list = list.filter { $0.repo.name == want || ($0.repo.root as NSString).lastPathComponent == want }
            if list.isEmpty { throw ToolFailure("No repository called \(want). There is: \(names.joined(separator: ", ")).") }
        }
        return list
    }
    static func gitStatus(_ a: [String: Any], _ env: Env) throws -> String {
        try states(a, env).map { (s: GitState) -> String in
            var l = ["\(s.repo.name) — \(s.branch ?? "no branch checked out") · \(s.repo.root)"]
            if let o = s.operation { l.append("  a \(o.rawValue) is in progress") }
            if s.remotes.isEmpty { l.append("  no remote") }
            else if s.gone { l.append("  its remote branch is gone") }
            else if s.upstream == nil { l.append("  never pushed" + (s.unpublished > 0 ? ", \(s.unpublished) commits only on this Mac" : "")) }
            else {
                var counts: [String] = []
                if s.ahead > 0 { counts.append("\(s.ahead) to push") }
                if s.behind > 0 { counts.append("\(s.behind) to pull") }
                if counts.isEmpty { counts = ["in step with \(s.upstream ?? "its remote")"] }
                if let f = s.fetched { counts.append("as of \(f.formatted(date: .abbreviated, time: .shortened))") }
                l.append("  " + counts.joined(separator: ", "))
            }
            if s.files.isEmpty { l.append("  nothing to commit") }
            else {
                let shown = s.files.prefix(30).map(\.path).joined(separator: ", ")
                l.append("  \(s.files.count) changed: \(shown)" + (s.files.count > 30 ? " and \(s.files.count - 30) more" : ""))
            }
            if !s.apps.isEmpty, !s.files.isEmpty {
                let folders: [String] = s.apps.map(\.folder)
                var by: [String: Int] = [:]
                for f in s.files { by[GitApp.of(f.path, folders) ?? "", default: 0] += 1 }
                let each = by.sorted { $0.key < $1.key }.map { k, n -> String in (k.isEmpty ? "outside the apps" : k) + " \(n)" }
                l.append("  by app: " + each.joined(separator: ", "))
            }
            if s.stashes > 0 { l.append("  \(s.stashes) set aside (git stash)") }
            if let c = s.last { l.append("  last commit: \(c.subject) (\(c.date.formatted(date: .abbreviated, time: .shortened)))") }
            return l.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    // MARK: CI/CD

    private static func span(_ t: TimeInterval) -> String { let s = Int(t); return s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m \(s % 60)s" : "\(s / 3600)h \(s % 3600 / 60)m" }
    static func ciStatus(_ a: [String: Any], _ env: Env) throws -> String {
        let all = try states(a, env), on = all.filter { CIRepo($0.web) != nil }
        let root = try projectRoot(a, env)
        let targets = DeployTargets.find(root)
        let live = targets.isEmpty ? "" : "\nGoes live on (from its own files):\n" + targets.map { t in
            "  • \(t.name) · \(t.via)" + (t.addresses.isEmpty ? "" : " · serves " + t.addresses.joined(separator: ", "))
        }.joined(separator: "\n")
        guard !on.isEmpty else {
            if !live.isEmpty { return "None of its repositories is on GitHub, the only host whose CI/CD Devtop reads." + live }
            throw ToolFailure("None of its repositories is on GitHub, the only host whose CI/CD Devtop reads.")
        }
        return on.map { (s: GitState) -> String in
            let repo = CIRepo(s.web)!, head = "\(s.repo.name) (\(repo.path)), branch \(s.branch ?? "none")"
            do {
                let r = try CI.read(repo, branch: s.remoteBranch)
                guard !r.latest.isEmpty || !r.checks.isEmpty else { return head + "\n  nothing has run" }
                var l = [head]
                for c in r.latest {
                    var line = "  • \(c.workflow): \(c.state) · \(c.title) · \(c.branch) · \(c.started.formatted(date: .abbreviated, time: .shortened)), \(span(c.took)) · run \(c.id)"
                    if c.state == .running || c.state == .failed, let jobs = try? CI.jobs(repo, run: c.id) {
                        if c.state == .failed, let at = jobs.stopped { line += "\n      stopped at \(at); read_ci_log says why" }
                        else if let n = jobs.now { line += "\n      at \(n.text)" + (n.of > 0 ? ", step \(min(n.done + 1, n.of)) of \(n.of)" : "") + (r.usual(c.workflow).map { ", usually \(span($0)) in all" } ?? "") }
                    }
                    l.append(line)
                }
                l += r.checks.map { "  • \($0.name): \($0.state)" + ($0.detail.isEmpty ? "" : " · \($0.detail)") }
                if let p = r.pull { l.append("  pull request #\(p.number): \(p.title)\(p.draft ? " (draft)" : "")") }
                if s.ahead > 0 { l.append("  \(s.ahead) commits aren't pushed, so nothing above is about them") }
                return l.joined(separator: "\n")
            } catch { return head + "\n  " + error.localizedDescription }
        }.joined(separator: "\n") + live
    }
    static func ciLog(_ a: [String: Any], _ env: Env) throws -> String {
        let on = try states(a, env).compactMap { s in CIRepo(s.web).map { (s, $0) } }
        guard !on.isEmpty else { throw ToolFailure("None of its repositories is on GitHub, the only host whose CI/CD Devtop reads.") }
        var problem: Error?
        for (s, repo) in on {
            do {
                let id: Int
                if let run = a.int("run") { id = run }
                else {
                    let l = try CI.read(repo, branch: s.remoteBranch).latest
                    guard let run = l.first(where: { $0.state == .failed }) ?? l.first(where: { $0.state == .running }) else { continue }
                    id = run.id
                }
                let jobs = try CI.jobs(repo, run: id), bad = jobs.filter { $0.state == .failed }, going = jobs.filter { $0.state == .running }
                if bad.isEmpty, !going.isEmpty {
                    return "\(repo.path), run \(id), still running\n" + going.prefix(3).map { j in
                        "\n\(j.name):\n" + j.begun.suffix(5).map { x in
                            if x.state.active { return "— \(x.name): running\(x.started.map { " for \(span(max(0, -$0.timeIntervalSinceNow)))" } ?? "")" }
                            let l = x.number > 0 ? (try? CI.log(repo, job: j.id, step: x.number, limit: 40)) ?? [] : []
                            return (["— \(x.name): \(x.state)"] + l).joined(separator: "\n")
                        }.joined(separator: "\n")
                    }.joined(separator: "\n")
                }
                guard !bad.isEmpty else { return "No job of run \(id) failed." }
                return "\(repo.path), run \(id)\n" + (try bad.prefix(3).map { j in "\n\(j.name)" + ([j].stopped.map { ", at \($0)" } ?? "") + ":\n" + (try CI.log(repo, failed: j)).suffix(120).joined(separator: "\n") }.joined(separator: "\n"))
                    + (bad.count > 3 ? "\n\n\(bad.count - 3) more jobs failed." : "")
            } catch { problem = error } // the run may be another repository's
        }
        if let problem { throw problem }
        return "No workflow's latest run failed."
    }
}

extension StackReview {
    /// Adds the parts to the saved project, or remembers that they aren't needed.
    public static func apply(_ m: [Missing], to root: String, notNeeded: Bool = false) {
        StackFile.update { all in
            guard let i = all.firstIndex(where: { $0.root == root }) else { return }
            if notNeeded { all[i].notNeeded = Array(Set((all[i].notNeeded ?? []) + m.map(\.key))).sorted() }
            else { for x in m where !all[i].parts.contains(where: { $0.name == x.part.name }) { all[i].parts.append(x.part) } }
        }
    }
}
extension GitState {
    /// The branch's name on the remote; nil when it was never pushed.
    public var remoteBranch: String? {
        guard let u = upstream, !gone else { return nil }
        return remotes.first { u.hasPrefix($0 + "/") }.map { String(u.dropFirst($0.count + 1)) } ?? u
    }
}
