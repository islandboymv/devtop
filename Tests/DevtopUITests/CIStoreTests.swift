import XCTest
@testable import DevtopUI
@testable import Engine

/// Following a push to the end of its runs, with a stand-in `gh` and no network.
@MainActor final class CIStoreTests: XCTestCase {
    private var dir = ""
    override func setUp() async throws {
        dir = NSTemporaryDirectory() + "cistore-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir + "/.github/workflows", withIntermediateDirectories: true)
        try "".write(toFile: dir + "/.github/workflows/ci.yml", atomically: true, encoding: .utf8)
        try "#!/bin/sh\ncase \"$*\" in *actions/runs*) cat '\(dir)/runs';; *) echo 'HTTP 404' >&2; exit 1;; esac\n".write(toFile: dir + "/gh", atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir + "/gh")
        CI.tool = .some(dir + "/gh")
    }
    override func tearDown() async throws { CI.tool = nil; try? FileManager.default.removeItem(atPath: dir) }
    private func runs(_ l: [(String, String, String?, String)]) {
        let r = l.enumerated().map { i, x in #"{"id":\#(i + 1),"name":"\#(x.0)","display_title":"Plums","head_branch":"main","head_sha":"\#(x.3)","event":"push","status":"\#(x.1)","conclusion":\#(x.2.map { "\"\($0)\"" } ?? "null"),"run_number":1,"created_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:01:00Z","html_url":"https://github.com/robin/orchard/actions/runs/1"}"# }
        try! #"{"workflow_runs":[\#(r.joined(separator: ","))]}"#.write(toFile: dir + "/runs", atomically: true, encoding: .utf8)
    }
    private var state: GitState {
        var s = GitState(repo: GitRepo(root: dir, kind: .project, folder: "", scope: "")); s.branch = "main"; s.head = "new1"; s.upstream = "origin/main"; s.remotes = ["origin"]; s.web = URL(string: "https://github.com/robin/orchard"); return s
    }
    private func until(_ done: () -> Bool, line: UInt = #line) async { for _ in 0..<200 { if done() { return }; try? await Task.sleep(for: .milliseconds(50)) }; XCTFail("never", line: line) }

    func testAPushIsFollowedUntilItsOwnRunsEnd() async {
        let store = CIStore(), s = state; store.pace = 0.02
        runs([("Tests", "completed", "failure", "old1")]) // the commit before: says nothing about this push
        store.watch(s, dir); try? await Task.sleep(for: .milliseconds(700))
        XCTAssertNil(store.ended[s.id]); XCTAssertTrue(store.isWatching(s.id))
        runs([("Tests", "in_progress", nil, "new1"), ("Build", "completed", "success", "new1")]); try? await Task.sleep(for: .milliseconds(700))
        XCTAssertNil(store.ended[s.id], "one is still running")
        runs([("Tests", "completed", "failure", "new1"), ("Build", "completed", "success", "new1")])
        await until { store.ended[s.id] != nil && !store.isWatching(s.id) }
        XCTAssertTrue(store.ended[s.id]?.hasSuffix(": Tests failed") == true, store.ended[s.id] ?? "")
    }
    func testAPushThatStartsNothingIsLetGo() async {
        let store = CIStore(); store.pace = 0.005; runs([])
        store.watch(state, dir); await until { !store.isWatching(state.id) }
        XCTAssertNil(store.ended[state.id])
    }
    /// A look costs up to seven questions; an hour of them has to stay well under GitHub's 5,000.
    func testFollowingAProjectStaysUnderGitHubsLimit() {
        for repos in [1, 3, 11, 40] { for busy in 0...min(repos, 11) {
            let hour = 3600 * 7 * (Double(busy) / ProjectCICard.wait(busy: true, repos: max(1, busy)) + Double(repos - busy) / ProjectCICard.wait(busy: false, repos: repos))
            XCTAssertLessThan(hour, 4000, "\(busy) of \(repos) building")
        } }
    }
    func testWhatIsKnownIsAboutTheBranchYouAreOn() async {
        let store = CIStore(); var s = state; runs([("Tests", "completed", "failure", "new1")])
        await store.load(s, brief: true); XCTAssertEqual(store.state(s), .failed)
        s.branch = "next"; s.upstream = "origin/next"; XCTAssertNil(store.state(s))
        s.web = URL(string: "https://gitlab.com/robin/orchard")
    }
}
