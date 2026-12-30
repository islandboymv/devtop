import Foundation

/// Why a git command didn't work, in plain words, with what git said underneath.
public struct GitProblem: Error, LocalizedError, Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case signIn, offline, behind, diverged, overwrites, conflicts, identity, hook, locked, cancelled, protected, other }
    public let kind: Kind, title: String, detail: String
    public var files: [String] = []
    /// git's own words.
    public var raw = ""
    public init(_ kind: Kind, _ title: String, _ detail: String, files: [String] = [], raw: String = "") { self.kind = kind; self.title = title; self.detail = detail; self.files = files; self.raw = raw }
    public var errorDescription: String? { title + " " + detail }

    static func read(_ r: GitCLI.Output, doing: String, cancel: GitCancel? = nil) -> GitProblem {
        // Hooks print to both; an address with a password in it is never shown.
        let raw = [r.err, r.text].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"://[^/@\s]+@"#, with: "://", options: .regularExpression)
        let l = raw.lowercased()
        func has(_ s: String...) -> Bool { s.contains { l.contains($0) } }
        func p(_ k: Kind, _ t: String, _ d: String, _ f: [String] = []) -> GitProblem { GitProblem(k, t, d, files: f, raw: raw) }
        if cancel?.cancelled == true { return p(.cancelled, "Stopped.", "Nothing more was done.") }
        if r.timedOut { return p(.offline, "It took too long.", "The remote didn't answer in time. Check your connection or VPN and try again.") }
        if has("index.lock", "another git process", "cannot lock ref") { return p(.locked, "Another git command is running here.", "A coding agent, your editor or a terminal may be using git. Try again in a moment.") }
        if has("please tell me who you are", "unable to auto-detect email", "empty ident name") {
            return p(.identity, "Git doesn't know your name yet.", "Every commit carries a name and email. Set them once in Terminal:\ngit config --global user.name \"Your Name\"\ngit config --global user.email \"you@example.com\"")
        }
        if has("would be overwritten by", "untracked working tree files would be") {
            let files = raw.split(separator: "\n").filter { $0.hasPrefix("\t") }.map { $0.trimmingCharacters(in: .whitespaces) }
            return p(.overwrites, "Your changes are in the way.", "\(files.isEmpty ? "Some files" : files.count == 1 ? files[0] : "\(files.count) files") changed here and there too. Commit your changes first, or leave them on this branch.", files)
        }
        if has("host key verification failed") { return p(.signIn, "This Mac hasn't connected to that server before.", "Run “git fetch” once in Terminal and answer yes if you trust it.") }
        if has("permission denied (publickey", "authentication failed", "could not read username", "could not read password", "invalid username or", "terminal prompts disabled", "support for password authentication was removed", "repository not found", "http basic: access denied")
            || l.range(of: #"\b(error|http|status|code)[: ]+403\b"#, options: .regularExpression) != nil { // a bare 403 can be part of a commit hash or a path
            return p(.signIn, "The remote didn't accept the sign-in.", "Devtop uses the git sign-in already on this Mac. Run “git fetch” once in Terminal (or “gh auth login” for GitHub), and check that this account can open the repository.")
        }
        if has("could not resolve host", "could not connect", "connection timed out", "connection refused", "network is unreachable", "operation timed out", "failed to connect", "unable to access") {
            return p(.offline, "The remote can't be reached.", "Check your connection or VPN and try again. Nothing was changed.")
        }
        if has("protected branch", "gh006", "gh013", "not allowed to push") { return p(.protected, "This branch is protected.", "The remote doesn't allow pushing to it directly. Make a new branch, push that and open a pull request.") }
        if has("non-fast-forward", "fetch first", "[rejected]") { return p(.behind, "The remote has commits you don't have.", "Pull them first, then push again. Nothing was overwritten.") }
        if has("does not appear to be a git repository", "does not exist") && doing != "commit" { return p(.other, "The remote wasn't found.", "Check its address with “git remote -v”.") }
        if has("gpg failed to sign", "failed to write commit object") { return p(.other, "The commit couldn't be signed.", "Git is set to sign commits and the signing program failed. Unlock your key and try again.") }
        if doing == "commit" { return p(.hook, "The commit was refused.", "Most likely by one of the project's commit checks (a git hook). Nothing was committed and your files are as they were.") }
        if doing == "push", has("pre-push", "hook") { return p(.hook, "The push was refused.", "One of the project's checks before pushing (a git hook) failed.") }
        return p(.other, "Git couldn't \(doing).", raw.split(separator: "\n").last.map(String.init)?.replacingOccurrences(of: "fatal: ", with: "").replacingOccurrences(of: "error: ", with: "") ?? "It gave no reason.")
    }
}

/// Everyday git for a project. Nothing here rewrites shared history: no force push, no rebase, and a merge that would
/// conflict is found out beforehand and not started.
public enum GitWork {
    @discardableResult
    private static func write(_ root: String, _ args: [String], doing: String, input: String? = nil, timeout: Double = 60, cancel: GitCancel? = nil) throws -> GitCLI.Output {
        let r = GitCLI.run(root, args, input: input, timeout: timeout, reading: false, cancel: cancel)
        guard r.ok else { throw GitProblem.read(r, doing: doing, cancel: cancel) }
        return r
    }
    /// Paths exactly as they are: a file named "*.js" or "-n" is that file, not a pattern or an option.
    private static func withPaths<T>(_ paths: [String], excluding: [String] = [], _ body: (String) throws -> T) throws -> T {
        let f = NSTemporaryDirectory() + "devtop-paths-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: f) }
        let list = paths.map { ":(top,literal)" + $0 } + excluding.map { ":(top,exclude,literal)" + $0 }
        try list.joined(separator: "\0").write(toFile: f, atomically: true, encoding: .utf8)
        return try body("--pathspec-from-file=" + f)
    }
    public static func head(_ root: String) -> String? { let r = GitCLI.run(root, ["rev-parse", "--verify", "-q", "HEAD"]); return r.ok ? r.line : nil }

    // MARK: Committing

    /// Commits the whole of the given files, and only those: anything else staged stays staged. New files are added.
    public static func commit(_ repo: GitRepo, files: [GitFile], message: String, cancel: GitCancel? = nil) throws {
        let files = files.filter { $0.blocked == nil }
        guard !files.isEmpty else { throw GitProblem(.other, "Nothing is ticked.", "Tick the files to commit.") }
        let root = repo.root
        let new = files.filter { $0.kind == .new }, paths = files.flatMap { [$0.path] + ($0.from.map { [$0] } ?? []) }
        let inner = files.flatMap(\.inner)
        if !new.isEmpty {
            try withPaths(new.map(\.path), excluding: inner) { try write(root, ["add", "--intent-to-add", $0, "--pathspec-file-nul"], doing: "add the new files") }
        }
        do {
            try withPaths(paths, excluding: inner) {
                try write(root, ["commit", "--only", "-F", "-", $0, "--pathspec-file-nul"], doing: "commit", input: message, timeout: 1800, cancel: cancel)
            }
        } catch {
            // Back to how they were: new files not in git.
            if !new.isEmpty { try? withPaths(new.map(\.path)) { _ = try write(root, ["rm", "-r", "-q", "--cached", "--ignore-unmatch", $0, "--pathspec-file-nul"], doing: "undo adding") } }
            throw error
        }
    }
    /// Commits exactly what is staged, for work picked out piece by piece with git add -p or an editor.
    public static func commitStaged(_ repo: GitRepo, message: String, cancel: GitCancel? = nil) throws {
        try write(repo.root, ["commit", "-F", "-"], doing: "commit", input: message, timeout: 1800, cancel: cancel)
    }
    /// Takes back the last commit, keeping its changes. Only when no remote has it. Returns its message.
    public static func undoLastCommit(_ repo: GitRepo) throws -> String {
        let root = repo.root
        guard GitCLI.run(root, ["rev-list", "--count", "HEAD~1..HEAD", "--not", "--remotes"]).line == "1",
              GitCLI.run(root, ["rev-list", "--parents", "-n", "1", "HEAD"]).line.split(separator: " ").count == 2 else {
            throw GitProblem(.other, "This commit can't be taken back.", "It was already pushed, is a merge, or is the first commit. Make a new commit that changes things back.")
        }
        let m = GitCLI.run(root, ["log", "-1", "--format=%B"]).line
        try write(root, ["reset", "--soft", "HEAD~1"], doing: "undo the commit")
        return m
    }

    /// Puts files back as they are in the last commit. A checkpoint of everything is saved first, and new files go to the Trash.
    @discardableResult
    public static func discard(_ repo: GitRepo, files: [GitFile]) throws -> Checkpoint.Saved {
        let root = repo.root, files = files.filter { $0.submodule == nil && $0.kind != .conflicted && $0.inner.isEmpty }
        guard !files.isEmpty else { throw GitProblem(.other, "Nothing to discard.", "Submodules, conflicts and folders with repositories in them are left alone.") }
        let saved: Checkpoint.Saved
        do { saved = try Checkpoint.save(root, message: "Before discarding changes") } catch { throw GitProblem(.other, "Nothing was discarded.", "A copy couldn't be saved first: \(error.localizedDescription)") }
        let trash = files.filter { [.new, .added, .renamed].contains($0.kind) }, unstage = files.filter { $0.staged || $0.kind == .added }
        if !unstage.isEmpty {
            let paths = unstage.flatMap { [$0.path] + ($0.from.map { [$0] } ?? []) }
            try withPaths(paths) { p in
                if head(root) == nil { try write(root, ["rm", "-r", "-q", "--cached", "--ignore-unmatch", p, "--pathspec-file-nul"], doing: "unstage the files") }
                else { try write(root, ["reset", "-q", p, "--pathspec-file-nul"], doing: "unstage the files") }
            }
        }
        for f in trash where FileManager.default.fileExists(atPath: root + "/" + f.path) {
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: root + "/" + f.path), resultingItemURL: nil) }
            catch { throw GitProblem(.other, "\(f.path) couldn't be moved to the Trash.", error.localizedDescription) }
        }
        let restore = files.filter { $0.kind == .modified || $0.kind == .deleted }.map(\.path) + files.compactMap(\.from)
        if !restore.isEmpty { try withPaths(restore) { _ = try write(root, ["restore", "--worktree", $0, "--pathspec-file-nul"], doing: "put the files back") } }
        return saved
    }
    /// Puts a checkpoint's files back over the working copy, saving the work as it is now first. Files added since stay.
    public static func restore(_ repo: GitRepo, _ c: Checkpoint.Saved) throws {
        _ = try? Checkpoint.save(repo.root, message: "Before restoring a checkpoint") // nothing to save is fine
        try write(repo.root, ["restore", "--source=" + c.commit, "--worktree", "--", ":/"], doing: "restore the checkpoint")
    }

    // MARK: Merges in progress

    /// Marks a conflicted file as settled, after checking no conflict marker is left in it.
    public static func markResolved(_ repo: GitRepo, _ f: GitFile) throws {
        let full = repo.root + "/" + f.path
        if let t = try? String(contentsOfFile: full, encoding: .utf8), t.split(separator: "\n").contains(where: { $0.hasPrefix("<<<<<<< ") || $0.hasPrefix(">>>>>>> ") }) {
            throw GitProblem(.conflicts, "\((f.path as NSString).lastPathComponent) still has conflict markers.", "Open it, keep the lines you want, and delete the lines starting with <<<<<<<, ======= and >>>>>>>.", files: [f.path])
        }
        try withPaths([f.path]) { _ = try write(repo.root, ["add", "-A", $0, "--pathspec-file-nul"], doing: "mark it as settled") }
    }
    public static func finishMerge(_ repo: GitRepo) throws { try write(repo.root, ["commit", "--no-edit"], doing: "commit", timeout: 1800) }
    public static func abortMerge(_ repo: GitRepo) throws {
        _ = try? Checkpoint.save(repo.root, message: "Before cancelling a merge")
        try write(repo.root, ["merge", "--abort"], doing: "cancel the merge")
    }

    // MARK: With the remote

    /// Asks every remote for news. Only the main remote failing is a problem; the names of others that failed come back.
    @discardableResult
    public static func fetch(_ repo: GitRepo, timeout: Double = 90, cancel: GitCancel? = nil) throws -> [String] {
        let remotes = (GitCLI.read(repo.root, ["remote"]) ?? "").split(separator: "\n").map(String.init)
        guard !remotes.isEmpty else { throw GitProblem(.other, "No remote yet.", "This repository is only on this Mac. Add a remote to fetch and push.") }
        let branch = Git.branch(repo.root)
        let tracked = branch.map { GitCLI.run(repo.root, ["config", "--get", "branch.\($0).remote"]).line }
        let main = remotes.contains(tracked ?? "") ? tracked! : GitState.defaultRemote(remotes, root: repo.root)!
        try write(repo.root, ["fetch", "--quiet", "--recurse-submodules=no", main], doing: "fetch", timeout: timeout, cancel: cancel)
        return remotes.filter { $0 != main }.filter { !GitCLI.run(repo.root, ["fetch", "--quiet", "--recurse-submodules=no", $0], timeout: min(timeout, 30), reading: false, cancel: cancel).ok }
    }

    public enum Pulled: Sendable, Equatable { case upToDate, moved(from: String, to: String, commits: Int) }
    /// Brings in the remote's commits when yours can simply move up to them. When both sides moved on, nothing changes
    /// and the problem says so.
    public static func pull(_ repo: GitRepo, cancel: GitCancel? = nil) throws -> Pulled {
        try fetch(repo, cancel: cancel)
        guard let before = head(repo.root) else { throw GitProblem(.other, "No commits here yet.", "Commit something first.") }
        let c = counts(repo)
        guard let c else { throw GitProblem(.other, "This branch isn't linked to a remote branch.", "Push it once and it will be.") }
        if c.behind == 0 { return .upToDate }
        if c.ahead > 0 {
            throw GitProblem(.diverged, "Both sides moved on.", "You have \(c.ahead) \(c.ahead == 1 ? "commit" : "commits") the remote doesn't, and it has \(c.behind) you don't. They need a merge.")
        }
        try write(repo.root, ["merge", "--ff-only", "@{upstream}"], doing: "pull", timeout: 300, cancel: cancel)
        return .moved(from: before, to: head(repo.root) ?? before, commits: c.behind)
    }
    static func counts(_ repo: GitRepo) -> (ahead: Int, behind: Int)? {
        let p = GitCLI.run(repo.root, ["rev-list", "--left-right", "--count", "HEAD...@{upstream}"]).line.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        return p.count == 2 ? (p[0], p[1]) : nil
    }
    /// Merges the remote's commits into yours, but only when git can tell beforehand that no file conflicts.
    public static func mergeUpstream(_ repo: GitRepo) throws -> Pulled {
        guard let before = head(repo.root) else { throw GitProblem(.other, "No commits here yet.", "") }
        let n = counts(repo)?.behind ?? 0
        let files = conflicts(repo, ["HEAD", "@{upstream}"])
        guard files.isEmpty else {
            throw GitProblem(.conflicts, "This merge needs your decisions.", "\(files.count == 1 ? "One file was" : "\(files.count) files were") changed on both sides. Nothing was merged: run “git merge” in Terminal or your editor to settle them.", files: files)
        }
        let r = GitCLI.run(repo.root, ["merge", "--no-edit", "@{upstream}"], timeout: 300, reading: false)
        guard r.ok else {
            let p = GitProblem.read(r, doing: "merge")
            if FileManager.default.fileExists(atPath: (GitRepo.gitDir(repo.root) ?? "") + "/MERGE_HEAD") { _ = GitCLI.run(repo.root, ["merge", "--abort"], reading: false) }
            throw p
        }
        return .moved(from: before, to: head(repo.root) ?? before, commits: n)
    }
    /// The files a merge would leave in conflict, worked out without touching anything. Empty when there are none, or when this git can't tell.
    static func conflicts(_ repo: GitRepo, _ args: [String]) -> [String] {
        let r = GitCLI.run(repo.root, ["merge-tree", "--write-tree", "--name-only", "--no-messages", "-z"] + args)
        return r.status == 1 ? Array(Set(r.text.split(separator: "\0").dropFirst().map(String.init))).sorted() : []
    }

    /// Where a push of the current branch goes. `existing` is false when it makes a new branch on the remote.
    public struct Target: Sendable, Equatable { public let remote: String, branch: String, existing: Bool }
    public static func target(_ repo: GitRepo, remote chosen: String? = nil) -> Target? {
        guard let b = Git.branch(repo.root) else { return nil }
        let remotes = (GitCLI.read(repo.root, ["remote"]) ?? "").split(separator: "\n").map(String.init)
        let f = (GitCLI.read(repo.root, ["for-each-ref", "--format=%(upstream:remotename)%09%(upstream:remoteref)%09%(push:remotename)", "refs/heads/" + b]) ?? "")
            .trimmingCharacters(in: .newlines).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        let upstream = f.first ?? "", ref = (f.count > 1 ? f[1] : "").replacingOccurrences(of: "refs/heads/", with: ""), push = f.count > 2 ? f[2] : ""
        // A branch made from origin/main follows main, but pushing it there would surprise: it gets a branch of its own name.
        if chosen == nil, remotes.contains(upstream), ref == b, push.isEmpty || push == upstream { return Target(remote: upstream, branch: ref, existing: true) }
        guard let r = chosen ?? (remotes.contains(push) ? push : GitState.defaultRemote(remotes, root: repo.root)) else { return nil }
        return Target(remote: r, branch: b, existing: GitCLI.run(repo.root, ["rev-parse", "--verify", "-q", "refs/remotes/\(r)/\(b)"]).ok)
    }
    /// Pushes the current branch. Never forces.
    @discardableResult
    public static func push(_ repo: GitRepo, remote: String? = nil, cancel: GitCancel? = nil) throws -> Target {
        guard head(repo.root) != nil else { throw GitProblem(.other, "No commits here yet.", "Commit something first.") }
        guard let t = target(repo, remote: remote) else { throw GitProblem(.other, "Nowhere to push to.", "This repository has no remote yet, or no branch is checked out.") }
        let linked = GitCLI.run(repo.root, ["rev-parse", "--abbrev-ref", "@{upstream}"]).line == t.remote + "/" + t.branch
        try write(repo.root, ["push", "--porcelain"] + (linked ? [] : ["--set-upstream"]) + [t.remote, "refs/heads/\(Git.branch(repo.root)!):refs/heads/\(t.branch)"], doing: "push", timeout: 1800, cancel: cancel)
        return t
    }
    public static func addRemote(_ repo: GitRepo, url: String) throws {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let web = u.hasPrefix("https://") || u.hasPrefix("ssh://"), short = u.range(of: #"^[\w.-]+@[\w.-]+:[^\s]+$"#, options: .regularExpression) != nil
        guard web || short, !u.contains(" ") else { throw GitProblem(.other, "That isn't a repository address.", "It looks like https://github.com/you/project.git or git@github.com:you/project.git.") }
        try write(repo.root, ["remote", "add", "origin", u], doing: "add the remote")
    }

    // MARK: Branches

    public struct Branch: Sendable, Equatable, Identifiable {
        public let name: String
        /// The remote it's only on, for a branch that isn't on this Mac yet.
        public var remote: String?
        public var current = false, upstream: String?, gone = false, ahead = 0, behind = 0
        public var date: Date, subject: String
        /// Checked out in another folder, such as a branch preview: git allows that only once.
        public var folder: String?
        public var id: String { (remote ?? "") + "/" + name }
        public init(name: String, remote: String? = nil, current: Bool = false, upstream: String? = nil, ahead: Int = 0, behind: Int = 0, date: Date, subject: String) {
            self.name = name; self.remote = remote; self.current = current; self.upstream = upstream; self.ahead = ahead; self.behind = behind; self.date = date; self.subject = subject
        }
    }
    /// Branches on this Mac, then those only on a remote; newest commit first, the current one at the top.
    public static func branches(_ repo: GitRepo) -> [Branch] {
        let format = ["refname", "symref", "upstream:short", "upstream:track,nobracket", "worktreepath", "HEAD", "committerdate:unix", "contents:subject"].map { "%(\($0))" }.joined(separator: "%1f")
        let remotes = (GitCLI.read(repo.root, ["remote"]) ?? "").split(separator: "\n").map(String.init).sorted { $0.count > $1.count }
        var here: [Branch] = [], there: [Branch] = []
        for l in (GitCLI.read(repo.root, ["for-each-ref", "--sort=-committerdate", "--format=" + format, "refs/heads", "refs/remotes"]) ?? "").split(separator: "\n") {
            let p = l.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard p.count == 8, p[1].isEmpty else { continue }
            let date = Date(timeIntervalSince1970: Double(p[6]) ?? 0)
            if p[0].hasPrefix("refs/heads/") {
                var b = Branch(name: String(p[0].dropFirst(11)), current: p[5] == "*", upstream: p[2].isEmpty ? nil : p[2], date: date, subject: p[7])
                b.gone = p[3] == "gone"
                for part in p[3].components(separatedBy: ", ") {
                    if part.hasPrefix("ahead ") { b.ahead = Int(part.dropFirst(6)) ?? 0 } else if part.hasPrefix("behind ") { b.behind = Int(part.dropFirst(7)) ?? 0 }
                }
                if !p[4].isEmpty, !b.current { b.folder = p[4] }
                here.append(b)
            } else {
                let r = String(p[0].dropFirst(13))
                guard let remote = remotes.first(where: { r.hasPrefix($0 + "/") }) else { continue }
                there.append(Branch(name: String(r.dropFirst(remote.count + 1)), remote: remote, date: date, subject: p[7]))
            }
        }
        let names = Set(here.map(\.name))
        return here.filter(\.current) + here.filter { !$0.current } + there.filter { !names.contains($0.name) }
    }
    public static func validName(_ root: String, _ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-") && name != "HEAD" && GitCLI.run(root, ["check-ref-format", "--branch", name]).ok
    }
    /// "my new thing" → "my-new-thing", as it is typed.
    public static func tidy(_ name: String) -> String { String(name.map { " ~^:?*[\\".contains($0) ? "-" : $0 }) }

    /// Switches branch. Uncommitted changes come along when they don't collide; with `leave` they stay behind on the
    /// branch you leave, to bring back later. If the switch fails they're put straight back.
    public static func switchTo(_ repo: GitRepo, _ b: Branch, leave: Bool = false) throws -> Pulled {
        guard !b.name.hasPrefix("-") else { throw GitProblem(.other, "That branch can't be opened.", "Its name starts with a dash.") }
        return try moving(repo, leave: leave) {
            try write(repo.root, b.remote.map { ["switch", "--quiet", "--create", b.name, "--track", "refs/remotes/\($0)/\(b.name)"] } ?? ["switch", "--quiet", "--no-guess", b.name], doing: "switch branch", timeout: 300)
        }
    }
    /// Makes a branch and switches to it. `base` nil starts it where you are, changes included.
    public static func create(_ repo: GitRepo, _ name: String, from base: String? = nil, leave: Bool = false) throws -> Pulled {
        guard validName(repo.root, name) else { throw GitProblem(.other, "That name can't be used.", "Branch names have no spaces, can't start with a dash or a dot, and can't end with a slash or “.lock”.") }
        return try moving(repo, leave: leave) { try write(repo.root, ["switch", "--quiet", "--no-track", "--create", name] + (base.map { [$0] } ?? []), doing: "make the branch", timeout: 300) }
    }
    private static func moving(_ repo: GitRepo, leave: Bool, _ body: () throws -> Void) throws -> Pulled {
        let before = head(repo.root) ?? "", from = Git.branch(repo.root)
        var left: Stash?
        if leave { left = try stash(repo, branch: from ?? "detached") }
        do { try body() } catch {
            if let left { try? bringBack(repo, left) }
            throw error
        }
        let after = head(repo.root) ?? ""
        return before == after ? .upToDate : .moved(from: before, to: after, commits: 0)
    }
    /// Deletes a branch whose commits are all in another one; git refuses otherwise.
    public static func delete(_ repo: GitRepo, _ b: Branch) throws {
        let r = GitCLI.run(repo.root, ["branch", "-d", "--", b.name], reading: false)
        if r.ok { return }
        if r.err.contains("not fully merged") { throw GitProblem(.other, "\(b.name) has commits that are nowhere else.", "Deleting it would lose them, so it was kept. Merge or push it first.", raw: r.err) }
        throw GitProblem.read(r, doing: "delete the branch")
    }

    // MARK: Changes left on a branch

    public struct Stash: Sendable, Equatable, Identifiable {
        public let commit: String, branch: String?, date: Date, message: String
        /// Left by Devtop when switching branch, rather than stashed by hand.
        public let left: Bool
        public var files = 0
        public var id: String { commit }
        public init(commit: String, branch: String?, date: Date, message: String, left: Bool, files: Int = 0) { self.commit = commit; self.branch = branch; self.date = date; self.message = message; self.left = left; self.files = files }
    }
    static let leftPrefix = "Devtop: left on "
    static func stash(_ repo: GitRepo, branch: String) throws -> Stash? {
        let before = GitCLI.run(repo.root, ["rev-parse", "-q", "--verify", "refs/stash"]).line
        try write(repo.root, ["stash", "push", "--quiet", "--include-untracked", "-m", leftPrefix + branch], doing: "set your changes aside", timeout: 300)
        let after = GitCLI.run(repo.root, ["rev-parse", "-q", "--verify", "refs/stash"]).line
        return after == before ? nil : stashes(repo).first { $0.commit == after }
    }
    public static func stashes(_ repo: GitRepo) -> [Stash] {
        (GitCLI.read(repo.root, ["stash", "list", "--format=%H%x1f%ct%x1f%gs"]) ?? "").split(separator: "\n").compactMap { l in
            let p = l.split(separator: "\u{1f}", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 3 else { return nil }
            // "On main: message" or "WIP on main: 1a2b3c subject"
            let on = p[2].hasPrefix("WIP on ") ? String(p[2].dropFirst(7)) : p[2].hasPrefix("On ") ? String(p[2].dropFirst(3)) : ""
            let parts = on.components(separatedBy: ": "), message = parts.dropFirst().joined(separator: ": ")
            let files = GitCLI.read(repo.root, ["stash", "show", "--include-untracked", "--name-only", p[0]])?.split(separator: "\n").count ?? 0
            return Stash(commit: p[0], branch: parts.first.flatMap { $0.isEmpty || $0 == "(no branch)" ? nil : $0 }, date: Date(timeIntervalSince1970: Double(p[1]) ?? 0),
                         message: message, left: message.hasPrefix(leftPrefix), files: files)
        }
    }
    /// Puts changes set aside back into the files. Refused when they'd conflict with what is here now; they're kept then.
    public static func bringBack(_ repo: GitRepo, _ s: Stash) throws {
        let files = conflicts(repo, ["--merge-base=\(s.commit)^1", "HEAD", s.commit])
        guard files.isEmpty else {
            throw GitProblem(.conflicts, "Those changes don't fit here any more.", "\(files.count == 1 ? files[0] : "\(files.count) files") changed since. They're kept; switch to a new branch from before, or settle them with “git stash pop” in Terminal.", files: files)
        }
        let list = (GitCLI.read(repo.root, ["stash", "list", "--format=%H"]) ?? "").split(separator: "\n").map(String.init)
        guard let i = list.firstIndex(of: s.commit) else { throw GitProblem(.other, "Those changes aren't there any more.", "They were brought back or removed somewhere else.") }
        try write(repo.root, ["stash", "pop", "--quiet", "stash@{\(i)}"], doing: "bring the changes back", timeout: 300)
    }

    // MARK: History

    public struct Commit: Sendable, Equatable, Identifiable {
        public let hash: String, short: String, author: String, date: Date, parents: Int, subject: String, body: String
        /// On no remote yet.
        public var local = false
        public var id: String { hash }
        public init(hash: String, short: String, author: String, date: Date, parents: Int = 1, subject: String, body: String = "", local: Bool = false) {
            self.hash = hash; self.short = short; self.author = author; self.date = date; self.parents = parents; self.subject = subject; self.body = body; self.local = local
        }
    }
    /// Recent commits, newest first. `folder` keeps those that touched it: an app of a monorepo.
    public static func log(_ repo: GitRepo, folder: String = "", limit: Int = 50) -> [Commit] {
        let path = folder.isEmpty ? repo.scope : folder
        guard let t = GitCLI.read(repo.root, ["log", "-n", "\(limit)", "--format=%H%x1f%h%x1f%an%x1f%ct%x1f%P%x1f%s%x1f%b%x1e"] + (path.isEmpty ? [] : ["--", ":(top,literal)" + path])) else { return [] }
        let remotes = !(GitCLI.read(repo.root, ["remote"]) ?? "").isEmpty
        let local = remotes ? Set((GitCLI.read(repo.root, ["rev-list", "-n", "1000", "HEAD", "--not", "--remotes"]) ?? "").split(separator: "\n").map(String.init)) : []
        return t.components(separatedBy: "\u{1e}").compactMap { r in
            let p = r.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1f}")
            guard p.count == 7 else { return nil }
            return Commit(hash: p[0], short: p[1], author: p[2], date: Date(timeIntervalSince1970: Double(p[3]) ?? 0), parents: p[4].split(separator: " ").count,
                          subject: p[5], body: p[6].trimmingCharacters(in: .whitespacesAndNewlines), local: local.contains(p[0]))
        }
    }
    static func parent(_ root: String, _ hash: String) -> String {
        let r = GitCLI.run(root, ["rev-parse", "--verify", "-q", hash + "^1"]); return r.ok ? r.line : GitState.emptyTree(root)
    }
    /// What a commit changed; a merge compared with the branch it was merged into.
    public static func files(_ repo: GitRepo, commit: String) -> [GitFile] {
        let root = repo.root, range = [parent(root, commit), commit]
        let n = GitState.numstat(GitCLI.run(root, ["diff", "--numstat", "-z", "-M", "--no-ext-diff", "--no-textconv"] + range).data)
        let r = GitCLI.run(root, ["diff", "--name-status", "-z", "-M", "--no-ext-diff"] + range).text.components(separatedBy: "\0")
        var out: [GitFile] = [], i = 0
        while i + 1 < r.count {
            let s = r[i]
            var f: GitFile
            if s.hasPrefix("R") || s.hasPrefix("C"), i + 2 < r.count { f = GitFile(path: r[i + 2], kind: .renamed, from: r[i + 1]); i += 3 }
            else { f = GitFile(path: r[i + 1], kind: s == "A" ? .added : s == "D" ? .deleted : .modified); i += 2 }
            if let c = n[f.path] { f.added = c.0; f.removed = c.1 }
            out.append(f)
        }
        return out
    }

    // MARK: Differences

    public struct Line: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable { case same, added, removed, hunk }
        public let id: Int, kind: Kind, old: Int?, new: Int?, text: String
        public init(id: Int, kind: Kind, old: Int?, new: Int?, text: String) { self.id = id; self.kind = kind; self.old = old; self.new = new; self.text = text }
    }
    public struct Diff: Sendable, Equatable {
        public var lines: [Line] = []
        /// Said instead of the lines, or under them: binary, too long, nothing but a new mode.
        public var note: String?
        public init(lines: [Line] = [], note: String? = nil) { self.lines = lines; self.note = note }
    }
    public enum Side: Sendable, Equatable { case files, staged, commit(String) }
    public static func diff(_ repo: GitRepo, _ f: GitFile, _ side: Side = .files) -> Diff {
        let root = repo.root, opts = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "-M"]
        let paths = ["--"] + ([f.from].compactMap { $0 } + [f.path]).map { ":(top,literal)" + $0 }
        if f.folder {
            let l = (GitCLI.read(root, ["ls-files", "--others", "--exclude-standard", "-z", "--", ":(top,literal)" + f.path]) ?? "").split(separator: "\0").map(String.init).filter { !$0.hasSuffix("/") }
            return Diff(lines: l.prefix(200).enumerated().map { Line(id: $0.offset, kind: .added, old: nil, new: nil, text: String($0.element.dropFirst(f.path.count))) },
                        note: l.count > 200 ? "and \(l.count - 200) more new files" : nil)
        }
        let base = head(root) == nil ? GitState.emptyTree(root) : "HEAD"
        let out: GitCLI.Output = switch side {
        case .commit(let c): GitCLI.run(root, opts + [parent(root, c), c] + paths)
        case .staged: GitCLI.run(root, opts + ["--cached", base] + paths)
        // A file git doesn't have yet is compared with nothing (git answers 1 for "they differ").
        case .files where f.kind == .new: GitCLI.run(root, opts + ["--no-index", "--", "/dev/null", root + "/" + f.path])
        case .files: GitCLI.run(root, opts + [base] + paths)
        }
        let env = (f.path as NSString).lastPathComponent.lowercased()
        return parse(out.data, hideValues: env.hasPrefix(".env") && GitFile.secret(env))
    }
    static let longest = 3000
    static func parse(_ data: Data, hideValues: Bool = false) -> Diff {
        var d = Diff(), old = 0, new = 0, inside = false
        let cut = data.count > 1 << 20
        let text = String(decoding: cut ? data.prefix(1 << 20) : data, as: UTF8.self)
        // Values in .env files are never shown.
        func shown(_ s: Substring) -> String {
            guard hideValues, !s.drop(while: { $0 == " " }).hasPrefix("#") else { return String(s.prefix(2000)) }
            return s.firstIndex(of: "=").map { String(s[...$0]) + "…" } ?? (s.isEmpty ? "" : "…")
        }
        for l in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if d.lines.count >= longest { d.note = "Only the first \(longest) lines are shown. Open the file for the rest."; return d }
            if l.hasPrefix("@@") {
                inside = true
                let p = l.split(separator: " ")
                func start(_ s: Substring) -> Int { Int(s.dropFirst().split(separator: ",")[0]) ?? 0 }
                if p.count >= 3 { old = start(p[1]); new = start(p[2]) }
                let context = l.components(separatedBy: "@@").dropFirst(2).joined(separator: "@@").trimmingCharacters(in: .whitespaces)
                d.lines.append(Line(id: d.lines.count, kind: .hunk, old: nil, new: nil, text: hideValues ? "" : context))
            } else if l.hasPrefix("Binary files") { d.note = "Not a text file, so there are no lines to show."
            } else if !inside { continue
            } else if l.hasPrefix("diff --git") { inside = false
            } else if l.hasPrefix("+") { d.lines.append(Line(id: d.lines.count, kind: .added, old: nil, new: new, text: shown(l.dropFirst()))); new += 1
            } else if l.hasPrefix("-") { d.lines.append(Line(id: d.lines.count, kind: .removed, old: old, new: nil, text: shown(l.dropFirst()))); old += 1
            } else if l.hasPrefix(" ") { d.lines.append(Line(id: d.lines.count, kind: .same, old: old, new: new, text: shown(l.dropFirst()))); old += 1; new += 1 }
        }
        if cut { d.note = "This change is long; only its start is shown." }
        if d.lines.isEmpty, d.note == nil { d.note = "No lines changed: the file is empty, moved, or only its permissions are different." }
        return d
    }

    // MARK: Starting a repository

    /// Turns a folder into a repository, with a .gitignore for what it finds when it has none, so packages, builds and
    /// .env files stay out of the first commit. Nothing is committed.
    public static func start(_ folder: String) throws {
        let fm = FileManager.default
        try write(folder, ["init", "--quiet", "--initial-branch=main"], doing: "start a repository")
        guard !fm.fileExists(atPath: folder + "/.gitignore") else { return }
        try (ignores(folder).joined(separator: "\n") + "\n").write(toFile: folder + "/.gitignore", atomically: true, encoding: .utf8)
    }
    static func ignores(_ folder: String) -> [String] {
        let fm = FileManager.default, parts = ProjectPart.read(folder).map { $0.folder.isEmpty ? folder : folder + "/" + $0.folder } + [folder]
        func has(_ f: String) -> Bool { parts.contains { fm.fileExists(atPath: $0 + "/" + f) } }
        var out = [".DS_Store", ".env", ".env.*", "!.env.example", "*.log"]
        if has("package.json") { out += ["node_modules/", "dist/", ".next/", ".nuxt/", ".svelte-kit/", ".vite/"] }
        if has("composer.json") { out += ["vendor/"] }
        if has("pyproject.toml") || has("requirements.txt") || has("manage.py") { out += [".venv/", "venv/", "__pycache__/", "*.pyc"] }
        if has("Cargo.toml") { out += ["target/"] }
        if has("Package.swift") { out += [".build/"] }
        return out
    }
}

/// What a project may need after its code changed under it: packages, migrations, settings, submodules.
public struct GitFollowUp: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case packages, migrations, settings, submodules }
    public let kind: Kind, title: String, detail: String
    /// Run in `folder`; nil for what only needs a look.
    public let command: String?, folder: String
    public var id: String { kind.rawValue + folder + (command ?? "") }
    public init(kind: Kind, title: String, detail: String, command: String?, folder: String) { self.kind = kind; self.title = title; self.detail = detail; self.command = command; self.folder = folder }

    /// Compares two commits. Only apps that are set up here count: one without its packages installed has never run.
    public static func find(_ repo: GitRepo, from: String, to: String) -> [GitFollowUp] {
        guard from != to, !from.isEmpty, !to.isEmpty else { return [] }
        let root = repo.root, fm = FileManager.default
        let r = GitCLI.run(root, ["diff", "--name-status", "-z", "--no-renames", from, to]).text.components(separatedBy: "\0")
        let changed = stride(from: 0, to: r.count - 1, by: 2).map { (r[$0], r[$0 + 1]) }
        func exists(_ p: String) -> Bool { fm.fileExists(atPath: p) }
        func full(_ d: String) -> String { d.isEmpty ? root : root + "/" + d }
        func label(_ d: String) -> String { d.isEmpty ? (root as NSString).lastPathComponent : d }
        /// The nearest folder at or above `d` that satisfies `test`: a workspace package is installed from the top.
        func up(_ d: String, _ test: (String) -> Bool) -> String? {
            var d = d
            while true { if test(full(d)) { return d }; if d.isEmpty { return nil }; d = (d as NSString).deletingLastPathComponent }
        }
        var out: [GitFollowUp] = []
        func add(_ f: GitFollowUp) { if !out.contains(where: { $0.id == f.id }) { out.append(f) } }
        var migrations: [String: (String, Int)] = [:]
        for (status, path) in changed {
            let file = (path as NSString).lastPathComponent, dir = (path as NSString).deletingLastPathComponent
            switch file {
            case "package.json", "package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "bun.lockb":
                let locks = ["package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "bun.lockb"]
                if let d = up(dir, { f in exists(f + "/node_modules") && locks.contains { exists(f + "/" + $0) } }) ?? up(dir, { exists($0 + "/node_modules") }) {
                    add(.init(kind: .packages, title: "JavaScript packages changed", detail: label(d), command: StartDiagnosis.nodeInstall(full(d)), folder: full(d)))
                }
            case "composer.lock", "composer.json":
                if exists(full(dir) + "/vendor") { add(.init(kind: .packages, title: "PHP packages changed", detail: label(dir), command: "composer install", folder: full(dir))) }
            case "uv.lock", "poetry.lock", "requirements.txt":
                let f = full(dir), venv = [".venv", "venv"].first { exists(f + "/" + $0) }
                if let venv { add(.init(kind: .packages, title: "Python packages changed", detail: label(dir), command: exists(f + "/uv.lock") ? "uv sync" : exists(f + "/poetry.lock") ? "poetry install" : "\(venv)/bin/pip install -r requirements.txt", folder: f)) }
            case "Gemfile.lock": add(.init(kind: .packages, title: "Ruby gems changed", detail: label(dir), command: "bundle install", folder: full(dir)))
            case ".env.example", ".env.sample", ".env.template":
                let f = full(dir)
                guard let env = try? String(contentsOfFile: f + "/.env", encoding: .utf8), let ex = try? String(contentsOfFile: f + "/" + file, encoding: .utf8) else { break }
                let have = ProjectHealth.values(env), missing = ProjectHealth.values(ex).keys.filter { have[$0] == nil }.sorted()
                if !missing.isEmpty { add(.init(kind: .settings, title: missing.count == 1 ? "A new setting is missing from .env" : "\(missing.count) new settings are missing from .env", detail: label(dir) + " · " + missing.prefix(4).joined(separator: ", "), command: nil, folder: f)) }
            case ".gitmodules": add(.init(kind: .submodules, title: "Submodules changed", detail: label(""), command: "git submodule update --init --recursive", folder: root))
            default: break
            }
            guard status == "A" else { continue }
            let rules: [(String, (String) -> Bool, String, String)] = [
                ("database/migrations/", { $0.hasSuffix(".php") }, "artisan", "php artisan migrate"),
                ("prisma/migrations/", { $0.hasSuffix(".sql") }, "prisma", "npx prisma migrate deploy"),
                ("db/migrate/", { $0.hasSuffix(".rb") }, "bin/rails", "bin/rails db:migrate"),
            ]
            for (folder, match, marker, command) in rules where match(file) {
                guard let at = path.range(of: folder), at.lowerBound == path.startIndex || path[path.index(before: at.lowerBound)] == "/",
                      let d = up(String(path[..<at.lowerBound].dropLast()), { exists($0 + "/" + marker) }) else { continue }
                migrations[d, default: (command, 0)].1 += 1
            }
            if path.contains("migrations/"), file.hasSuffix(".py"), file != "__init__.py", let d = up(dir, { exists($0 + "/manage.py") }) {
                let f = full(d), py = [".venv", "venv"].first { exists(f + "/" + $0) }.map { $0 + "/bin/python" } ?? "python3"
                migrations[d, default: (py + " manage.py migrate", 0)].1 += 1
            }
        }
        // A submodule's recorded commit moved without .gitmodules changing.
        if exists(root + "/.gitmodules"), GitCLI.run(root, ["diff", "--raw", "--no-abbrev", from, to]).text.contains("160000 ") {
            add(.init(kind: .submodules, title: "Submodules changed", detail: label(""), command: "git submodule update --init --recursive", folder: root))
        }
        for (d, m) in migrations.sorted(by: { $0.key < $1.key }) {
            add(.init(kind: .migrations, title: m.1 == 1 ? "1 new database migration" : "\(m.1) new database migrations", detail: label(d), command: m.0, folder: full(d)))
        }
        let order: [Kind] = [.submodules, .packages, .settings, .migrations]
        return out.enumerated().sorted { (order.firstIndex(of: $0.element.kind)!, $0.offset) < (order.firstIndex(of: $1.element.kind)!, $1.offset) }.map(\.element)
    }
}
