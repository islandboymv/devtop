import XCTest
@testable import Engine

/// GitHub Actions through a stand-in `gh` that answers from files, so nothing here reaches GitHub.
final class CITests: XCTestCase {
    private var dir = ""
    private let repo = CIRepo(URL(string: "https://github.com/robin/orchard"))!
    override func setUp() {
        dir = NSTemporaryDirectory() + "ci-\(UUID().uuidString)"
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // The path asked for, with everything but letters and digits as _, names the file.
        let gh = dir + "/gh"
        try! #"""
        #!/bin/sh
        echo "$*" >> "\#(dir)/asked"
        for a; do last="$a"; done
        f="\#(dir)/$(printf %s "$last" | tr -c 'A-Za-z0-9' _)"
        if [ -f "$f" ]; then cat "$f"; elif [ -f "$f.err" ]; then cat "$f.err" >&2; exit 1; else echo 'gh: Not Found (HTTP 404)' >&2; exit 1; fi
        """#.write(toFile: gh, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh)
        CI.tool = .some(gh)
    }
    override func tearDown() { CI.tool = nil; try? FileManager.default.removeItem(atPath: dir) }
    private func answer(_ path: String, _ text: String, error: Bool = false) {
        let n = String(("repos/robin/orchard/" + path).map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        try! text.write(toFile: dir + "/" + n + (error ? ".err" : ""), atomically: true, encoding: .utf8)
    }
    private var asked: String { (try? String(contentsOfFile: dir + "/asked", encoding: .utf8)) ?? "" }
    private func run(_ id: Int, _ name: String, _ status: String, _ end: String?, branch: String = "main", event: String = "push", at: String = "2026-12-01T10:00:00Z") -> String {
        #"{"id":\#(id),"name":"\#(name)","display_title":"T\#(id)","head_branch":"\#(branch)","head_sha":"abc","event":"\#(event)","status":"\#(status)","conclusion":\#(end.map { "\"\($0)\"" } ?? "null"),"run_number":1,"run_attempt":1,"created_at":"\#(at)","run_started_at":"\#(at)","updated_at":"2026-12-01T10:03:00Z","html_url":"https://github.com/robin/orchard/actions/runs/\#(id)","path":".github/workflows/x.yml","actor":{"login":"robin"}}"#
    }

    func testTheBranchIsJudgedByEachWorkflowsNewestRunAndOtherServices() throws {
        answer("actions/runs?per_page=60", #"{"workflow_runs":[\#(run(9, "npm_and_yarn in /a, a, a, a", "completed", "failure", event: "dynamic")),\#(run(8, "Tests", "completed", "failure", branch: "feature/x"))]}"#)
        answer("actions/runs?per_page=40&branch=main", #"{"workflow_runs":[\#(run(7, "Deploy", "completed", "success")),\#(run(6, "Deploy", "completed", "failure", at: "2026-11-30T10:00:00Z")),\#(run(5, "Tests", "in_progress", nil))]}"#)
        answer("commits/main/status", #"{"state":"success","statuses":[{"context":"Vercel","state":"success","description":"Deployed","target_url":"https://example.test"}]}"#)
        answer("commits/main/check-runs?per_page=100", #"{"check_runs":[{"name":"Deploy","status":"completed","conclusion":"success","app":{"slug":"github-actions","name":"GitHub Actions"}}]}"#)
        answer("pulls?state=open&per_page=1&head=robin%3Amain", #"[{"number":4,"title":"Plums","draft":true,"html_url":"https://github.com/robin/orchard/pull/4"}]"#)
        let r = try CI.read(repo, branch: "main")
        XCTAssertEqual(r.current.map(\.id), [7, 5], "the older failed deploy, another branch and Dependabot don't count")
        XCTAssertEqual(r.state, .running); XCTAssertEqual(r.failing, [])
        XCTAssertEqual(r.checks.map(\.name), ["Vercel"], "Actions' own checks aren't listed twice")
        XCTAssertEqual(r.runs.first { $0.id == 9 }?.workflow, "GitHub"); XCTAssertEqual(r.runs.first { $0.id == 9 }?.automatic, true)
        XCTAssertEqual(r.pull?.number, 4); XCTAssertEqual(r.runs.first { $0.id == 7 }?.took, 180)
        var f = r; f.checks = [CICheck(name: "Vercel", state: .failed)]; XCTAssertEqual(f.state, .failed); XCTAssertEqual(f.failing, ["Vercel"])
        XCTAssertNil(CIReport(branch: "main").state)
    }
    func testABranchNameCantChangeTheQuestion() throws {
        answer("actions/runs?per_page=20&branch=fix%2Fa%26b%23c", #"{"workflow_runs":[]}"#)
        XCTAssertEqual(try CI.read(repo, branch: "fix/a&b#c", brief: true).runs, [])
        XCTAssertFalse(asked.contains("pulls?"), "brief asks less")
    }
    func testJobsAndTheFailingPartOfTheLog() throws {
        answer("actions/runs/7/jobs?per_page=100", #"{"jobs":[{"id":70,"name":"test","status":"completed","conclusion":"failure","started_at":"2026-12-01T10:00:00Z","completed_at":"2026-12-01T10:01:00Z","html_url":"https://github.com/x","steps":[{"name":"Checkout","status":"completed","conclusion":"success"},{"name":"Run tests","status":"completed","conclusion":"failure"},{"name":"Upload","status":"completed","conclusion":"skipped"}]}]}"#)
        let j = try CI.jobs(repo, run: 7)
        XCTAssertEqual(j[0].steps.map(\.state), [.passed, .failed, .skipped]); XCTAssertEqual(j[0].took, 60)
        let t = "2026-12-01T10:00:00.1234567Z "
        answer("actions/jobs/70/logs", ["##[group]Run actions/checkout@v4", "fetching", "##[endgroup]", "##[group]Run npm test", "npm test", "##[endgroup]", "\u{1B}[31m✗ adds up\u{1B}[0m", "", "##[error]Process completed with exit code 1.", "Post job cleanup.", "tidy"].map { t + $0 }.joined(separator: "\r\n"))
        XCTAssertEqual(try CI.log(repo, job: 70), ["Run npm test", "npm test", "✗ adds up", "", "Error: Process completed with exit code 1."])
    }
    func testARunningJobShowsWhatItsFinishedStepsPrinted() throws {
        answer("actions/runs/7/jobs?per_page=100", #"{"jobs":[{"id":70,"name":"deploy","status":"in_progress","started_at":"2026-12-01T10:00:00Z","steps":[{"name":"Set up","number":1,"status":"completed","conclusion":"success"},{"name":"Lint","number":2,"status":"completed","conclusion":"skipped"},{"name":"Build","number":3,"status":"completed","conclusion":"success"},{"name":"Ship","number":4,"status":"in_progress","started_at":"2026-12-01T10:00:30Z"},{"name":"Tidy","number":5,"status":"queued"}]}]}"#)
        let j = try CI.jobs(repo, run: 7)[0]
        XCTAssertEqual(j.begun.map(\.name), ["Set up", "Build", "Ship"]); XCTAssertNotNil(j.begun[2].started)
        XCTAssertEqual(j.unread([]).map(\.number), [1, 3]); XCTAssertEqual(j.unread([1]).map(\.number), [3]); XCTAssertEqual(j.unread([], last: 1).map(\.number), [3])
        answer("actions/jobs/70/steps/3/logs", (["##[group]Run make", "##[endgroup]"] + (1...9).map { "line \($0)" }).map { "2026-12-01T10:00:00.1234567Z " + $0 }.joined(separator: "\n"))
        XCTAssertEqual(try CI.log(repo, job: 70, step: 3), ["Run make"] + (1...9).map { "line \($0)" })
        XCTAssertEqual(try CI.log(repo, job: 70, step: 3, limit: 2), ["… 8 earlier lines", "line 8", "line 9"])
        XCTAssertThrowsError(try CI.log(repo, job: 70, step: 4), "still running")
    }
    func testAFailedStepIsReadBeforeTheWholeLogIsThere() throws {
        let j = CIJob(id: 71, name: "t", state: .failed, steps: [.init(name: "Test", state: .failed, number: 2), .init(name: "Post", state: .passed, number: 3)])
        XCTAssertEqual(j.begun.map(\.name), ["Test"])
        answer("actions/jobs/71/steps/2/logs", "2026-12-01T10:00:00.1Z ##[error]No flour")
        XCTAssertEqual(try CI.log(repo, failed: j), ["Error: No flour"])
        try FileManager.default.removeItem(atPath: dir + "/repos_robin_orchard_actions_jobs_71_steps_2_logs")
        answer("actions/jobs/71/logs", "2026-12-01T10:00:00.1Z ##[error]Whole log")
        XCTAssertEqual(try CI.log(repo, failed: j), ["Error: Whole log"], "a server without logs by step")
    }
    func testALogWithColoursThatGhHoldsBack() throws {
        let gh = dir + "/gh"
        try #"""
        #!/bin/sh
        case "$*" in *--allow-escape-sequences*) printf '2026-12-01T10:00:00.1Z \033[31mred\033[0m \033]0;title\007x\n';; *) echo "the response contains terminal escape sequences; pass --allow-escape-sequences" >&2; exit 1;; esac
        """#.write(toFile: gh, atomically: true, encoding: .utf8)
        XCTAssertEqual(try CI.log(repo, job: 1), ["red x"])
    }
    func testAnExpiredLogFallsBackToWhatGitHubNoted() throws {
        answer("actions/jobs/70/logs", "gh: Gone (HTTP 410)", error: true)
        XCTAssertThrowsError(try CI.log(repo, job: 70)) { XCTAssertEqual(($0 as? CIProblem)?.kind, .gone) }
        answer("check-runs/70/annotations", #"[{"path":".github","start_line":1,"annotation_level":"failure","message":"exit code 1"},{"annotation_level":"warning","message":"old node"}]"#)
        XCTAssertEqual(try CI.log(repo, job: 70).last, "exit code 1")
    }
    func testProblemsAreSaidPlainly() {
        for (said, kind) in [("gh: Not Found (HTTP 404)", CIProblem.Kind.notFound), ("To get started with GitHub CLI, please run:  gh auth login", .signIn), ("error connecting to api.github.com", .offline), ("gh: API rate limit exceeded (HTTP 403)", .limit)] {
            answer("actions/runs?per_page=60", said, error: true)
            XCTAssertThrowsError(try CI.read(repo, branch: nil)) { XCTAssertEqual(($0 as? CIProblem)?.kind, kind, said) }
        }
        CI.tool = .some(nil)
        XCTAssertThrowsError(try CI.read(repo, branch: nil)) { XCTAssertEqual(($0 as? CIProblem)?.kind, .noTool) }
    }
    func testWhatAProjectsPageShows() {
        func r(_ id: Int, _ w: String, _ st: CIState, _ b: String = "main", took: Double = 60, auto: Bool = false) -> CIRun { let d = Date(timeIntervalSince1970: 1000 - Double(id)); return CIRun(id: id, workflow: w, branch: b, state: st, started: d, updated: d.addingTimeInterval(took), automatic: auto) }
        let rep = CIReport(branch: "main", runs: [r(1, "Dependabot", .running, auto: true), r(2, "Tests", .failed, "next"), r(3, "Build", .passed, took: 50), r(4, "Deploy", .running, "next"), r(5, "Tests", .failed), r(6, "Deploy", .passed, took: 100), r(7, "Release", .passed, "v1"), r(8, "Build", .passed, took: 70)])
        XCTAssertEqual(rep.latest.map(\.id), [4, 5, 3, 7], "running anywhere, then failed here, the rest here, and what only runs elsewhere")
        XCTAssertEqual(rep.usual("Build"), 70); XCTAssertNil(rep.usual("Deploy"), "once isn't usual")
        let jobs = [CIJob(id: 1, name: "lint", state: .passed), CIJob(id: 2, name: "test", state: .running, steps: [.init(name: "Set up", state: .passed), .init(name: "Run tests", state: .running), .init(name: "Upload", state: .queued)])]
        XCTAssertEqual(jobs.now?.text, "test › Run tests"); XCTAssertEqual(jobs.now?.done, 1); XCTAssertEqual(jobs.now?.of, 3); XCTAssertNil(jobs.stopped)
        XCTAssertEqual([CIJob(id: 3, name: "deploy", state: .failed, steps: [.init(name: "Copy", state: .failed)])].stopped, "Copy")
    }
    func testActionsGoToOneRun() throws {
        for (a, p) in [(CI.Action.rerun, "rerun"), (.rerunFailed, "rerun-failed-jobs"), (.cancel, "cancel")] { answer("actions/runs/7/\(p)", ""); try CI.act(repo, run: 7, a); XCTAssertTrue(asked.contains("-X POST repos/robin/orchard/actions/runs/7/\(p)")) }
    }
    func testWhichRepositoriesAreOnGitHub() {
        func r(_ u: String) -> String? { CIRepo(URL(string: u)).map { $0.host + " " + $0.path } }
        XCTAssertEqual(r("https://github.com-work/robin/orchard"), "github.com robin/orchard")
        XCTAssertEqual(r("https://git.kiln.test/robin/orchard"), "git.kiln.test robin/orchard")
        XCTAssertNil(r("https://gitlab.com/group/sub/orchard")); XCTAssertNil(CIRepo(nil))
    }
}
