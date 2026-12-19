import Engine
import XCTest
@testable import DevtopUI

/// The Git tab's buttons, from a press to what the screen says, on real repositories in a temporary folder.
@MainActor final class GitStoreTests: XCTestCase {
    private var dir = ""
    private let store = GitWorkStore()
    override func setUp() async throws {
        dir = NSTemporaryDirectory() + "gitstore-\(UUID().uuidString)"
        for app in ["api", "web"] {
            put("orchard/\(app)/a.txt", "1\n")
            sh("cd orchard/\(app) && git init -qb main && git config user.name Robin && git config user.email robin@example.test && git config commit.gpgsign false && git add -A && git commit -qm first && git init -q --bare -b main ../../\(app).git && git remote add origin \(dir)/\(app).git && git push -qu origin main")
        }
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(atPath: dir) }
    private func put(_ f: String, _ t: String) {
        let p = dir + "/" + f
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); try! t.write(toFile: p, atomically: true, encoding: .utf8)
    }
    private func sh(_ c: String, line: UInt = #line) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", c]; p.currentDirectoryURL = URL(fileURLWithPath: dir); p.standardError = FileHandle.nullDevice
        try! p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0, c, line: line)
    }
    private var project: String { dir + "/orchard" }
    private func state(_ f: String) -> GitState { store.states[project]!.first { $0.repo.folder == f }! }
    private func settle(_ done: @escaping () -> Bool, line: UInt = #line) async {
        for _ in 0..<200 { if done(), store.busy.isEmpty, store.reading.isEmpty { return }; try? await Task.sleep(for: .milliseconds(50)) }
        XCTFail("it never finished", line: line)
    }

    func testCommitAndPushInOneOfSeveralRepositories() async {
        put("orchard/api/a.txt", "2\n"); put("orchard/api/.env", "KEY=1\n"); put("orchard/web/a.txt", "2\n")
        await store.refresh(project)
        let api = state("api")
        XCTAssertEqual(store.ticked(api).map(\.path), ["a.txt"], ".env isn't ticked by itself")
        store.drafts[api.id] = "Two"
        store.commit(api, project, staged: false, push: true)
        await settle { self.store.notes[api.id]?.title.hasPrefix("Pushed") == true }
        XCTAssertEqual(state("api").files.map(\.path), [".env"]); XCTAssertEqual(state("api").toPush, 0); XCTAssertNil(store.drafts[api.id])
        XCTAssertEqual(state("web").files.map(\.path), ["a.txt"], "the other repository is untouched")
        // Ticked by hand, then changed back.
        store.tick(state("api"), state("api").files, true); XCTAssertEqual(store.ticked(state("api")).count, 1)
        store.choices = [:]; sh("cd orchard/web && git add a.txt"); put("orchard/web/b.txt", "n\n"); await store.refresh(project)
        XCTAssertEqual(store.ticked(state("web")).map(\.path), ["a.txt"], "what is already staged is what's ticked")
    }
    func testAMonorepoShowsEachAppsShareAndCommitsJustOne() async {
        for a in ["apps/shop", "apps/api"] { put("kiln/\(a)/package.json", "{\"name\":\"x\",\"scripts\":{\"dev\":\"vite\"}}\n") }
        put("kiln/README.md", "1\n")
        sh("cd kiln && git init -qb main && git config user.name Robin && git config user.email robin@example.test && git config commit.gpgsign false && git add -A && git commit -qm first && git init -q --bare -b main ../kiln.git && git remote add origin \(dir)/kiln.git && git push -qu origin main")
        let kiln = dir + "/kiln"
        func s() -> GitState { store.states[kiln]![0] }
        func of(_ f: String) -> GitApp { s().apps.first { $0.folder == f }! }
        put("kiln/apps/shop/new.txt", "1\n"); put("kiln/apps/api/new.txt", "1\n"); put("kiln/README.md", "2\n")
        await store.refresh(kiln)
        XCTAssertEqual(store.shapes[kiln]?.title, "Monorepo · 2 apps")
        XCTAssertEqual([of("apps/shop").changed, of("apps/api").changed, s().files.count], [1, 1, 3])
        store.drafts[s().id] = "Shop only"; store.commit(s(), kiln, staged: false, push: false, app: "apps/shop")
        await settle { of("apps/shop").toPush == 1 }
        XCTAssertEqual([of("apps/shop").changed, of("apps/api").changed, of("apps/api").toPush], [0, 1, 0], "only the picked app was committed")
        XCTAssertEqual(of("apps/shop").subject, "Shop only")
        sh("git clone -q kiln.git mate && cd mate && git config user.name Sam && git config user.email sam@example.test && echo 1 > apps/api/z && git add -A && git commit -qm z && git push -q")
        store.fetch(s(), kiln); await settle { of("apps/api").toPull == 1 }
        XCTAssertEqual(of("apps/shop").toPull, 0); XCTAssertEqual(store.synced[s().id]?.text, "1 new to pull")
    }
    func testARemoteThatWasntReachedIsntCalledChecked() async {
        await store.refresh(project); store.fetch(state("api"), project); await settle { self.store.synced[self.state("api").id] != nil }
        XCTAssertNotNil(state("api").fetched); XCTAssertEqual(store.synced[state("api").id]?.text, "Nothing new")
        sh("git -C orchard/api remote set-url origin \(dir)/gone.git"); store.fetch(state("api"), project)
        await settle { self.store.synced[self.state("api").id]?.tone == .warning }
        XCTAssertNil(state("api").fetched); XCTAssertTrue(state("api").unreached)
    }
    func testAnAppLeftOutOfGitIsNamed() async {
        put("orchard/mobile/package.json", "{\"scripts\":{\"start\":\"expo start\"}}\n"); await store.refresh(project)
        XCTAssertEqual(store.shapes[project], GitShape(repos: 2, loose: ["mobile"]))
        XCTAssertEqual(GitShape.read(dir + "/orchard/api").title, nil, "one plain repository has nothing to say")
    }
    func testPullSaysWhatTheProjectNeedsAndARefusalKeepsTheMessage() async {
        put("orchard/api/node_modules/x", ""); put("orchard/api/.git/info/exclude", "node_modules\n")
        sh("git clone -q api.git mate && cd mate && git config user.name Sam && git config user.email sam@example.test && echo {} > package.json && echo {} > package-lock.json && git add -A && git commit -qm pkgs && git push -q")
        await store.refresh(project); store.pull(state("api"), project)
        await settle { self.store.after[self.state("api").id] != nil }
        XCTAssertEqual(store.after[state("api").id]?.items.compactMap(\.what.command), ["npm install"]); XCTAssertEqual(store.notes[state("api").id]?.title, "Pulled 1 commit")
        put("orchard/web/.git/hooks/pre-commit", "#!/bin/sh\nexit 1\n"); sh("chmod +x orchard/web/.git/hooks/pre-commit"); put("orchard/web/a.txt", "3\n"); await store.refresh(project)
        let web = state("web"); store.drafts[web.id] = "Three"; store.commit(web, project, staged: false, push: true)
        await settle { self.store.notes[web.id] != nil }
        XCTAssertEqual(store.notes[web.id]?.problem?.kind, .hook); XCTAssertEqual(store.drafts[web.id], "Three"); XCTAssertEqual(state("web").toPush, 0, "nothing is pushed after a refused commit")
    }
    func testFetchAllThenPullAll() async {
        for a in ["api", "web"] { sh("git clone -q \(a).git mate-\(a) && cd mate-\(a) && git config user.name Sam && git config user.email sam@example.test && echo 9 > n.txt && git add -A && git commit -qm n && git push -q") }
        await store.refresh(project); XCTAssertEqual(state("api").behind, 0, "nothing is asked of a remote until a button is pressed")
        func all() -> [(project: String, state: GitState)] { store.states[project]!.map { (project, $0) } }
        store.fetchAll(all(), of: project); await settle { self.store.sweepNote != nil && self.store.sweep == nil }
        XCTAssertEqual(store.sweepProject, project, "the result shows on the project's own page")
        XCTAssertEqual(["api", "web"].map { store.synced[state($0).id]?.text }, ["1 new to pull", "1 new to pull"])
        XCTAssertEqual([state("api").behind, state("web").behind], [1, 1])
        put("orchard/web/a.txt", "mine\n"); await store.refresh(project)
        store.sweepNote = nil; store.pullAll(all()); await settle { self.store.sweepNote != nil && self.store.sweep == nil }
        XCTAssertEqual([state("api").behind, state("web").behind], [0, 1], "one with changes is left for you")
        XCTAssertEqual(store.synced[state("api").id]?.text, "Pulled 1 commit"); XCTAssertNotEqual(store.synced[state("web").id]?.text, "Pulled 1 commit")
        sh("cd orchard/api && echo 4 > a.txt && git commit -qam four"); await store.refresh(project)
        store.sweepNote = nil; store.pushAll(all(), of: project); await settle { self.store.sweepNote != nil && self.store.sweep == nil }
        XCTAssertEqual(store.synced[state("api").id]?.text, "Pushed 1 commit"); XCTAssertEqual(state("api").toPush, 0)
    }
}
