import Foundation

/// A second copy of a project on another branch, side by side with the first: a git worktree in a sibling folder,
/// with its own .env, port and address, so both can run at once.
public enum BranchPreview {
    public struct Preview: Sendable, Equatable, Identifiable {
        public let folder: String, branch: String
        public var id: String { folder }
        public init(folder: String, branch: String) { self.folder = folder; self.branch = branch }
    }

    /// "feature/cart" → "feature-cart": safe in a folder name and a domain label.
    public static func slug(_ branch: String) -> String {
        let s = branch.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(s).split(separator: "-").joined(separator: "-").prefix(40).description
    }
    /// Where the preview goes: next to the project, as "<project>-<branch>".
    public static func folder(root: String, branch: String) -> String {
        (root as NSString).deletingLastPathComponent + "/" + (root as NSString).lastPathComponent + "-" + slug(branch)
    }
    /// "shop.test" for branch "feature/cart" → "feature-cart.shop.test".
    public static func domain(_ base: String, branch: String) -> String {
        slug(branch) + "." + (base.hasPrefix("*.") ? String(base.dropFirst(2)) : base)
    }

    /// Local and remote branches, newest commit first, without the one checked out.
    public static func branches(_ root: String) -> [String] {
        let out = git(root, ["for-each-ref", "--sort=-committerdate", "--format=%(refname:short)", "refs/heads", "refs/remotes"]).out
        let current = Git.branch(root)
        var seen = Set<String>(), list: [String] = []
        for line in out.split(separator: "\n").map(String.init) {
            if line.hasSuffix("/HEAD") || line == "origin" { continue }
            let name = line.hasPrefix("origin/") ? String(line.dropFirst(7)) : line
            if name == current || !seen.insert(name).inserted { continue }
            list.append(name)
        }
        return list
    }
    /// The project's other worktrees.
    public static func previews(_ root: String) -> [Preview] {
        parse(git(root, ["worktree", "list", "--porcelain"]).out, main: root)
    }
    static func parse(_ porcelain: String, main: String) -> [Preview] {
        var out: [Preview] = [], folder: String?
        for line in porcelain.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("worktree ") { folder = String(line.dropFirst(9)) }
            else if line.hasPrefix("branch refs/heads/"), let f = folder, (f as NSString).standardizingPath != (main as NSString).standardizingPath {
                out.append(Preview(folder: f, branch: String(line.dropFirst(18))))
            }
        }
        return out
    }

    /// Creates the worktree, checking out `branch` (made from the current one when `create` is set), and copies the
    /// project's untracked .env files across. Returns the folder.
    public static func create(root: String, branch: String, create: Bool) throws -> String {
        let folder = folder(root: root, branch: branch)
        guard !FileManager.default.fileExists(atPath: folder) else { throw Failure("\((folder as NSString).lastPathComponent) already exists next to the project.") }
        let args = create ? ["worktree", "add", "-b", branch, folder] : ["worktree", "add", folder, branch]
        let r = git(root, args)
        guard r.ok else { throw Failure(r.err.isEmpty ? "git couldn't create the worktree." : r.err) }
        copyEnv(from: root, to: folder)
        return folder
    }
    /// .env files git doesn't track, in the root and one level down (monorepo parts like api/ and web/).
    static func copyEnv(from root: String, to folder: String) {
        let fm = FileManager.default
        var dirs = [""]
        for d in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where !d.hasPrefix(".") && d != "node_modules" && d != "vendor" {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: root + "/" + d, isDirectory: &isDir), isDir.boolValue { dirs.append(d + "/") }
        }
        for d in dirs {
            for f in (try? fm.contentsOfDirectory(atPath: root + "/" + d)) ?? [] where f.hasPrefix(".env") && !f.hasSuffix(".example") && f != ".env.devtop-backup" {
                let to = folder + "/" + d + f
                if !fm.fileExists(atPath: to), fm.fileExists(atPath: folder + "/" + d) { try? fm.copyItem(atPath: root + "/" + d + f, toPath: to) }
            }
        }
    }
    public struct PullRequest: Sendable, Equatable, Identifiable, Decodable {
        public let number: Int, title: String, headRefName: String
        public let author: Author?
        public struct Author: Sendable, Equatable, Decodable { public let login: String }
        public var id: Int { number }
        public var branch: String { "pr-\(number)" }
        public init(number: Int, title: String, headRefName: String, author: String?) {
            self.number = number; self.title = title; self.headRefName = headRefName; self.author = author.map(Author.init)
        }
    }
    /// Open pull requests, through the GitHub CLI. Nil when gh isn't installed or signed in, or the repository isn't on GitHub.
    public static func pullRequests(_ root: String) -> [PullRequest]? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.userArgs("cd \(Shell.quote(root)) && gh pr list --state open --limit 30 --json number,title,headRefName,author")
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return try? JSONDecoder().decode([PullRequest].self, from: d)
    }
    /// Fetches a pull request's commits into a local branch "pr-<number>" (forks included).
    public static func fetch(_ root: String, pr: Int) throws {
        let r = git(root, ["fetch", "--quiet", "origin", "+pull/\(pr)/head:pr-\(pr)"])
        guard r.ok else { throw Failure(r.err.isEmpty ? "The pull request couldn't be fetched." : r.err) }
    }

    /// Removes the worktree. Its branch stays; uncommitted changes there are lost.
    public static func remove(root: String, folder: String) throws {
        let r = git(root, ["worktree", "remove", "--force", folder])
        guard r.ok else { throw Failure(r.err) }
    }

    public struct Failure: Error, LocalizedError { public let message: String; init(_ m: String) { message = m }; public var errorDescription: String? { message } }

    static func git(_ root: String, _ args: [String]) -> (ok: Bool, out: String, err: String) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", root] + args
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (false, "", "git isn't available.") }
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
