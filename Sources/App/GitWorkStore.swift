import AppKit
import Engine
import SwiftUI

/// Git for projects: where each of their repositories stands, what is being done to it, and what the last thing done
/// left to do. Reads only what a screen asks for; changes only what a button was pressed for.
@MainActor final class GitWorkStore: ObservableObject {
    static let shared = GitWorkStore()

    struct Busy { let label: String, since = Date(), cancel: GitCancel }
    /// What the last action came to, shown until the next one or until it's closed.
    struct Note { let tone: Tone, title: String, text: String; var problem: GitProblem? }
    /// After a pull or a switch: what the project needs before it runs the new code.
    struct After { let title: String; var items: [Item]; var restart: [String]
        struct Item: Identifiable { let what: GitFollowUp; var state = State.waiting; var id: String { what.id } }
        enum State: Equatable { case waiting, working, done, failed(String) } }

    /// What syncing last did to a repository, shown on its row: "Nothing new", "Pulled 3 commits", or why it didn't work.
    struct Synced { let text: String, tone: Tone, at = Date() }

    @Published private(set) var states: [String: [GitState]] = [:]   // by project
    @Published private(set) var shapes: [String: GitShape] = [:]     // by project
    @Published private(set) var synced: [String: Synced] = [:]
    @Published private(set) var busy: [String: Busy] = [:]           // by repository, like the rest
    @Published private(set) var notes: [String: Note] = [:]
    @Published private(set) var after: [String: After] = [:]
    @Published var drafts: [String: String] = [:]
    /// Files ticked or unticked by hand; the rest follow `ticked`.
    @Published var choices: [String: [String: Bool]] = [:]
    /// Not published: nothing shows it, and it changes twice for every project in the list.
    private(set) var reading: Set<String> = []
    private var readAt: [String: Date] = [:]
    /// Counts each repository's actions, to tell whether one ran while it was being read.
    private var turns: [String: Int] = [:]
    /// Fetching or pulling everything: how far along.
    @Published private(set) var sweep: (done: Int, of: Int)?
    @Published var sweepNote: Note?
    /// The project the last "everything" was about; nil when it was all of them.
    @Published private(set) var sweepProject: String?

    /// Blocking work off the main thread and off Swift's small pool, which a slow remote would hold up.
    nonisolated static func away<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: body()) } }
    }

    // MARK: Reading

    func refresh(_ project: String) async {
        if Demo.on { if states[project] == nil { states[project] = GitDemo.states(project); shapes[project] = GitDemo.shape(project) }; return }
        guard !reading.contains(project) else { return }
        reading.insert(project); defer { reading.remove(project) }
        let was = turns
        let (s, shape) = await Self.away { let repos = GitRepo.find(project); return (repos.compactMap { GitState.read($0, inner: repos) }, GitShape.read(project, repos: repos)) }
        readAt[project] = Date()
        if shapes[project] != shape { shapes[project] = shape }
        // A repository something was changing meanwhile keeps what was known: the action reads it again when it's done.
        let old = states[project] ?? []
        let now = s.compactMap { n in busy[n.id] == nil && turns[n.id] == was[n.id] ? n : old.first { $0.id == n.id } ?? n }
        if states[project] != now { states[project] = now }
    }
    /// Reads many projects a few at a time. Each shows as soon as it is known.
    func refresh(all projects: [String]) async {
        // Coming straight back to the list: what was read seconds ago still stands.
        let projects = projects.filter { p in readAt[p].map { -$0.timeIntervalSinceNow > 5 } ?? true }
        await withTaskGroup(of: Void.self) { g in
            var rest = projects[...]
            for _ in 0..<6 { if let p = rest.popFirst() { g.addTask { await self.refresh(p) } } }
            while await g.next() != nil { if let p = rest.popFirst() { g.addTask { await self.refresh(p) } } }
        }
    }
    func clear() { readAt = [:]; states = [:]; shapes = [:]; synced = [:]; notes = [:]; after = [:]; choices = [:]; sweepNote = nil }
    func state(_ repo: String) -> GitState? { states.values.lazy.flatMap { $0 }.first { $0.id == repo } }

    // MARK: What will be committed

    /// Everything changed, except what looks private or can't be committed here. When some files are already staged, those.
    /// `app` keeps to one app of a monorepo.
    func ticked(_ s: GitState, app: String? = nil) -> [GitFile] {
        let staged = s.files.contains(where: \.staged), by = choices[s.id] ?? [:]
        return s.files.filter { f in (app == nil || GitApp.of(f.path, s.apps.map(\.folder)) == app) && f.blocked == nil && f.kind != .conflicted && (by[f.path] ?? (staged ? f.staged : f.warning == nil)) }
    }
    func tick(_ s: GitState, _ files: [GitFile], _ on: Bool) { for f in files where f.blocked == nil { choices[s.id, default: [:]][f.path] = on } }

    // MARK: Doing

    /// Runs one action on a repository at a time, then reads the project again.
    private func act(_ s: GitState, _ project: String, _ label: String, quiet: Bool = false, _ body: @escaping @Sendable (GitCancel) throws -> (note: (String, String)?, moved: GitWork.Pulled?)) async -> Bool {
        guard busy[s.id] == nil else { return false }
        if Demo.on { notes[s.id] = Note(tone: .info, title: "Demo mode", text: "Nothing is changed here."); return false }
        let cancel = GitCancel()
        busy[s.id] = Busy(label: label, cancel: cancel); turns[s.id, default: 0] += 1; notes[s.id] = nil
        let r = await Self.away { Result { try body(cancel) } }
        busy[s.id] = nil; synced[s.id] = nil
        var ok = false
        switch r {
        case .success(let v):
            ok = true
            if let n = v.note, !quiet { notes[s.id] = Note(tone: .good, title: n.0, text: n.1) }
            if let n = v.note, ["Pulling…", "Pushing…", "Merging…"].contains(label) { synced[s.id] = Synced(text: n.0, tone: .good) }
            if case .moved(let from, let to, _)? = v.moved {
                let repo = s.repo
                after[s.id] = After(title: label, items: await Self.away { GitFollowUp.find(repo, from: from, to: to) }.map { After.Item(what: $0) }, restart: [])
            }
        case .failure(let e):
            let p = e as? GitProblem ?? GitProblem(.other, "It didn't work.", e.localizedDescription)
            notes[s.id] = Note(tone: p.kind == .cancelled ? .neutral : .warning, title: p.title, text: p.detail, problem: p)
            if ["Fetching…", "Pulling…", "Pushing…", "Merging…"].contains(label) { synced[s.id] = Synced(text: Self.short(p), tone: .warning) }
        }
        while reading.contains(project) { try? await Task.sleep(for: .milliseconds(30)) } // one begun before this ended is out of date
        await refresh(project)
        if ok, label == "Fetching…" { synced[s.id] = Self.news(state(s.id)) }
        return ok
    }
    func stop(_ repo: String) { busy[repo]?.cancel.cancel() }
    func dismiss(_ repo: String) { notes[repo] = nil }
    func dismissAfter(_ repo: String) { after[repo] = nil }
    private func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }

    func commit(_ s: GitState, _ project: String, staged: Bool, push: Bool, app: String? = nil) {
        let files = ticked(s, app: app), message = (drafts[s.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines), repo = s.repo
        guard !message.isEmpty else { return }
        let n = staged ? s.files.filter(\.staged).count : files.count, branch = s.branch ?? ""
        Task {
            let ok = await act(s, project, "Committing…") { c in
                if staged { try GitWork.commitStaged(repo, message: message, cancel: c) } else { try GitWork.commit(repo, files: files, message: message, cancel: c) }
                return (("Committed \(n) \(n == 1 ? "file" : "files") to \(branch)", message.split(separator: "\n").first.map(String.init) ?? ""), nil)
            }
            guard ok else { return }
            drafts[s.id] = nil; choices[s.id] = nil
            if push, let now = state(s.id) { self.push(now, project) }
        }
    }
    func fetch(_ s: GitState, _ project: String) {
        let repo = s.repo
        Task { _ = await act(s, project, "Fetching…") { c in
            let failed = try GitWork.fetch(repo, cancel: c)
            return (failed.isEmpty ? ("Up to date with the remote's news", "Nothing in your files changed.") : ("Fetched", "These remotes didn't answer: \(failed.joined(separator: ", "))."), nil)
        } }
    }
    func pull(_ s: GitState, _ project: String, merge: Bool = false) {
        let repo = s.repo
        Task { _ = await act(s, project, merge ? "Merging…" : "Pulling…") { c in
            let r = merge ? try GitWork.mergeUpstream(repo) : try GitWork.pull(repo, cancel: c)
            if case .moved(_, _, let n) = r { return ((merge ? "Merged \(n) \(n == 1 ? "commit" : "commits")" : "Pulled \(n) \(n == 1 ? "commit" : "commits")", merge ? "Push when you're ready to share the result." : ""), r) }
            return (("Already up to date", "The remote has nothing new."), nil)
        } }
    }
    func push(_ s: GitState, _ project: String, remote: String? = nil) {
        let repo = s.repo
        Task {
            let ok = await act(s, project, "Pushing…") { c in
                let t = try GitWork.push(repo, remote: remote, cancel: c)
                return ((t.existing ? "Pushed to \(t.remote)/\(t.branch)" : "Published \(t.branch) to \(t.remote)", ""), nil)
            }
            if ok, let now = state(s.id) { CIStore.shared.watch(now, project) }
        }
    }
    func move(_ s: GitState, _ project: String, label: String, _ body: @escaping @Sendable () throws -> GitWork.Pulled) async -> Bool {
        after[s.id] = nil
        return await act(s, project, label, quiet: true) { _ in (nil, try body()) }
    }
    func perform(_ s: GitState, _ project: String, label: String, done: (String, String)?, _ body: @escaping @Sendable () throws -> Void) async -> Bool {
        await act(s, project, label) { _ in try body(); return (done, nil) }
    }
    func undoCommit(_ s: GitState, _ project: String) {
        let repo = s.repo
        Task {
            let box = Draft()
            if await act(s, project, "Taking back the commit…", { _ in box.text = try GitWork.undoLastCommit(repo); return (("Commit taken back", "Its changes are on Changes again, with its message."), nil) }) {
                if (drafts[s.id] ?? "").isEmpty { drafts[s.id] = box.text }
            }
        }
    }
    private final class Draft: @unchecked Sendable { var text = "" }

    // MARK: After a pull or switch

    func run(_ repo: String, _ item: After.Item) async {
        guard let i = after[repo]?.items.firstIndex(where: { $0.id == item.id }), let cmd = item.what.command else { return }
        after[repo]?.items[i].state = .working
        let folder = item.what.folder, full = Runtimes.shellPrefix(for: folder) + cmd
        let err = await Self.away { HealthCard.shell(full, in: folder) }
        guard let j = after[repo]?.items.firstIndex(where: { $0.id == item.id }) else { return }
        after[repo]?.items[j].state = err.map { .failed(String($0.suffix(220))) } ?? .done
    }

    // MARK: Everything at once

    /// Asks every repository's remote for news, a few at a time.
    func fetchAll(_ list: [(project: String, state: GitState)], of project: String? = nil) {
        sweepAll(list.filter { !$0.state.remotes.isEmpty && busy[$0.state.id] == nil }, verb: "Fetched", of: project) { r, c in _ = try GitWork.fetch(r, timeout: 45, cancel: c) }
    }
    /// Pulls the ones that only need to move up: nothing changed here, no commits of their own.
    func pullAll(_ list: [(project: String, state: GitState)], of project: String? = nil) {
        sweepAll(list.filter { Self.pullable($0.state) && busy[$0.state.id] == nil }, verb: "Pulled", of: project) { r, c in _ = try GitWork.pull(r, cancel: c) }
    }
    static func pullable(_ s: GitState) -> Bool { s.behind > 0 && s.ahead == 0 && s.files.isEmpty && s.elsewhere == 0 && s.operation == nil && s.branch != nil }
    /// Pushes the ones whose branch is already on the remote and only has commits to add.
    func pushAll(_ list: [(project: String, state: GitState)], of project: String?) {
        sweepAll(list.filter { Self.pushable($0.state) && busy[$0.state.id] == nil }, verb: "Pushed", of: project) { r, c in try GitWork.push(r, cancel: c) }
    }
    static func pushable(_ s: GitState) -> Bool { s.ahead > 0 && s.behind == 0 && s.upstream != nil && !s.gone && s.operation == nil && s.branch != nil }
    private static func short(_ p: GitProblem) -> String { p.title.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
    private static func news(_ s: GitState?) -> Synced { Synced(text: s.map { $0.behind > 0 ? "\($0.behind) new to pull" : "Nothing new" } ?? "Checked", tone: (s?.behind ?? 0) > 0 ? .info : .good) }
    private func sweepAll(_ list: [(project: String, state: GitState)], verb: String, of project: String?, _ body: @escaping @Sendable (GitRepo, GitCancel) throws -> Void) {
        guard sweep == nil, !list.isEmpty else { return }
        sweepProject = project
        if Demo.on { sweepNote = Note(tone: .info, title: "Demo mode", text: "Nothing is fetched here."); return }
        sweep = (0, list.count); sweepNote = nil
        Task {
            let lanes = Lanes(list)
            await withTaskGroup(of: Void.self) { g in
                for _ in 0..<5 { g.addTask { await self.lane(lanes, verb, body) } }
            }
            let failed = lanes.failed
            sweep = nil
            let ok = list.count - failed.count
            sweepNote = Note(tone: failed.isEmpty ? .good : .warning, title: "\(verb) \(plural(ok, "repository", "repositories"))" + (failed.isEmpty ? "" : ", \(failed.count) didn't work"),
                             text: failed.isEmpty ? (verb == "Pulled" ? "Each one's new commits are in its History." : verb == "Pushed" ? "Their remotes have everything you committed." : self.newsLine(list)) : failed.sorted().joined(separator: "\n"))
        }
    }
    private func newsLine(_ list: [(project: String, state: GitState)]) -> String {
        let new = list.compactMap { state($0.state.id) }.filter { $0.behind > 0 }
        return new.isEmpty ? "Nothing new on any remote." : "\(plural(new.reduce(0) { $0 + $1.behind }, "new commit")) to pull in \(new.count == 1 ? "one of them" : "\(new.count) of them"). Nothing in your files changed."
    }
    @MainActor private final class Lanes {
        var rest: ArraySlice<(project: String, state: GitState)>, failed: [String] = []
        init(_ l: [(project: String, state: GitState)]) { rest = l[...] }
    }
    /// Takes one repository after another until none is left.
    private func lane(_ l: Lanes, _ verb: String, _ body: @escaping @Sendable (GitRepo, GitCancel) throws -> Void) async {
        while let x = l.rest.popFirst() {
            let cancel = GitCancel(), repo = x.state.repo
            turns[repo.root, default: 0] += 1
            busy[repo.root] = Busy(label: verb == "Pulled" ? "Pulling…" : verb == "Pushed" ? "Pushing…" : "Fetching…", cancel: cancel)
            let p: GitProblem? = await Self.away { do { try body(repo, cancel); return nil } catch { return error as? GitProblem ?? GitProblem(.other, "It didn't work.", "\(error)") } }
            if let p { l.failed.append(Self.name(x.project, x.state) + ": " + p.title.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
            let before = x.state
            await swept(x.project, repo.root)
            if p == nil, verb == "Pushed", let now = state(repo.root) { CIStore.shared.watch(now, x.project) }
            synced[repo.root] = p.map { Synced(text: Self.short($0), tone: .warning) }
                ?? (verb == "Fetched" ? Self.news(state(repo.root)) : verb == "Pulled" ? Synced(text: "Pulled \(plural(before.behind, "commit"))", tone: .good) : Synced(text: "Pushed \(plural(before.ahead, "commit"))", tone: .good))
        }
    }
    private func swept(_ project: String, _ repo: String) async {
        busy[repo] = nil
        if let t = sweep { sweep = (t.done + 1, t.of) }
        while reading.contains(project) { try? await Task.sleep(for: .milliseconds(30)) }
        await refresh(project)
    }
    static func name(_ project: String, _ s: GitState) -> String {
        let p = (project as NSString).lastPathComponent
        return s.repo.folder.isEmpty ? p : p + " › " + s.repo.folder
    }
}

/// Made-up repositories for the demo and for pictures of the screens.
@MainActor enum GitDemo {
    static func states(_ project: String) -> [GitState] {
        func one(_ folder: String, _ g: GitInfo, files: [GitFile]? = nil) -> GitState {
            var s = GitState(repo: GitRepo(root: folder.isEmpty ? project : project + "/" + folder, kind: folder.isEmpty ? .project : .child, folder: folder), branch: g.branch, head: "3f2a9c1d0b7e")
            s.upstream = "origin/" + g.branch; s.ahead = g.ahead; s.behind = g.behind; s.remotes = ["origin"]; s.web = g.remote ?? URL(string: "https://github.com/example/" + (project as NSString).lastPathComponent)
            s.fetched = Date().addingTimeInterval(-1500); s.last = (Date().addingTimeInterval(-5400), "Show the delivery time at checkout")
            s.files = files ?? (0..<(g.changed + g.untracked)).map { GitFile(path: "src/part-\($0 + 1).ts", kind: $0 < g.changed ? .modified : .new, added: 12 + $0 * 7, removed: 3 + $0) }
            return s
        }
        guard let g = Demo.git[project] else { return project == Demo.dev + "/docs" ? [one("site", GitInfo(branch: "main")), one("guides", GitInfo(branch: "main", changed: 2, ahead: 1))] : [] }
        var env = GitFile(path: ".env.local", kind: .new); env.warning = .secret(".env.local")
        var main = one("", g, files: project == Demo.shop ? [
            GitFile(path: "apps/web/src/checkout/Delivery.tsx", kind: .modified, added: 24, removed: 6), GitFile(path: "apps/web/src/checkout/Total.tsx", kind: .modified, added: 8, removed: 2),
            GitFile(path: "apps/web/src/checkout/OldTotal.tsx", kind: .deleted, added: 0, removed: 41), GitFile(path: "packages/prices/round.ts", kind: .modified, added: 3, removed: 3), env] : nil)
        if project == Demo.shop {
            main.apps = [GitApp(folder: "apps/web", changed: 3, toPush: 2, last: Date().addingTimeInterval(-5400), subject: "Show the delivery time at checkout"),
                         GitApp(folder: "packages/prices", changed: 1, toPush: 1, last: Date().addingTimeInterval(-45400), subject: "Round prices the way the invoice does")]
        }
        return [main]
    }
    static func shape(_ project: String) -> GitShape {
        project == Demo.shop ? GitShape(repos: 1, apps: ["apps/web", "packages/prices"]) : project == Demo.dev + "/docs" ? GitShape(repos: 2, loose: ["examples"]) : GitShape(repos: 1)
    }
    static let diff: GitWork.Diff = {
        let l: [(GitWork.Line.Kind, String)] = [
            (.hunk, "export function Delivery()"), (.same, "  const slots = useSlots(address)"), (.removed, "  return <p>{slots[0].day}</p>"), (.added, "  const first = slots.find((s) => s.open)"),
            (.added, "  if (!first) return <p>No delivery to this address yet</p>"), (.added, "  return <p>{first.day}, {first.from} to {first.to}</p>"), (.same, "}")]
        var lines: [GitWork.Line] = []
        for (i, x) in l.enumerated() {
            let old: Int? = x.0 == .added || x.0 == .hunk ? nil : 11 + i, new: Int? = x.0 == .removed || x.0 == .hunk ? nil : 11 + i
            lines.append(GitWork.Line(id: i, kind: x.0, old: old, new: new, text: x.1))
        }
        return GitWork.Diff(lines: lines)
    }()
    static var branches: [GitWork.Branch] {
        let now = Date()
        var away = GitWork.Branch(name: "fix/login-redirect", upstream: "origin/fix/login-redirect", date: now.addingTimeInterval(-90000), subject: "Go back to the page you came from"); away.folder = Demo.dev + "/shop-fix-login"
        return [.init(name: "feature/checkout", current: true, upstream: "origin/feature/checkout", ahead: 2, date: now.addingTimeInterval(-5400), subject: "Show the delivery time at checkout"),
                .init(name: "main", upstream: "origin/main", behind: 3, date: now.addingTimeInterval(-70000), subject: "Release 2.3"), away,
                .init(name: "feature/gift-cards", remote: "origin", date: now.addingTimeInterval(-200000), subject: "Gift card balance")]
    }
    static var log: [GitWork.Commit] {
        let subjects = ["Show the delivery time at checkout", "Round prices the way the invoice does", "Release 2.3", "Keep the basket after signing in", "Faster product pages"]
        var out: [GitWork.Commit] = []
        for (i, s) in subjects.enumerated() {
            let date = Date().addingTimeInterval(-5400 - Double(i) * 40000)
            out.append(GitWork.Commit(hash: "\(i)f2a9c1d0b7e", short: "\(i)f2a9c1", author: i == 2 ? "Sam" : "Robin", date: date, parents: i == 2 ? 2 : 1, subject: s, local: i < 2))
        }
        return out
    }
}
