import XCTest
@testable import Engine

/// Git for a project, against real repositories in a temporary folder. Remotes are folders too: nothing leaves the Mac.
final class GitWorkTests: XCTestCase {
    private var dir = ""
    override func setUpWithError() throws {
        // The real path: git prints /private/var where the system says /var.
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path.replacingOccurrences(of: "/var/", with: "/private/var/", options: .anchored) + "/git-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    @discardableResult private func git(_ root: String, _ args: String..., file: StaticString = #filePath, line: UInt = #line) -> String {
        let r = GitCLI.run(root, args, reading: false)
        XCTAssertTrue(r.ok, "git \(args.joined(separator: " ")): \(r.err)", file: file, line: line)
        return r.line
    }
    private func put(_ path: String, _ text: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! text.write(toFile: path, atomically: true, encoding: .utf8)
    }
    private func text(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }
    private func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }
    private func me(_ root: String) { git(root, "config", "user.name", "Robin"); git(root, "config", "user.email", "robin@example.test"); git(root, "config", "commit.gpgsign", "false") }
    private func make(_ name: String, _ files: [String: String] = ["a.txt": "one\n"]) -> GitRepo {
        let root = dir + "/" + name
        try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        git(root, "init", "-q", "-b", "main"); me(root)
        for (f, t) in files { put(root + "/" + f, t) }
        if !files.isEmpty { git(root, "add", "-A"); git(root, "commit", "-qm", "first") }
        return GitRepo(root: root, kind: .project)
    }
    /// A repository with a remote, and a teammate's copy of it.
    private func shared() -> (GitRepo, mate: GitRepo) {
        let r = make("bakery")
        git(dir, "init", "-q", "--bare", "-b", "main", "remote.git")
        git(r.root, "remote", "add", "origin", dir + "/remote.git"); git(r.root, "push", "-qu", "origin", "main")
        git(dir, "clone", "-q", dir + "/remote.git", "mate"); me(dir + "/mate")
        return (r, GitRepo(root: dir + "/mate", kind: .project))
    }
    private func change(_ r: GitRepo, _ f: String, _ t: String, _ m: String, push: Bool = false) {
        put(r.root + "/" + f, t); git(r.root, "add", "-A"); git(r.root, "commit", "-qm", m); if push { git(r.root, "push", "-q") }
    }
    private func state(_ r: GitRepo, inner: [GitRepo] = []) -> GitState { GitState.read(r, inner: inner)! }
    private func problem(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) -> GitProblem? {
        do { try body(); XCTFail("expected a problem", file: file, line: line); return nil } catch { return error as? GitProblem }
    }

    // MARK: Finding repositories

    func testUmbrellaFolderWithRepositoriesInside() {
        _ = make("orchard/api"); _ = make("orchard/web"); _ = make("orchard/services/mailer")
        _ = make("orchard/web/node_modules/pkg"); _ = make("orchard/.agents/copy")
        let r = GitRepo.find(dir + "/orchard", home: dir)
        XCTAssertEqual(r.map(\.folder), ["api", "services/mailer", "web"], "packages and hidden folders aren't the project's repositories")
        XCTAssertEqual(Set(r.map(\.kind)), [.child])
    }
    func testChildRepositoriesOfARepository() throws {
        let r = make("kiln", ["a.txt": "1", ".gitignore": "refs/\n"])
        _ = make("kiln/refs/clone"); _ = make("kiln/tools")
        put(r.root + "/mixed/note.md", "hi"); _ = make("kiln/mixed/inside")
        let all = GitRepo.find(r.root, home: dir)
        XCTAssertEqual(all.map(\.folder), ["", "mixed/inside", "refs/clone", "tools"])
        let s = state(r, inner: all)
        XCTAssertEqual(s.files.map(\.path), ["mixed/"], "a repository inside isn't one of its parent's changes")
        XCTAssertEqual(s.files[0].count, 1)
        try GitWork.commit(r, files: s.files, message: "Add the note")
        XCTAssertEqual(git(r.root, "ls-tree", "-r", "--name-only", "HEAD"), ".gitignore\na.txt\nmixed/note.md", "the inner repository isn't swallowed")
    }
    func testFolderOfAMonorepoSeesOnlyItsOwnChanges() throws {
        let r = make("mono", ["apps/web/x.txt": "1\n", "apps/api/y.txt": "1\n"])
        put(r.root + "/apps/web/x.txt", "2\n"); put(r.root + "/apps/api/y.txt", "2\n"); put(r.root + "/apps/web/new.txt", "n\n")
        let found = GitRepo.find(r.root + "/apps/web", home: dir)
        XCTAssertEqual(found, [GitRepo(root: r.root, kind: .enclosing, scope: "apps/web")])
        let s = state(found[0])
        XCTAssertEqual(Set(s.files.map(\.path)), ["apps/web/x.txt", "apps/web/new.txt"]); XCTAssertEqual(s.elsewhere, 1)
        try GitWork.commit(found[0], files: s.files, message: "Web only")
        XCTAssertEqual(state(r).files.map(\.path), ["apps/api/y.txt"], "the other app's change is left alone")
        XCTAssertEqual(GitWork.log(GitRepo(root: r.root, kind: .enclosing, scope: "apps/api")).map(\.subject), ["first"])
        XCTAssertEqual(GitWork.log(r, folder: "apps/web").map(\.subject), ["Web only", "first"])
    }
    func testHomeFolderRepositoryAndIgnoredFoldersDontClaimAProject() {
        let home = make("home", ["dotfile": "1"])
        put(home.root + "/dev/shop/a", "1")
        XCTAssertTrue(GitRepo.find(home.root + "/dev/shop", home: home.root).isEmpty, "dotfiles kept in git don't make every project theirs")
        let r = make("host", [".gitignore": "sandbox/\n"]); put(r.root + "/sandbox/a", "1")
        XCTAssertTrue(GitRepo.find(r.root + "/sandbox", home: dir).isEmpty)
    }
    func testSubmodule() throws {
        let lib = make("lib"), r = make("app")
        git(r.root, "-c", "protocol.file.allow=always", "submodule", "add", "-q", lib.root, "vendor/lib"); git(r.root, "commit", "-qm", "lib")
        let all = GitRepo.find(r.root, home: dir)
        XCTAssertEqual(all.map(\.kind), [.project, .submodule]); XCTAssertEqual(all[1].folder, "vendor/lib", "found even in a folder the walk skips")
        put(all[1].root + "/a.txt", "changed\n")
        var f = state(r, inner: all).files
        XCTAssertEqual(f.count, 1); XCTAssertNotNil(f[0].blocked, "its files are committed in the submodule, not here")
        me(all[1].root); git(all[1].root, "commit", "-qam", "in lib")
        f = state(r, inner: all).files
        XCTAssertNil(f[0].blocked); XCTAssertEqual(f[0].submodule?.moved, true)
        try GitWork.commit(r, files: f, message: "Newer lib")
        XCTAssertTrue(state(r, inner: all).files.isEmpty)
    }
    func testWorktreeIsItsOwnPlace() {
        let r = make("bakery"); git(r.root, "worktree", "add", "-q", "-b", "side", dir + "/bakery-side")
        let w = GitRepo.find(dir + "/bakery-side", home: dir)
        XCTAssertEqual(w.map(\.kind), [.worktree]); XCTAssertEqual(state(w[0]).branch, "side")
        let b = GitWork.branches(r).first { $0.name == "side" }
        XCTAssertEqual(b?.folder, dir + "/bakery-side", "git won't check it out twice, so the screen has to say where it is")
    }

    // MARK: Status

    func testOddNamesRenamesAndCounts() throws {
        let r = make("odd", ["old name.txt": "1\n2\n3\n4\n5\n", "gone.txt": "x\n", "é.txt": "1\n"])
        git(r.root, "mv", "old name.txt", "new name.txt"); try FileManager.default.removeItem(atPath: r.root + "/gone.txt")
        put(r.root + "/é.txt", "1\n2\n"); put(r.root + "/*.js", "star\n"); put(r.root + "/-n", "dash\n"); put(r.root + "/app.js", "keep\n")
        let s = state(r), by = Dictionary(uniqueKeysWithValues: s.files.map { ($0.path, $0) })
        XCTAssertEqual(by["new name.txt"]?.kind, .renamed); XCTAssertEqual(by["new name.txt"]?.from, "old name.txt")
        XCTAssertEqual(by["gone.txt"]?.kind, .deleted); XCTAssertEqual(by["é.txt"]?.added, 1)
        try GitWork.commit(r, files: ["new name.txt", "gone.txt", "*.js", "-n"].map { by[$0]! }, message: "Odd ones")
        XCTAssertEqual(Set(state(r).files.map(\.path)), ["é.txt", "app.js"], "“*.js” is a file here, not every .js file")
        XCTAssertEqual(Set(GitWork.files(r, commit: "HEAD").map(\.kind)), [.renamed, .deleted, .added])
    }
    func testPrivateAndLargeFilesAreFlagged() {
        let r = make("secrets"); put(r.root + "/.env", "KEY=topsecret\n"); put(r.root + "/.env.example", "KEY=\n"); put(r.root + "/certs/site.pem", "x")
        let by = Dictionary(uniqueKeysWithValues: state(r).files.map { ($0.path, $0) })
        XCTAssertEqual(by[".env"]?.warning, .secret(".env")); XCTAssertNil(by[".env.example"]?.warning)
        XCTAssertEqual(by["certs/"]?.warning, .secret("site.pem"), "found inside a new folder too")
        let d = GitWork.diff(r, by[".env"]!)
        XCTAssertFalse(d.lines.contains { $0.text.contains("topsecret") }, "values are never shown"); XCTAssertEqual(d.lines.last?.text, "KEY=…")
    }
    func testNoCommitsYet() throws {
        let r = make("fresh", [:]); put(r.root + "/a.txt", "1\n"); put(r.root + "/b.txt", "1\n")
        var s = state(r); XCTAssertNil(s.head); XCTAssertEqual(s.branch, "main")
        XCTAssertEqual(GitWork.diff(r, s.files[0]).lines.filter { $0.kind == .added }.count, 1)
        try GitWork.commit(r, files: [s.files[0]], message: "Start")
        s = state(r); XCTAssertEqual(s.files.map(\.path), ["b.txt"]); XCTAssertEqual(GitWork.files(r, commit: "HEAD").map(\.path), ["a.txt"])
        XCTAssertNotNil(problem { _ = try GitWork.undoLastCommit(r) }, "the first commit has nothing to go back to")
    }

    // MARK: Committing

    func testOnlyTickedFilesAreCommittedAndStagedOnesStayStaged() throws {
        let r = make("pick", ["a.txt": "1\n", "b.txt": "1\n"]); put(r.root + "/a.txt", "2\n"); put(r.root + "/b.txt", "2\n"); put(r.root + "/c.txt", "new\n")
        git(r.root, "add", "b.txt")
        let s = state(r)
        try GitWork.commit(r, files: s.files.filter { $0.path != "b.txt" }, message: "Ticked\n\n# a line with a hash\nand \"quotes\" $HOME")
        XCTAssertEqual(state(r).files, [{ var f = GitFile(path: "b.txt", kind: .modified, staged: true, unstaged: false); f.added = 1; f.removed = 1; return f }()])
        XCTAssertEqual(GitWork.log(r)[0].body, "# a line with a hash\nand \"quotes\" $HOME")
    }
    func testPartlyStagedWorkIsCommittedAsStaged() throws {
        let r = make("partly"); put(r.root + "/a.txt", "staged\n"); git(r.root, "add", "a.txt"); put(r.root + "/a.txt", "staged\nlater\n")
        XCTAssertTrue(state(r).files[0].partly)
        XCTAssertFalse(GitWork.diff(r, state(r).files[0], .staged).lines.contains { $0.text == "later" })
        try GitWork.commitStaged(r, message: "As staged")
        XCTAssertEqual(git(r.root, "show", "HEAD:a.txt"), "staged"); XCTAssertEqual(text(r.root + "/a.txt"), "staged\nlater\n")
    }
    func testAFileTakenOutOfGitOnPurposeNeedsTheStagedWay() {
        let r = make("untrack", ["a.txt": "1\n", "local.json": "{}\n"]); git(r.root, "rm", "-q", "--cached", "local.json")
        let f = state(r).files
        XCTAssertEqual(f.map(\.path), ["local.json"]); XCTAssertTrue(f[0].partly, "committing the file itself would put it back in git")
    }
    func testAHookThatRefusesLeavesEverythingAsItWas() throws {
        let r = make("hooked"); put(r.root + "/a.txt", "2\n"); put(r.root + "/new.txt", "n\n")
        put(r.root + "/.git/hooks/pre-commit", "#!/bin/sh\necho 'lint: 2 problems'\nexit 1\n"); chmod(r.root + "/.git/hooks/pre-commit", 0o755)
        let before = state(r), p = problem { try GitWork.commit(r, files: before.files, message: "x") }
        XCTAssertEqual(p?.kind, .hook); XCTAssertTrue(p?.raw.contains("lint: 2 problems") ?? false, "what the check said is kept")
        XCTAssertEqual(state(r).files, before.files, "the new file is back to not being in git")
    }
    func testDiscardKeepsACopyAndUsesTheTrash() throws {
        let r = make("discard", ["a.txt": "1\n", "b.txt": "1\n"]); put(r.root + "/a.txt", "mine\n"); git(r.root, "add", "a.txt"); put(r.root + "/b.txt", "keep\n")
        let saved = try GitWork.discard(r, files: state(r).files.filter { $0.path == "a.txt" })
        XCTAssertEqual(text(r.root + "/a.txt"), "1\n"); XCTAssertEqual(state(r).files.map(\.path), ["b.txt"])
        try GitWork.restore(r, saved)
        XCTAssertEqual(text(r.root + "/a.txt"), "mine\n", "and it can be brought back"); XCTAssertEqual(text(r.root + "/b.txt"), "keep\n")
    }
    func testTakingBackACommit() throws {
        let (r, _) = shared(); change(r, "a.txt", "2\n", "Oops")
        XCTAssertTrue(GitWork.log(r)[0].local); XCTAssertEqual(try GitWork.undoLastCommit(r), "Oops")
        XCTAssertEqual(state(r).files.map(\.path), ["a.txt"]); XCTAssertEqual(text(r.root + "/a.txt"), "2\n")
        git(r.root, "commit", "-qm", "again"); git(r.root, "push", "-q")
        XCTAssertNotNil(problem { _ = try GitWork.undoLastCommit(r) }, "not once a remote has it")
    }

    // MARK: With a remote

    func testPullMovesUpAndStopsWhenBothSidesMoved() throws {
        let (r, mate) = shared()
        XCTAssertEqual(try GitWork.pull(r), .upToDate)
        change(mate, "b.txt", "theirs\n", "Theirs", push: true)
        guard case .moved(_, _, 1) = try GitWork.pull(r) else { return XCTFail() }
        XCTAssertEqual(text(r.root + "/b.txt"), "theirs\n"); XCTAssertNotNil(state(r).fetched)
        change(mate, "c.txt", "1\n", "More", push: true); change(r, "d.txt", "1\n", "Mine")
        let h = GitWork.head(r.root)
        XCTAssertEqual(problem { _ = try GitWork.pull(r) }?.kind, .diverged); XCTAssertEqual(GitWork.head(r.root), h, "nothing was merged by surprise")
        XCTAssertEqual(problem { try GitWork.push(r) }?.kind, .behind)
        _ = try GitWork.mergeUpstream(r); XCTAssertTrue(exists(r.root + "/c.txt")); try GitWork.push(r)
        XCTAssertEqual(state(r).toPush, 0)
    }
    func testAMergeThatWouldConflictIsNotStarted() throws {
        let (r, mate) = shared()
        change(mate, "a.txt", "theirs\n", "Theirs", push: true); change(r, "a.txt", "mine\n", "Mine")
        try GitWork.fetch(r)
        let p = problem { _ = try GitWork.mergeUpstream(r) }
        XCTAssertEqual(p?.kind, .conflicts); XCTAssertEqual(p?.files, ["a.txt"])
        XCTAssertEqual(text(r.root + "/a.txt"), "mine\n"); XCTAssertNil(state(r).operation)
    }
    func testPullThatWouldOverwriteChangesSaysWhich() throws {
        let (r, mate) = shared(); change(mate, "a.txt", "theirs\n", "Theirs", push: true); put(r.root + "/a.txt", "unsaved\n")
        let p = problem { _ = try GitWork.pull(r) }
        XCTAssertEqual(p?.kind, .overwrites); XCTAssertEqual(p?.files, ["a.txt"]); XCTAssertEqual(text(r.root + "/a.txt"), "unsaved\n")
    }
    func testPublishingABranchNeverPushesItOntoMain() throws {
        let (r, _) = shared()
        git(r.root, "switch", "-qc", "feature/cart", "--track", "origin/main"); change(r, "cart.txt", "1\n", "Cart")
        XCTAssertEqual(GitWork.target(r), .init(remote: "origin", branch: "feature/cart", existing: false), "it follows main but is its own branch")
        let main = git(dir + "/remote.git", "rev-parse", "main")
        try GitWork.push(r)
        XCTAssertEqual(git(dir + "/remote.git", "rev-parse", "main"), main)
        let s = state(r); XCTAssertEqual(s.upstream, "origin/feature/cart"); XCTAssertEqual(s.toPush, 0)
        git(dir + "/remote.git", "branch", "-D", "feature/cart"); git(r.root, "fetch", "-q", "--prune")
        XCTAssertTrue(state(r).gone)
    }
    func testOneRemoteThatFailsDoesntStopAFetch() throws {
        let (r, _) = shared(); git(r.root, "remote", "add", "old", dir + "/nowhere.git")
        XCTAssertEqual(try GitWork.fetch(r), ["old"])
        let lone = make("lone"); XCTAssertNotNil(problem { try GitWork.fetch(lone) }); XCTAssertEqual(state(lone).toPush, 0, "nowhere to push isn't work to do")
        XCTAssertNotNil(problem { try GitWork.addRemote(lone, url: "ext::sh -c touch% /tmp/x") }); XCTAssertNotNil(problem { try GitWork.addRemote(lone, url: "--upload-pack=x") })
        try GitWork.addRemote(lone, url: "git@example.test:me/lone.git")
    }
    /// Hashes and folder names are full of digits: only a 403 that git reports as an answer is a refused sign-in.
    func testA403InAHashIsNotARefusedSignIn() {
        func kind(_ err: String) -> GitProblem.Kind { GitProblem.read(.init(status: 1, data: Data(), err: err), doing: "push").kind }
        XCTAssertEqual(kind("To /tmp/a403b/remote.git\n!\trefs/heads/main:refs/heads/main\t[rejected] (fetch first)"), .behind)
        XCTAssertEqual(kind("hint: 1f403ac..9b2e7d1\n ! [rejected] main -> main (non-fast-forward)"), .behind)
        XCTAssertEqual(kind("fatal: unable to access 'https://example.test/x.git/': The requested URL returned error: 403"), .signIn)
        XCTAssertEqual(kind("error: RPC failed; HTTP 403 curl 22"), .signIn)
    }
    func testPasswordsInAddressesAreNotShown() {
        let p = GitProblem.read(.init(status: 128, data: Data(), err: "fatal: unable to access 'https://robin:hunter2@example.test/x.git/': Could not resolve host"), doing: "fetch")
        XCTAssertEqual(p.kind, .offline); XCTAssertFalse(p.raw.contains("hunter2"))
    }

    // MARK: Branches

    func testSwitchingBringsChangesAlongOrLeavesThem() throws {
        let r = make("switching", ["a.txt": "1\n", "b.txt": "1\n"])
        _ = try GitWork.create(r, "feature"); change(r, "a.txt", "feature\n", "On feature")
        func b(_ n: String) -> GitWork.Branch { GitWork.branches(r).first { $0.name == n }! }
        put(r.root + "/b.txt", "wip\n")
        _ = try GitWork.switchTo(r, b("main")); XCTAssertEqual(text(r.root + "/b.txt"), "wip\n", "came along")
        put(r.root + "/a.txt", "clash\n"); put(r.root + "/new.txt", "n\n")
        XCTAssertEqual(problem { _ = try GitWork.switchTo(r, b("feature")) }?.kind, .overwrites)
        _ = try GitWork.switchTo(r, b("feature"), leave: true)
        XCTAssertTrue(state(r).files.isEmpty); XCTAssertFalse(exists(r.root + "/new.txt"))
        let s = GitWork.stashes(r); XCTAssertEqual(s.count, 1); XCTAssertEqual(s[0].branch, "main"); XCTAssertTrue(s[0].left); XCTAssertEqual(s[0].files, 3)
        XCTAssertEqual(problem { try GitWork.bringBack(r, s[0]) }?.kind, .conflicts, "they don't fit on feature"); XCTAssertEqual(GitWork.stashes(r).count, 1)
        _ = try GitWork.switchTo(r, b("main")); try GitWork.bringBack(r, s[0])
        XCTAssertEqual(text(r.root + "/a.txt"), "clash\n"); XCTAssertEqual(text(r.root + "/new.txt"), "n\n"); XCTAssertTrue(GitWork.stashes(r).isEmpty)
    }
    func testAFailedSwitchPutsLeftChangesBack() {
        let r = make("failing"); put(r.root + "/a.txt", "wip\n")
        XCTAssertNotNil(problem { _ = try GitWork.switchTo(r, .init(name: "nope", date: Date(), subject: ""), leave: true) })
        XCTAssertEqual(text(r.root + "/a.txt"), "wip\n"); XCTAssertTrue(GitWork.stashes(r).isEmpty)
    }
    func testBranchOnlyOnTheRemote() throws {
        let (r, mate) = shared(); git(mate.root, "switch", "-qc", "theirs"); change(mate, "t.txt", "1\n", "T"); git(mate.root, "push", "-qu", "origin", "theirs")
        try GitWork.fetch(r)
        let b = GitWork.branches(r); XCTAssertEqual(b.map(\.name), ["main", "theirs"]); XCTAssertEqual(b[1].remote, "origin")
        _ = try GitWork.switchTo(r, b[1]); XCTAssertEqual(state(r).upstream, "origin/theirs")
    }
    func testNamesAndDeleting() throws {
        let r = make("names")
        for n in ["", "-x", "a b", "a..b", "x.lock", "HEAD"] { XCTAssertFalse(GitWork.validName(r.root, n), n) }
        XCTAssertEqual(GitWork.tidy("my new thing"), "my-new-thing")
        _ = try GitWork.create(r, "work"); change(r, "w.txt", "1\n", "Only here"); git(r.root, "switch", "-q", "main")
        let b = GitWork.branches(r).first { $0.name == "work" }!
        XCTAssertNotNil(problem { try GitWork.delete(r, b) }, "its commit is nowhere else"); git(r.root, "merge", "-q", "work"); try GitWork.delete(r, b)
        XCTAssertEqual(GitWork.branches(r).map(\.name), ["main"])
    }

    // MARK: A merge begun elsewhere

    func testFinishingAMergeStartedInATerminal() throws {
        let r = make("merging"); _ = try GitWork.create(r, "side"); change(r, "a.txt", "side\n", "Side"); git(r.root, "switch", "-q", "main"); change(r, "a.txt", "main\n", "Main")
        _ = GitCLI.run(r.root, ["merge", "side"], reading: false)
        var s = state(r); XCTAssertEqual(s.operation, .merge); XCTAssertEqual(s.conflicts.map(\.path), ["a.txt"])
        XCTAssertEqual(problem { try GitWork.markResolved(r, s.files[0]) }?.kind, .conflicts, "markers are still in it")
        put(r.root + "/a.txt", "both\n"); try GitWork.markResolved(r, s.files[0]); try GitWork.finishMerge(r)
        s = state(r); XCTAssertNil(s.operation); XCTAssertTrue(s.files.isEmpty); XCTAssertEqual(GitWork.log(r)[0].parents, 2)
        XCTAssertEqual(GitWork.files(r, commit: "HEAD").map(\.path), ["a.txt"])
    }

    // MARK: After code changed

    func testWhatAProjectNeedsAfterASwitch() {
        let r = make("needs", ["package.json": "{}", "package-lock.json": "{}", "packages/ui/package.json": "{}", "api/composer.json": "{}", "api/composer.lock": "{}", "api/artisan": "", "api/.env.example": "A=1\n",
                               "unused/package.json": "{}", "unused/package-lock.json": "{}", ".gitignore": "node_modules\nvendor\n.env\n"])
        put(r.root + "/node_modules/x", ""); put(r.root + "/api/vendor/x", ""); put(r.root + "/api/.env", "A=1\n")
        let from = GitWork.head(r.root)!
        put(r.root + "/packages/ui/package.json", "{\"a\":1}"); put(r.root + "/api/composer.lock", "{\"a\":1}"); put(r.root + "/api/.env.example", "A=1\nNEW_KEY=\n"); put(r.root + "/api/database/migrations/2026_add.php", "<?php")
        change(r, "readme.md", "x", "Everything")
        let f = GitFollowUp.find(r, from: from, to: GitWork.head(r.root)!)
        XCTAssertEqual(f.map(\.kind), [.packages, .packages, .settings, .migrations])
        XCTAssertEqual(Set(f.compactMap(\.command)), ["npm install", "composer install", "php artisan migrate"])
        XCTAssertEqual(f.first { $0.command == "npm install" }?.folder, r.root, "a workspace package is installed from the top")
        XCTAssertEqual(f.last?.folder, r.root + "/api"); XCTAssertTrue(f[2].detail.contains("NEW_KEY"))
        XCTAssertTrue(GitFollowUp.find(r, from: GitWork.head(r.root)!, to: from).allSatisfy { $0.kind != .migrations }, "going back adds no migration")
    }
    func testStartingARepositoryKeepsPackagesAndSecretsOut() throws {
        put(dir + "/new/package.json", "{}"); put(dir + "/new/node_modules/x/i.js", ""); put(dir + "/new/.env", "K=1"); put(dir + "/new/.env.example", "K=")
        try GitWork.start(dir + "/new")
        XCTAssertEqual(Set(state(GitRepo(root: dir + "/new", kind: .project)).files.map(\.path)), [".env.example", ".gitignore", "package.json"])
    }
    func testDiffLines() {
        let d = GitWork.parse(Data("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -3,2 +3,3 @@ func go()\n same\n--- gone\n+new\n+more\n\\ No newline at end of file\n".utf8))
        XCTAssertEqual(d.lines.map(\.kind), [.hunk, .same, .removed, .added, .added]); XCTAssertEqual(d.lines[0].text, "func go()")
        XCTAssertEqual(d.lines[2].text, "-- gone", "a removed line that starts with dashes"); XCTAssertEqual(d.lines[4].new, 5)
    }
}
