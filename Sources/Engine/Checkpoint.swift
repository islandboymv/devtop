import Foundation

/// A copy of a project's uncommitted work, kept in git under refs/devtop/checkpoints/ without touching the files, the
/// staging area or the branch. Untracked files are included; ignored ones are not. Nothing is pushed: the refs are local.
public enum Checkpoint {
    public struct Saved: Sendable, Equatable, Identifiable {
        public let ref: String, commit: String, date: Date, files: Int
        public var id: String { ref }
        public init(ref: String, commit: String, date: Date, files: Int) { self.ref = ref; self.commit = commit; self.date = date; self.files = files }
        /// Puts the saved files back over the working copy (files added since stay).
        public var restoreCommand: String { "git restore --source=\(commit.prefix(12)) --worktree -- ." }
        public var diffCommand: String { "git diff \(commit.prefix(12))" }
    }
    public static let prefix = "refs/devtop/checkpoints/"

    /// When uncommitted work is worth saving: many files, or changes left for a long time.
    public static func worthSaving(_ g: GitInfo, since last: Date?) -> Bool {
        let n = g.changed + g.untracked
        guard n > 0 else { return false }
        if let last, -last.timeIntervalSinceNow < 3600 { return false } // saved within the hour
        return n >= 40
    }

    public static func save(_ root: String, message: String = "Checkpoint", now: Date = Date()) throws -> Saved {
        let tmp = NSTemporaryDirectory() + "devtop-index-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let env = ["GIT_INDEX_FILE": tmp]
        let head = git(root, ["rev-parse", "--verify", "-q", "HEAD"])?.trimmed
        if let head { guard git(root, ["read-tree", head], env: env) != nil else { throw Failure("git couldn't read the last commit.") } }
        guard git(root, ["add", "-A", "--", "."], env: env, timeout: 120) != nil else { throw Failure("git couldn't add the changed files.") }
        guard let tree = git(root, ["write-tree"], env: env)?.trimmed else { throw Failure("git couldn't write the files.") }
        let files = git(root, head.map { ["diff-tree", "-r", "--name-only", "--no-commit-id", $0, tree] } ?? ["ls-tree", "-r", "--name-only", tree])?
            .split(separator: "\n").count ?? 0
        guard files > 0 else { throw Failure("There is nothing to save: no file differs from the last commit.") }
        // commit-tree runs no hooks.
        guard let commit = git(root, ["commit-tree", tree] + (head.map { ["-p", $0] } ?? []) + ["-m", message], env: identity(root))?.trimmed else {
            throw Failure("git couldn't save the checkpoint.")
        }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        let branch = (Git.branch(root) ?? "detached").replacingOccurrences(of: "/", with: "-")
        let ref = prefix + branch + "/" + f.string(from: now)
        guard git(root, ["update-ref", ref, commit]) != nil else { throw Failure("git couldn't keep the checkpoint.") }
        return Saved(ref: ref, commit: commit, date: now, files: files)
    }

    /// The work as it is now, as a commit kept under `ref`, even when nothing differs from the last commit. Nil when
    /// the folder isn't a git repository.
    public static func snapshot(_ root: String, ref: String, message: String = "Snapshot") -> String? {
        let tmp = NSTemporaryDirectory() + "devtop-index-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        guard git(root, ["rev-parse", "--git-dir"]) != nil else { return nil }
        let env = ["GIT_INDEX_FILE": tmp]
        let head = git(root, ["rev-parse", "--verify", "-q", "HEAD"])?.trimmed
        if let head, git(root, ["read-tree", head], env: env) == nil { return nil }
        guard git(root, ["add", "-A", "--", "."], env: env, timeout: 120) != nil, let tree = git(root, ["write-tree"], env: env)?.trimmed else { return nil }
        guard let commit = git(root, ["commit-tree", tree] + (head.map { ["-p", $0] } ?? []) + ["-m", message], env: identity(root))?.trimmed,
              git(root, ["update-ref", ref, commit]) != nil else { return nil }
        return commit
    }

    /// Checkpoints of the project, newest first.
    public static func list(_ root: String) -> [Saved] {
        guard let out = git(root, ["for-each-ref", "--sort=-committerdate", "--format=%(refname)%09%(objectname)%09%(committerdate:unix)", prefix]) else { return [] }
        return out.split(separator: "\n").compactMap { l in
            let p = l.split(separator: "\t")
            guard p.count == 3, let t = Double(p[2]) else { return nil }
            return Saved(ref: String(p[0]), commit: String(p[1]), date: Date(timeIntervalSince1970: t), files: 0)
        }
    }

    /// The developer's own git name for Devtop's hidden commits. git refuses to commit without one, so when none is
    /// configured a stand-in ("Devtop", devtop@localhost) is used. These commits live under refs/devtop/ only: never on
    /// a branch, never pushed.
    static func identity(_ root: String) -> [String: String] {
        guard git(root, ["config", "user.email"])?.trimmed.isEmpty ?? true else { return [:] }
        return ["GIT_AUTHOR_NAME": "Devtop", "GIT_AUTHOR_EMAIL": "devtop@localhost", "GIT_COMMITTER_NAME": "Devtop", "GIT_COMMITTER_EMAIL": "devtop@localhost"]
    }

    public static func delete(_ root: String, _ s: Saved) { _ = git(root, ["update-ref", "-d", s.ref]) }

    public struct Failure: Error, LocalizedError { public let message: String; init(_ m: String) { message = m }; public var errorDescription: String? { message } }

    static func git(_ root: String, _ args: [String], env extra: [String: String] = [:], timeout: Double = 20) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: GitCLI.binary); p.arguments = ["-C", root, "-c", "core.fsmonitor=false"] + args
        p.environment = ["GIT_TERMINAL_PROMPT": "0", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/opt/homebrew/bin"].merging(extra) { $1 }
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        let ended = p.signalsEnd()
        guard (try? p.run()) != nil else { return nil }
        let kill = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        ended.wait(); kill.cancel()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}

private extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
