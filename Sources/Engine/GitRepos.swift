import Foundation

/// Runs git for the Git screens. Reading never takes a lock or runs the project's fsmonitor; writing runs with the
/// PATH a terminal has, so commit hooks, git-lfs and signing find their tools. git never waits for typed input.
enum GitCLI {
    struct Output: Sendable {
        var status: Int32, data: Data, err: String, timedOut = false
        var ok: Bool { status == 0 }
        var text: String { String(decoding: data, as: UTF8.self) }
        var line: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    /// The real git. /usr/bin/git only looks it up in the developer tools, and does so again on every call, which takes
    /// ten times longer than most of the commands here.
    static let binary: String = {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); p.arguments = ["-f", "git"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "/usr/bin/git" }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        let s = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 && FileManager.default.isExecutableFile(atPath: s) ? s : "/usr/bin/git"
    }()
    private final class Box: @unchecked Sendable { let lock = NSLock(); var d = Data(); func set(_ x: Data) { lock.lock(); d = x; lock.unlock() }; var value: Data { lock.lock(); defer { lock.unlock() }; return d } }

    static func environment(reading: Bool) -> [String: String] {
        // A GIT_DIR or GIT_INDEX_FILE inherited from whatever started Devtop would point git at another repository.
        var e = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        e["HOME"] = e["HOME"] ?? NSHomeDirectory()
        e["PATH"] = AgentCLI.loginPath ?? "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
        e["GIT_TERMINAL_PROMPT"] = "0"; e["GIT_EDITOR"] = "true"; e["GIT_MERGE_AUTOEDIT"] = "no"
        e["LC_ALL"] = nil; e["LC_MESSAGES"] = "C"; e["LANGUAGE"] = "en" // messages are read below
        if e["LANG"] == nil { e["LANG"] = "en_US.UTF-8" }
        if reading { e["GIT_OPTIONAL_LOCKS"] = "0" }
        return e
    }

    static func run(_ root: String, _ args: [String], input: String? = nil, timeout: Double = 30, reading: Bool = true, cancel: GitCancel? = nil) -> Output {
        launch(binary, ["-C", root, "-c", "core.quotePath=false"] + (reading ? ["-c", "core.fsmonitor=false"] : []) + args, environment: environment(reading: reading), input: input, timeout: timeout, cancel: cancel)
    }
    static func launch(_ tool: String, _ args: [String], environment: [String: String], input: String? = nil, timeout: Double, cancel: GitCancel? = nil) -> Output {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.environment = environment
        p.standardOutput = out; p.standardError = err
        let stdin = input.map { _ in Pipe() }
        p.standardInput = stdin ?? FileHandle.nullDevice
        let ended = p.signalsEnd()
        guard cancel?.cancelled != true, (try? p.run()) != nil else { return Output(status: -1, data: Data(), err: "\((tool as NSString).lastPathComponent) couldn't be started.") }
        cancel?.attach(p)
        let o = Box(), e = Box(), group = DispatchGroup()
        for (pipe, box) in [(out, o), (err, e)] { DispatchQueue.global().async(group: group) { box.set(pipe.fileHandleForReading.readDataToEndOfFile()) } }
        if let input, let stdin {
            DispatchQueue.global().async { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)); try? stdin.fileHandleForWriting.close() }
        }
        let late = Box()
        // Weakly: a cancelled timer is kept until its time comes, and with it would be the pipes, their open files and
        // the environment of every command run in the last half minute.
        let stop = DispatchWorkItem { [weak p] in if let p, p.isRunning { late.set(Data([1])); p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        ended.wait(); stop.cancel()
        // A hook may leave something running that holds the pipe open: its output isn't waited for.
        _ = group.wait(timeout: .now() + 3)
        return Output(status: p.terminationStatus, data: o.value, err: String(decoding: e.value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), timedOut: !late.value.isEmpty)
    }
    /// The output when git succeeds.
    static func read(_ root: String, _ args: [String], timeout: Double = 30) -> String? {
        let r = run(root, args, timeout: timeout); return r.ok ? r.text : nil
    }
}

extension Process {
    /// Signalled the moment it ends. `waitUntilExit` notices only some 60 ms later, far longer than git itself takes.
    /// Call before `run()`.
    func signalsEnd() -> DispatchSemaphore {
        let s = DispatchSemaphore(value: 0)
        terminationHandler = { _ in s.signal() }
        return s
    }
}

/// Stops a git command that is taking too long (a fetch, or a commit's hooks).
public final class GitCancel: @unchecked Sendable {
    private let lock = NSLock(); private var process: Process?; private var stopped = false
    public init() {}
    public var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func attach(_ p: Process) { lock.lock(); process = p; let s = stopped; lock.unlock(); if s { p.terminate() } }
    public func cancel() { lock.lock(); stopped = true; let p = process; lock.unlock(); if let p, p.isRunning { p.terminate() } }
}

/// A repository that belongs to a project: the project's own, one it sits inside (a folder of a monorepo), or one of
/// several inside it (an umbrella folder with api/ and web/ each a repository, submodules, clones git ignores).
public struct GitRepo: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable { case project, enclosing, child, submodule, worktree }
    public let root: String
    public let kind: Kind
    /// Relative to the project: "" for its own repository, "services/api" for one inside it.
    public let folder: String
    /// For a project inside a bigger repository: its folder there. Only changes under it are shown and committed.
    public let scope: String
    public var id: String { root }
    public init(root: String, kind: Kind, folder: String = "", scope: String = "") { self.root = root; self.kind = kind; self.folder = folder; self.scope = scope }
    public var name: String { folder.isEmpty ? (root as NSString).lastPathComponent : folder }

    static let skip: Set<String> = ["node_modules", "vendor", "Pods", "Carthage", "DerivedData", "build", "dist", "target", "storage", "venv", "env", "__pycache__", "site-packages", "bower_components", "coverage", "out"]

    /// Where a `.git` really is: the folder itself, or where a worktree's or submodule's `.git` file points. Nil when it's neither.
    static func gitDir(_ dir: String) -> String? {
        let g = dir + "/.git"
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: g, isDirectory: &isDir) else { return nil }
        if isDir.boolValue { return FileManager.default.fileExists(atPath: g + "/HEAD") ? g : nil }
        guard let t = try? String(contentsOfFile: g, encoding: .utf8), t.hasPrefix("gitdir:") else { return nil }
        let p = t.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.hasPrefix("/") ? p : ((dir + "/" + p) as NSString).standardizingPath
    }

    /// Every repository of a project. Its own comes first, then the ones inside it by folder.
    public static func find(_ project: String, home: String = NSHomeDirectory(), depth: Int = 4) -> [GitRepo] {
        var out: [GitRepo] = []
        if let g = gitDir(project) {
            out.append(GitRepo(root: project, kind: g.contains("/worktrees/") ? .worktree : .project))
        } else if let up = enclosing(project, home: home) { out.append(up) }
        let fm = FileManager.default
        // Submodules are listed by name: they often live in folders the walk skips, such as vendor/.
        let modules = Set(submodules(project))
        var seen = Set<String>()
        func add(_ rel: String) {
            guard let g = gitDir(project + "/" + rel), seen.insert(rel).inserted else { return }
            out.append(GitRepo(root: project + "/" + rel, kind: modules.contains(rel) || g.contains("/modules/") ? .submodule : g.contains("/worktrees/") ? .worktree : .child, folder: rel))
        }
        modules.sorted().forEach(add)
        var level = [""], visited = 0
        for _ in 0..<depth {
            var next: [String] = []
            for rel in level {
                let base = rel.isEmpty ? project : project + "/" + rel
                for n in folders(base) where !n.hasPrefix(".") && !skip.contains(n) {
                    let r = rel.isEmpty ? n : rel + "/" + n, full = project + "/" + r
                    visited += 1
                    if fm.fileExists(atPath: full + "/.git") { add(r) } else { next.append(r) }
                }
                if visited > 6000 { break }
            }
            level = next
            if visited > 6000 { break }
        }
        let own = out.filter { $0.folder.isEmpty }
        return own + out.filter { !$0.folder.isEmpty }.sorted { $0.folder.localizedStandardCompare($1.folder) == .orderedAscending }
    }
    /// The folders in a folder. Linked ones are left out: following them could leave the project or go round in circles.
    private static func folders(_ path: String) -> [String] {
        guard let d = opendir(path) else { return [] }
        defer { closedir(d) }
        var out: [String] = []
        while let e = readdir(d) {
            guard e.pointee.d_type == DT_DIR else { continue }
            out.append(withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } })
        }
        return out.sorted()
    }
    static func submodules(_ root: String) -> [String] {
        guard FileManager.default.fileExists(atPath: root + "/.gitmodules"),
              let t = GitCLI.read(root, ["config", "--file", ".gitmodules", "--get-regexp", "^submodule\\..*\\.path$"]) else { return [] }
        return t.split(separator: "\n").compactMap { l in
            guard let s = l.firstIndex(of: " ") else { return nil }
            let p = String(l[l.index(after: s)...])
            return p.hasPrefix("/") || p.split(separator: "/").contains("..") ? nil : p
        }
    }
    /// The repository a project's folder is part of. The home folder's own (dotfiles) doesn't count, nor one that ignores the project.
    static func enclosing(_ project: String, home: String) -> GitRepo? {
        var dir = (project as NSString).deletingLastPathComponent
        while dir.count > 1, dir != home, !home.hasPrefix(dir + "/") {
            if gitDir(dir) != nil {
                let scope = String(project.dropFirst(dir.count + 1))
                return GitCLI.run(dir, ["check-ignore", "-q", "--", scope]).status == 0 ? nil : GitRepo(root: dir, kind: .enclosing, scope: scope)
            }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return nil
    }
}

/// One app of a monorepo: its share of the changes, and of the commits to push and to pull.
public struct GitApp: Sendable, Equatable, Identifiable {
    /// Relative to the repository.
    public let folder: String
    public var changed = 0, toPush = 0, toPull = 0
    public var last: Date?, subject = ""
    public var id: String { folder }
    public init(folder: String, changed: Int = 0, toPush: Int = 0, toPull: Int = 0, last: Date? = nil, subject: String = "") { self.folder = folder; self.changed = changed; self.toPush = toPush; self.toPull = toPull; self.last = last; self.subject = subject }
    public var quiet: Bool { changed + toPush + toPull == 0 }

    /// The apps and packages in a folder that make it a monorepo: two or more, or one under workspace tooling. Empty otherwise.
    public static func folders(_ root: String) -> [String] {
        let fm = FileManager.default
        func has(_ f: String) -> Bool { fm.fileExists(atPath: root + "/" + f) }
        // Python, Java and Kotlin apps often have no manifest the rest of Devtop looks for.
        let more = StackSuggest.subfolders(root).filter { d in ["requirements.txt", "pom.xml", "build.gradle", "build.gradle.kts"].contains { has(d + "/" + $0) } }
        let all = Array(Set(ProjectPart.read(root).map(\.folder).filter { !$0.isEmpty } + more)).sorted()
        // A main app at the root beside one helper in a folder isn't a monorepo.
        let tooling = ["pnpm-workspace.yaml", "turbo.json", "nx.json", "lerna.json", "go.work", "rush.json"].contains(where: has)
            || (try? String(contentsOfFile: root + "/package.json", encoding: .utf8))?.contains("\"workspaces\"") == true
        return all.count > 1 || all.count == 1 && tooling ? all : []
    }
    /// The app a file belongs to: the deepest folder that holds it. Nil for what is shared.
    public static func of(_ path: String, _ folders: [String]) -> String? {
        folders.filter { path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }
}

/// How a project's folder is put together, for saying so on its page.
public struct GitShape: Sendable, Equatable {
    /// Repositories in it, not counting one it is part of.
    public var repos = 0
    /// The apps when one repository holds them all.
    public var apps: [String] = []
    /// Apps in no repository, beside others that are: nothing in them is kept or shared.
    public var loose: [String] = []
    public init(repos: Int = 0, apps: [String] = [], loose: [String] = []) { self.repos = repos; self.apps = apps; self.loose = loose }
    public static func read(_ project: String, repos found: [GitRepo]? = nil) -> GitShape {
        let repos = found ?? GitRepo.find(project), inside = repos.filter { !$0.folder.isEmpty }.map(\.folder)
        let folders = GitApp.folders(project)
        guard !repos.contains(where: { $0.folder.isEmpty }) else { return GitShape(repos: repos.filter { $0.kind != .enclosing }.count, apps: folders.filter { f in !inside.contains { f == $0 || f.hasPrefix($0 + "/") } }) }
        guard !inside.isEmpty else { return GitShape() }
        let apps = Set(folders + ProjectPart.read(project).map(\.folder).filter { !$0.isEmpty })
        return GitShape(repos: repos.count, loose: apps.filter { f in !inside.contains { f == $0 || f.hasPrefix($0 + "/") || $0.hasPrefix(f + "/") } }.sorted())
    }
    /// "Monorepo · 3 apps", "11 repositories"; nil for a project that is simply one repository.
    public var title: String? {
        if repos > 1 || repos == 1 && !loose.isEmpty { return "\(repos) \(repos == 1 ? "repository" : "repositories")" + (loose.isEmpty ? "" : " · \(loose.count) not in git") }
        return apps.isEmpty ? nil : "Monorepo · \(apps.count) \(apps.count == 1 ? "app" : "apps")"
    }
}

/// One changed file, or a new folder git lists as one line.
public struct GitFile: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case modified, added, deleted, renamed, new, conflicted }
    public enum Warning: Sendable, Equatable { case secret(String), large(Int64) }
    /// Relative to the repository.
    public var path: String
    public var from: String?
    public var kind: Kind
    public var staged = false, unstaged = false
    public var folder = false
    /// Files in a new folder.
    public var count: Int?
    public var added: Int?, removed: Int?
    /// A submodule: whether a different commit is checked out, and whether files inside it changed.
    public var submodule: (moved: Bool, dirty: Bool)?
    /// Looks private (.env, a key) or too large to push; not ticked unless you choose it.
    public var warning: Warning?
    /// Repositories inside a new folder: each is committed on its own, so they are left out of this commit.
    public var inner: [String] = []
    /// Why it can't be part of a commit here.
    public var blocked: String?
    /// The staging area says something the file on disk doesn't, so committing the file would commit something else.
    public var indexOnly = false
    public var id: String { path }
    /// Staged in part: some of its changes are in the staging area and some aren't.
    public var partly: Bool { staged && unstaged || indexOnly }
    public init(path: String, kind: Kind, from: String? = nil, staged: Bool = false, unstaged: Bool = true, added: Int? = nil, removed: Int? = nil) {
        self.path = path; self.kind = kind; self.from = from; self.staged = staged; self.unstaged = unstaged; self.added = added; self.removed = removed
    }
    public static func == (a: GitFile, b: GitFile) -> Bool {
        a.path == b.path && a.from == b.from && a.kind == b.kind && a.staged == b.staged && a.unstaged == b.unstaged && a.folder == b.folder && a.count == b.count
            && a.added == b.added && a.removed == b.removed && a.submodule?.moved == b.submodule?.moved && a.submodule?.dirty == b.submodule?.dirty
            && a.warning == b.warning && a.inner == b.inner && a.blocked == b.blocked && a.indexOnly == b.indexOnly
    }

    /// Files that shouldn't be shared by accident.
    static func secret(_ path: String) -> Bool {
        let n = (path as NSString).lastPathComponent.lowercased()
        if n == ".env" || n.hasPrefix(".env.") { return ![".example", ".sample", ".template", ".dist", ".test", ".testing"].contains(where: n.hasSuffix) }
        return ["id_rsa", "id_ed25519", "id_ecdsa", "credentials.json", "service-account.json", ".npmrc", ".netrc", ".pgpass", "auth.json"].contains(n)
            || [".pem", ".p12", ".pfx", ".key", ".keystore", ".jks", ".mobileprovision"].contains(where: n.hasSuffix)
    }
}

/// Where a repository stands: its branch, what changed, and how it compares with its remote.
public struct GitState: Sendable, Equatable, Identifiable {
    public enum Operation: String, Sendable { case merge = "merge", rebase = "rebase", cherryPick = "cherry-pick", revert = "revert", bisect = "bisect" }
    public let repo: GitRepo
    public var branch: String?           // nil when no branch is checked out
    public var head: String?             // nil before the first commit
    public var upstream: String?
    /// The branch had a remote branch that no longer exists.
    public var gone = false
    public var ahead = 0, behind = 0
    /// Commits on no remote, for a branch that was never pushed.
    public var unpublished = 0
    public var files: [GitFile] = []
    /// Changed files in the same repository but outside this project's folder.
    public var elsewhere = 0
    public var operation: Operation?
    public var remotes: [String] = []
    public var web: URL?
    public var fetched: Date?
    /// The last fetch reached nothing, so the counts may be old.
    public var unreached = false
    public var stashes = 0
    /// The apps when this repository is a monorepo.
    public var apps: [GitApp] = []
    public var last: (date: Date, subject: String)?
    public var id: String { repo.root }
    public init(repo: GitRepo, branch: String? = nil, head: String? = nil) { self.repo = repo; self.branch = branch; self.head = head }
    public static func == (a: GitState, b: GitState) -> Bool {
        a.repo == b.repo && a.branch == b.branch && a.head == b.head && a.upstream == b.upstream && a.gone == b.gone && a.ahead == b.ahead && a.behind == b.behind
            && a.unpublished == b.unpublished && a.files == b.files && a.elsewhere == b.elsewhere && a.operation == b.operation && a.remotes == b.remotes && a.web == b.web
            && a.fetched == b.fetched && a.unreached == b.unreached && a.stashes == b.stashes && a.apps == b.apps && a.last?.date == b.last?.date && a.last?.subject == b.last?.subject
    }
    public var conflicts: [GitFile] { files.filter { $0.kind == .conflicted } }
    public var toPush: Int { upstream == nil || gone ? unpublished : ahead }
    /// On a branch that was never pushed, in a repository that has somewhere to push to.
    public var unpublishedBranch: Bool { branch != nil && head != nil && !remotes.isEmpty && (upstream == nil || gone) }
    public var needsAttention: Bool { !files.isEmpty || toPush > 0 || behind > 0 || operation != nil || (branch == nil && repo.kind != .submodule) }
    public var place: String { branch ?? head.map { "at " + $0.prefix(7) } ?? "no commits" }
    public var summary: String {
        var p = [place]
        if !files.isEmpty { p.append("\(files.count) changed") }
        if toPush > 0 { p.append("↑\(toPush)") }
        if behind > 0 { p.append("↓\(behind)") }
        return p.joined(separator: " · ")
    }

    /// Reads a repository. `inner` are the project's other repositories: their folders are never part of this one's changes.
    public static func read(_ repo: GitRepo, inner: [GitRepo] = [], counts: Bool = true) -> GitState? {
        let r = GitCLI.run(repo.root, ["status", "--porcelain=v2", "--branch", "--untracked-files=normal", "-z"], timeout: 60)
        guard r.ok else { return nil }
        var s = parse(r.data, repo: repo)
        let root = repo.root, fm = FileManager.default
        // Repositories inside this one show as a new folder unless git ignores them or they're submodules.
        let nested = inner.filter { $0.root != root && $0.root.hasPrefix(root + "/") }.map { String($0.root.dropFirst(root.count + 1)) }
        s.files.removeAll { f in f.folder && (nested.contains(f.path.dropLast(f.path.hasSuffix("/") ? 1 : 0).description) || GitRepo.gitDir(root + "/" + f.path) != nil) }
        if !repo.scope.isEmpty {
            let here = s.files.filter { $0.path.hasPrefix(repo.scope + "/") || $0.from?.hasPrefix(repo.scope + "/") ?? false || repo.scope.hasPrefix($0.path) && $0.folder }
            s.elsewhere = s.files.count - here.count; s.files = here
        }
        var folders = 0
        for i in s.files.indices {
            let f = s.files[i], full = root + "/" + f.path
            if f.folder, folders < 25 {
                folders += 1
                s.files[i].inner = nested.filter { $0.hasPrefix(f.path) }
                let list = (GitCLI.read(root, ["ls-files", "--others", "--exclude-standard", "-z", "--", ":(top,literal)" + f.path]) ?? "").split(separator: "\0").map(String.init).filter { !$0.hasSuffix("/") }
                s.files[i].count = list.count
                if let x = list.first(where: GitFile.secret) { s.files[i].warning = .secret((x as NSString).lastPathComponent) }
                if list.isEmpty { s.files[i].blocked = "Only holds repositories of its own. Commit in those instead." }
            } else if !f.folder, f.kind == .new || f.kind == .added {
                if GitFile.secret(f.path) { s.files[i].warning = .secret((f.path as NSString).lastPathComponent) }
                else if let n = (try? fm.attributesOfItem(atPath: full))?[.size] as? Int64, n > 50 << 20 { s.files[i].warning = .large(n) }
            }
            // Taken out of git on purpose (git rm --cached): the file is still there, and committing it would add it back.
            if f.kind == .deleted, f.staged, fm.fileExists(atPath: full) { s.files[i].indexOnly = true }
        }
        if counts, !s.files.isEmpty {
            let n = numstat(GitCLI.run(root, ["diff", "--numstat", "-z", "--no-ext-diff", "--no-textconv", "-M", s.head == nil ? emptyTree(root) : "HEAD"]).data)
            for i in s.files.indices { if let c = n[s.files[i].path] { s.files[i].added = c.0; s.files[i].removed = c.1 } }
        }
        let dir = GitRepo.gitDir(root) ?? root + "/.git"
        for (f, o) in [("MERGE_HEAD", Operation.merge), ("rebase-merge", .rebase), ("rebase-apply", .rebase), ("CHERRY_PICK_HEAD", .cherryPick), ("REVERT_HEAD", .revert), ("BISECT_LOG", .bisect)]
        where s.operation == nil && fm.fileExists(atPath: dir + "/" + f) { s.operation = o }
        s.remotes = (GitCLI.read(root, ["remote"]) ?? "").split(separator: "\n").map(String.init)
        if let main = defaultRemote(s.remotes, root: root), let u = GitCLI.read(root, ["remote", "get-url", main]) { s.web = Git.web(u.trimmingCharacters(in: .whitespacesAndNewlines)) }
        // Git empties this file when a fetch starts and fills it when it worked.
        if let f = try? fm.attributesOfItem(atPath: dir + "/FETCH_HEAD") {
            if (f[.size] as? Int ?? 0) > 0 { s.fetched = f[.modificationDate] as? Date } else { s.unreached = true }
        }
        s.stashes = (GitCLI.read(root, ["stash", "list", "--format=%H"]) ?? "").split(separator: "\n").count
        if s.head != nil {
            s.last = Git.lastCommit(root)
            if s.upstream == nil || s.gone, !s.remotes.isEmpty { s.unpublished = Int(GitCLI.run(root, ["rev-list", "--count", "HEAD", "--not", "--remotes"]).line) ?? 0 }
        }
        if repo.kind != .enclosing {
            let folders = GitApp.folders(root).filter { f in !nested.contains { f == $0 || f.hasPrefix($0 + "/") } }
            s.apps = folders.map { f in
                let path = ["--", ":(top,literal)" + f]
                func count(_ range: [String]) -> Int { Int(GitCLI.run(root, ["rev-list", "--count"] + range + path).line) ?? 0 }
                var a = GitApp(folder: f)
                // A new folder may hold a whole app, or be inside one.
                a.changed = s.files.filter { GitApp.of($0.path, folders) == f || $0.folder && (f + "/").hasPrefix($0.path) }.count
                guard s.head != nil else { return a }
                if s.toPush > 0 { a.toPush = count(s.upstream == nil || s.gone ? ["HEAD", "--not", "--remotes"] : ["@{upstream}..HEAD"]) }
                if s.behind > 0 { a.toPull = count(["HEAD..@{upstream}"]) }
                let p = GitCLI.run(root, ["log", "-1", "--format=%ct%x09%s"] + path).line.split(separator: "\t", maxSplits: 1)
                if p.count == 2, let t = Double(p[0]) { a.last = Date(timeIntervalSince1970: t); a.subject = String(p[1]) }
                return a
            }
        }
        return s
    }

    static func defaultRemote(_ remotes: [String], root: String) -> String? {
        if remotes.count < 2 { return remotes.first }
        let set = GitCLI.run(root, ["config", "--get", "remote.pushDefault"]).line
        return remotes.contains(set) ? set : remotes.contains("origin") ? "origin" : remotes.first
    }
    /// The tree with nothing in it, to compare a repository's first commit with.
    static func emptyTree(_ root: String) -> String { GitCLI.run(root, ["hash-object", "-t", "tree", "/dev/null"]).line }

    static func parse(_ data: Data, repo: GitRepo) -> GitState {
        var s = GitState(repo: repo), hasCounts = false
        let records = String(decoding: data, as: UTF8.self).components(separatedBy: "\0")
        var i = 0
        func file(_ xy: Substring, _ sub: Substring, _ path: String, from: String? = nil) {
            let x = xy.first!, y = xy.last!
            let kind: GitFile.Kind = from != nil ? .renamed : x == "D" || y == "D" ? .deleted : x == "A" || y == "A" ? .added : .modified
            var f = GitFile(path: path, kind: kind, from: from, staged: x != ".", unstaged: y != ".")
            if sub.hasPrefix("S") {
                let c = Array(sub)
                f.submodule = (c[1] == "C", c[2] == "M" || c[3] == "U")
                if c[1] != "C", !f.staged { f.blocked = "Files inside this submodule changed. Commit them in the submodule first, then its new commit here." }
            }
            s.files.append(f)
        }
        while i < records.count {
            let l = records[i]; i += 1
            if l.hasPrefix("# branch.oid ") { let o = String(l.dropFirst(13)); s.head = o == "(initial)" ? nil : o }
            else if l.hasPrefix("# branch.head ") { let b = String(l.dropFirst(14)); s.branch = b == "(detached)" ? nil : b }
            else if l.hasPrefix("# branch.upstream ") { s.upstream = String(l.dropFirst(18)) }
            else if l.hasPrefix("# branch.ab ") {
                let p = l.dropFirst(12).split(separator: " "); hasCounts = true
                if p.count == 2 { s.ahead = Int(p[0].dropFirst()) ?? 0; s.behind = Int(p[1].dropFirst()) ?? 0 }
            } else if l.hasPrefix("1 ") {
                let p = l.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                if p.count == 9 { file(p[1], p[2], String(p[8])) }
            } else if l.hasPrefix("2 ") {
                let p = l.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                if p.count == 10, i < records.count { file(p[1], p[2], String(p[9]), from: records[i]) }
                i += 1
            } else if l.hasPrefix("u ") {
                let p = l.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                if p.count == 11 { s.files.append(GitFile(path: String(p[10]), kind: .conflicted)) }
            } else if l.hasPrefix("? ") {
                var f = GitFile(path: String(l.dropFirst(2)), kind: .new)
                f.folder = f.path.hasSuffix("/")
                if !s.files.contains(where: { $0.path == f.path }) { s.files.append(f) }
            }
        }
        s.gone = s.upstream != nil && !hasCounts && s.head != nil
        return s
    }

    /// `git diff --numstat -z`: lines added and removed per file (by its new name after a rename). Binary files have none.
    static func numstat(_ data: Data) -> [String: (Int, Int)] {
        var out: [String: (Int, Int)] = [:]
        let r = String(decoding: data, as: UTF8.self).components(separatedBy: "\0")
        var i = 0
        while i < r.count {
            let p = r[i].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false); i += 1
            guard p.count == 3 else { continue }
            var path = String(p[2])
            if path.isEmpty { guard i + 1 < r.count else { break }; path = r[i + 1]; i += 2 }
            if let a = Int(p[0]), let d = Int(p[1]) { out[path] = (a, d) }
        }
        return out
    }
}
