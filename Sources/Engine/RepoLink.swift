import Foundation

/// "Run with Devtop" links: `devtop://clone?repo=https://github.com/owner/name`, from a button in a project's README.
/// Any web page can open such a link, so this only reads and checks it. Nothing is cloned until the person agrees in
/// Devtop, and only plain HTTPS addresses of a repository on GitHub, GitLab or Bitbucket are accepted.
public enum RepoLink {
    /// A repository a link asked for, in one canonical shape.
    public struct Repo: Equatable, Sendable {
        public let host: String
        /// Owner, then any groups (GitLab), then the repository's name, without `.git`.
        public let path: [String]
        public var name: String { path.last ?? "" }
        public var owner: String { path.first ?? "" }
        /// What `git clone` is given.
        public var cloneURL: String { "https://\(host)/\(path.joined(separator: "/")).git" }
        /// The repository's page, to show the person.
        public var webURL: String { "https://\(host)/\(path.joined(separator: "/"))" }
        public var display: String { "\(host)/\(path.joined(separator: "/"))" }
    }

    /// The hosts a link may name. Others would let a page send Devtop to clone from anywhere.
    public static let hosts: Set<String> = ["github.com", "gitlab.com", "bitbucket.org"]

    /// The repository a `devtop://clone?repo=…` link names, or why it can't be used.
    public static func parse(link: URL) -> Result<Repo, Problem> {
        guard link.scheme?.lowercased() == "devtop", link.host?.lowercased() == "clone" else { return .failure(.notALink) }
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let repos = items.filter { $0.name == "repo" }
        guard repos.count == 1, let value = repos[0].value, !value.isEmpty else { return .failure(.noRepo) }
        return parse(repo: value)
    }

    /// Checks an address someone gave as a repository.
    public static func parse(repo raw: String) -> Result<Repo, Problem> {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard s.count <= 300, !s.contains(where: { $0.isWhitespace || $0.isNewline || $0 == "\\" }),
              let c = URLComponents(string: s), let scheme = c.scheme?.lowercased() else { return .failure(.unreadable) }
        guard scheme == "https" else { return .failure(.notHTTPS(scheme)) }
        guard let rawHost = c.host?.lowercased(), !rawHost.isEmpty else { return .failure(.unreadable) }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        guard hosts.contains(host) else { return .failure(.host(rawHost)) }
        // user:password@, :port, ?query and #fragment have no place in a repository's address.
        guard c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil else { return .failure(.extras) }
        var parts = c.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.first == "" { parts.removeFirst() }
        if parts.last == "" { parts.removeLast() }
        if var last = parts.last, last.lowercased().hasSuffix(".git") { last.removeLast(4); parts[parts.count - 1] = last }
        // GitLab groups may nest; GitHub and Bitbucket are always owner/name.
        let allowed = host == "gitlab.com" ? 2...4 : 2...2
        guard allowed.contains(parts.count) else { return .failure(.notARepo) }
        guard parts.allSatisfy(segmentOK) else { return .failure(.notARepo) }
        return .success(Repo(host: host, path: parts))
    }

    /// Letters, digits, `.`, `-` and `_`, as the hosts allow, and nothing that walks up a folder.
    static func segmentOK(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 100, s != ".", s != "..", !s.hasPrefix("."), !s.hasPrefix("-") else { return false }
        return s.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || "._-".unicodeScalars.contains($0) }
    }

    public enum Problem: Error, Equatable, Sendable {
        case notALink, noRepo, unreadable, notHTTPS(String), host(String), extras, notARepo
        public var message: String {
            switch self {
            case .notALink: "This isn't a Run with Devtop link."
            case .noRepo: "The link doesn't say which repository to clone."
            case .unreadable: "The repository's address in the link can't be read."
            case .notHTTPS(let s): "Devtop only clones over HTTPS, and this link uses \(s)."
            case .host(let h): "Devtop only clones from GitHub, GitLab and Bitbucket, and this link points to \(h)."
            case .extras: "The repository's address carries extra parts (a user name, port, query or fragment), so Devtop won't use it."
            case .notARepo: "The address doesn't name a repository (owner and name)."
            }
        }
    }

    // MARK: Where it goes

    /// What is at a folder the repository could be cloned into.
    public enum Target: Equatable, Sendable {
        /// Nothing yet: clone here.
        case new(String)
        /// Already a clone of this repository: add it as it is.
        case existing(String)
    }

    /// The folder to use under `parent`: its own name, or an existing clone of it there, or the name with -2, -3… when
    /// another folder already has it.
    public static func target(for repo: Repo, in parent: String, fm: FileManager = .default) -> Target {
        let base = (parent as NSString).expandingTildeInPath
        for i in 1...50 {
            let path = base + "/" + (i == 1 ? repo.name : "\(repo.name)-\(i)")
            if !fm.fileExists(atPath: path) { return .new(path) }
            if isClone(of: repo, at: path) { return .existing(path) }
        }
        return .new(base + "/" + repo.name + "-" + UUID().uuidString.prefix(6).lowercased())
    }

    /// Whether `folder` is a git repository whose origin is `repo` (over HTTPS or SSH, with or without .git).
    public static func isClone(of repo: Repo, at folder: String) -> Bool {
        guard let config = try? String(contentsOfFile: folder + "/.git/config", encoding: .utf8) else { return false }
        return origins(config).contains { same($0, repo) }
    }

    /// The `url` lines of `[remote "origin"]` in a git config.
    static func origins(_ config: String) -> [String] {
        var inOrigin = false, out: [String] = []
        for line in config.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { inOrigin = t.replacingOccurrences(of: " ", with: "") == "[remote\"origin\"]"; continue }
            if inOrigin, t.hasPrefix("url"), let eq = t.firstIndex(of: "=") {
                out.append(t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces))
            }
        }
        return out
    }

    /// Whether a remote's address is this repository: https://host/a/b(.git), ssh://git@host/a/b, git@host:a/b.
    static func same(_ remote: String, _ repo: Repo) -> Bool {
        var r = remote.trimmingCharacters(in: .whitespaces)
        if r.hasPrefix("git@"), let colon = r.firstIndex(of: ":"), !r.contains("://") {
            r = "https://" + r[r.index(r.startIndex, offsetBy: 4)..<colon] + "/" + r[r.index(after: colon)...]
        } else if r.lowercased().hasPrefix("ssh://") {
            let rest = String(r.dropFirst(6))
            r = "https://" + (rest.split(separator: "@", maxSplits: 1).last.map(String.init) ?? rest)
        }
        guard let c = URLComponents(string: r), let h = c.host?.lowercased() else { return false }
        let host = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
        var parts = c.path.split(separator: "/").map(String.init)
        if var last = parts.last, last.lowercased().hasSuffix(".git") { last.removeLast(4); parts[parts.count - 1] = last }
        return host == repo.host && parts.map { $0.lowercased() } == repo.path.map { $0.lowercased() }
    }

    // MARK: Cloning

    /// Clones `repo` into `folder` with the person's own git, which never asks for a password here: a private
    /// repository fails with git's message instead of waiting for input.
    public static func clone(_ repo: Repo, into folder: String, cancel: GitCancel? = nil) -> (ok: Bool, message: String) {
        let parent = (folder as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        let r = GitCLI.launch(GitCLI.binary, ["clone", "--", repo.cloneURL, folder], environment: GitCLI.environment(reading: false), timeout: 600, cancel: cancel)
        if r.ok { return (true, "") }
        if r.timedOut { return (false, "Cloning took longer than 10 minutes and was stopped.") }
        let lines = r.err.components(separatedBy: .newlines).filter { !$0.isEmpty && !$0.hasPrefix("Cloning into") }
        return (false, lines.suffix(3).joined(separator: "\n").isEmpty ? "git couldn't clone it." : lines.suffix(3).joined(separator: "\n"))
    }
}
